#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Momo"
BUNDLE_ID="com.fieldsofland.momo"
APP_VERSION="0.2.1"
MIN_MACOS="14.0"

SKIP_BUILD=0
UNSIGNED=0
SKIP_NOTARIZE=0
NOTARY_PROFILE="${MOMO_NOTARY_PROFILE:-}"
OUT_DIR="${REPO_ROOT}/dist"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-build)
      SKIP_BUILD=1
      shift
      ;;
    --unsigned)
      UNSIGNED=1
      SKIP_NOTARIZE=1
      shift
      ;;
    --skip-notarize)
      SKIP_NOTARIZE=1
      shift
      ;;
    --notary-profile)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "Error: --notary-profile requires a keychain profile name." >&2
        exit 1
      fi
      NOTARY_PROFILE="$2"
      shift 2
      ;;
    --out-dir)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "Error: --out-dir requires a path argument." >&2
        exit 1
      fi
      OUT_DIR="$2"
      shift 2
      ;;
    -h|--help)
      cat <<'EOF'
Usage: scripts/build-pkg.sh [--notary-profile <name>] [--skip-notarize] [--unsigned] [--skip-build] [--out-dir <dir>]

Builds Momo in release mode (into an isolated scratch path), strips local debug paths,
signs Momo.app with hardened runtime, and constructs a signed macOS installer package:
  1. /Applications/Momo.app (non-relocatable, no system directory BOM overwrites)
  2. /usr/local/bin/momo CLI symlink (optional, enabled by default)
  3. /Library/LaunchAgents/com.fieldsofland.momo.plist Login Item (optional, enabled by default)

By default, release builds require both Developer ID Application and Developer ID Installer
certificates plus Apple notarization (--notary-profile or MOMO_NOTARY_PROFILE). Pass
--skip-notarize to build a locally signed unnotarized package, or --unsigned for unsigned testing.

Environment overrides:
  MOMO_APP_SIGN_IDENTITY        Developer ID Application identity
  MOMO_INSTALLER_SIGN_IDENTITY  Developer ID Installer identity
  MOMO_NOTARY_PROFILE           notarytool keychain profile name
  MOMO_BUILD_NUMBER             Explicit CFBundleVersion integer override
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

cd "$REPO_ROOT"

ICON_PATH="${REPO_ROOT}/Assets/AppIcon.icns"
if [[ ! -f "$ICON_PATH" ]]; then
  echo "Error: AppIcon.icns not found at ${ICON_PATH}. Run: swift scripts/generate-app-icon.swift" >&2
  exit 1
fi

if [[ -n "${MOMO_BUILD_NUMBER:-}" ]]; then
  BUILD_NUMBER="$MOMO_BUILD_NUMBER"
else
  if [[ "$(git rev-parse --is-shallow-repository 2>/dev/null || echo false)" == "true" ]]; then
    echo "Error: shallow git clone detected. Fetch full history or set MOMO_BUILD_NUMBER explicitly." >&2
    exit 1
  fi
  BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
fi
GIT_SHA="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"

WORK_DIR="$(mktemp -d /tmp/momo-pkg-build.XXXXXX)"
PKG_STAGING=""
cleanup_pkg_build() {
  rm -rf "$WORK_DIR"
  if [[ -n "$PKG_STAGING" && -f "$PKG_STAGING" ]]; then
    rm -f "$PKG_STAGING"
  fi
}
trap cleanup_pkg_build EXIT

# Resolve release binary from a dedicated scratch build so `swift test` never mutates it
if [[ "$SKIP_BUILD" -eq 0 ]]; then
  echo "Building clean release binary..."
  SCRATCH_BUILD="${WORK_DIR}/swift-build"
  swift build -c release --scratch-path "$SCRATCH_BUILD"
  BIN_DIR="$(swift build -c release --scratch-path "$SCRATCH_BUILD" --show-bin-path)"
  BIN_PATH="${BIN_DIR}/momo"
else
  BIN_PATH="${REPO_ROOT}/.build/release/momo"
fi

if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: release binary not found at ${BIN_PATH}" >&2
  exit 1
fi

# Detect binary architectures (e.g. "arm64" or "x86_64 arm64")
RAW_ARCHS="$(lipo -archs "$BIN_PATH" 2>/dev/null || uname -m)"
HOST_ARCHS="$(printf '%s' "$RAW_ARCHS" | tr ' ' ',')"
if [[ "$RAW_ARCHS" == *" "* ]]; then
  ARCH_LABEL="universal"
  ARCH_HUMAN="Universal (Apple Silicon and Intel)"
else
  ARCH_LABEL="$RAW_ARCHS"
  if [[ "$RAW_ARCHS" == "arm64" ]]; then
    ARCH_HUMAN="Apple Silicon (arm64)"
  else
    ARCH_HUMAN="$RAW_ARCHS"
  fi
fi

# Resolve signing identities (fail closed unless --unsigned is explicitly passed)
APP_SIGN_IDENTITY=""
INSTALLER_SIGN_IDENTITY=""

if [[ "$UNSIGNED" -eq 0 ]]; then
  if [[ -n "${MOMO_APP_SIGN_IDENTITY:-}" ]]; then
    APP_SIGN_IDENTITY="$MOMO_APP_SIGN_IDENTITY"
  else
    APP_SIGN_IDENTITY="$(
      security find-identity -v -p codesigning 2>/dev/null \
        | awk -F'"' '/Developer ID Application:/ { print $2; exit }'
    )"
  fi

  if [[ -n "${MOMO_INSTALLER_SIGN_IDENTITY:-}" ]]; then
    INSTALLER_SIGN_IDENTITY="$MOMO_INSTALLER_SIGN_IDENTITY"
  else
    INSTALLER_SIGN_IDENTITY="$(
      security find-identity -v 2>/dev/null \
        | awk -F'"' '/Developer ID Installer:/ { print $2; exit }'
    )"
  fi

  if [[ -z "$APP_SIGN_IDENTITY" ]]; then
    echo "Error: Developer ID Application certificate not found. Pass --unsigned for unsigned local testing." >&2
    exit 1
  fi
  if [[ -z "$INSTALLER_SIGN_IDENTITY" ]]; then
    echo "Error: Developer ID Installer certificate not found. Pass --unsigned for unsigned local testing." >&2
    exit 1
  fi
  if [[ "$SKIP_NOTARIZE" -eq 0 && -z "$NOTARY_PROFILE" ]]; then
    echo "Error: Notarization required for release packages. Set MOMO_NOTARY_PROFILE / --notary-profile <name>, or pass --skip-notarize explicitly." >&2
    exit 1
  fi
fi

APP_ROOT="${WORK_DIR}/root-app"
APP_SCRIPTS="${WORK_DIR}/scripts-app"
CLI_SCRIPTS="${WORK_DIR}/scripts-cli"
AGENT_ROOT="${WORK_DIR}/root-agent"
AGENT_SCRIPTS="${WORK_DIR}/scripts-agent"
RESOURCES_DIR="${WORK_DIR}/resources"
PKG_COMPONENTS="${WORK_DIR}/components"

mkdir -p \
  "${APP_ROOT}/${APP_NAME}.app/Contents/MacOS" \
  "${APP_ROOT}/${APP_NAME}.app/Contents/Resources" \
  "${APP_SCRIPTS}" \
  "${CLI_SCRIPTS}" \
  "${AGENT_ROOT}" \
  "${AGENT_SCRIPTS}" \
  "${RESOURCES_DIR}" \
  "${PKG_COMPONENTS}" \
  "${OUT_DIR}"

STAGING_APP="${APP_ROOT}/${APP_NAME}.app"
cp "$BIN_PATH" "${STAGING_APP}/Contents/MacOS/momo"
chmod 755 "${STAGING_APP}/Contents/MacOS/momo"
# Strip local symbol/debug paths before signing
strip -S -x "${STAGING_APP}/Contents/MacOS/momo"
BIN_UUID="$(dwarfdump --uuid "${STAGING_APP}/Contents/MacOS/momo" 2>/dev/null | awk '{print $2}' | tr '\n' ' ' | sed 's/ $//')"

cp "$ICON_PATH" "${STAGING_APP}/Contents/Resources/AppIcon.icns"
chmod 644 "${STAGING_APP}/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "${STAGING_APP}/Contents/PkgInfo"

cat > "${STAGING_APP}/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>${APP_NAME}</string>
  <key>CFBundleExecutable</key>
  <string>momo</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>${APP_NAME}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${APP_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUMBER}</string>
  <key>LSMinimumSystemVersion</key>
  <string>${MIN_MACOS}</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSSupportsAutomaticGraphicsSwitching</key>
  <true/>
</dict>
</plist>
EOF
chmod 644 "${STAGING_APP}/Contents/Info.plist"

if [[ "$UNSIGNED" -eq 0 ]]; then
  echo "Signing ${APP_NAME}.app with Developer ID Application (hardened runtime): ${APP_SIGN_IDENTITY}"
  codesign --force --options runtime --timestamp --sign "$APP_SIGN_IDENTITY" "${STAGING_APP}/Contents/MacOS/momo"
  codesign --force --options runtime --timestamp --sign "$APP_SIGN_IDENTITY" "$STAGING_APP"
  codesign --verify --deep --strict --verbose=2 "$STAGING_APP"
else
  echo "Warning: --unsigned set; ad-hoc signing ${APP_NAME}.app." >&2
  codesign --force --timestamp=none --sign "-" "${STAGING_APP}/Contents/MacOS/momo"
  codesign --force --timestamp=none --sign "-" "$STAGING_APP"
  codesign --verify --deep --strict "$STAGING_APP"
fi

# 1. App Component Package (non-relocatable; --install-location "/Applications" keeps system dirs out of BOM)
cat > "${APP_SCRIPTS}/preinstall" <<'EOF'
#!/bin/bash
set -euo pipefail

# Only stop the active LaunchAgent when installing to the live boot volume.
# Any separately launched Momo.app instance is handled by Installer via distribution.xml <must-close>.
if [[ "${3:-/}" != "/" ]]; then
  exit 0
fi

CONSOLE_USER="$(stat -f '%Su' /dev/console 2>/dev/null || true)"
if [[ -n "$CONSOLE_USER" && "$CONSOLE_USER" != "root" && "$CONSOLE_USER" != "loginwindow" && "$CONSOLE_USER" != "_mbsetupuser" ]]; then
  CONSOLE_UID="$(id -u "$CONSOLE_USER" 2>/dev/null || true)"
  if [[ -n "$CONSOLE_UID" ]]; then
    launchctl bootout "gui/${CONSOLE_UID}/com.fieldsofland.momo" >/dev/null 2>&1 || true
  fi
fi

exit 0
EOF
chmod 755 "${APP_SCRIPTS}/preinstall"

cat > "${APP_SCRIPTS}/postinstall" <<'EOF'
#!/bin/bash
set -euo pipefail

TARGET_ROOT="${3:-/}"
APP_PATH="${TARGET_ROOT%/}/Applications/Momo.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

if [[ "$TARGET_ROOT" != "/" || ! -d "$APP_PATH" ]]; then
  exit 0
fi

CONSOLE_USER="$(stat -f '%Su' /dev/console 2>/dev/null || true)"
if [[ -n "$CONSOLE_USER" && "$CONSOLE_USER" != "root" && "$CONSOLE_USER" != "loginwindow" && "$CONSOLE_USER" != "_mbsetupuser" ]]; then
  CONSOLE_UID="$(id -u "$CONSOLE_USER" 2>/dev/null || true)"
  if [[ -n "$CONSOLE_UID" ]]; then
    if [[ -x "$LSREGISTER" ]]; then
      launchctl asuser "$CONSOLE_UID" sudo -u "$CONSOLE_USER" "$LSREGISTER" -f "$APP_PATH" >/dev/null 2>&1 || true
    fi
    # If an enabled LaunchAgent already exists from a prior install (e.g., app-only upgrade where
    # the user deselected MomoLoginItem.pkg), restore it cleanly without re-enabling disabled agents.
    PLIST_PATH="/Library/LaunchAgents/com.fieldsofland.momo.plist"
    if [[ -f "$PLIST_PATH" ]]; then
      DISABLED_STATE="$(launchctl print-disabled "gui/${CONSOLE_UID}" 2>/dev/null | grep '"com.fieldsofland.momo"' || true)"
      if [[ "$DISABLED_STATE" != *"=> disabled"* && "$DISABLED_STATE" != *"=> true"* ]]; then
        for _ in 1 2 3 4 5; do
          if launchctl bootstrap "gui/${CONSOLE_UID}" "$PLIST_PATH" >/dev/null 2>&1; then
            break
          fi
          sleep 0.3
        done
      fi
    fi
  fi
fi

exit 0
EOF
chmod 755 "${APP_SCRIPTS}/postinstall"

COMPONENT_PLIST="${WORK_DIR}/momo-app-components.plist"
pkgbuild --analyze --root "$APP_ROOT" "$COMPONENT_PLIST" >/dev/null
/usr/libexec/PlistBuddy -c "Set :0:BundleIsRelocatable false" "$COMPONENT_PLIST"
/usr/libexec/PlistBuddy -c "Set :0:BundleHasStrictIdentifier true" "$COMPONENT_PLIST"
/usr/libexec/PlistBuddy -c "Set :0:BundleIsVersionChecked true" "$COMPONENT_PLIST"
/usr/libexec/PlistBuddy -c "Set :0:BundleOverwriteAction upgrade" "$COMPONENT_PLIST"

pkgbuild \
  --root "$APP_ROOT" \
  --component-plist "$COMPONENT_PLIST" \
  --scripts "$APP_SCRIPTS" \
  --identifier "${BUNDLE_ID}.app" \
  --version "${APP_VERSION}" \
  --ownership recommended \
  --install-location "/Applications" \
  "${PKG_COMPONENTS}/MomoApp.pkg" >/dev/null

# 2. Optional CLI Symlink Component Package (/usr/local/bin/momo -> /Applications/Momo.app/Contents/MacOS/momo)
cat > "${CLI_SCRIPTS}/postinstall" <<'EOF'
#!/bin/bash
set -euo pipefail

TARGET_ROOT="${3:-/}"
BIN_DIR="${TARGET_ROOT%/}/usr/local/bin"
LINK_PATH="${BIN_DIR}/momo"
APP_BIN="/Applications/Momo.app/Contents/MacOS/momo"

if [[ -L "$BIN_DIR" ]]; then
  echo "Momo CLI postinstall: skipping because ${BIN_DIR} is a symlink." >&2
  exit 0
fi

mkdir -p "$BIN_DIR"

if [[ -L "$LINK_PATH" ]]; then
  existing_target="$(readlink "$LINK_PATH" 2>/dev/null || true)"
  if [[ "$existing_target" == "$APP_BIN" ]]; then
    ln -sfn "$APP_BIN" "$LINK_PATH"
  else
    echo "Momo CLI postinstall: leaving existing symlink ${LINK_PATH} -> ${existing_target} untouched." >&2
  fi
elif [[ ! -e "$LINK_PATH" ]]; then
  ln -s "$APP_BIN" "$LINK_PATH"
else
  echo "Momo CLI postinstall: leaving existing non-Momo file at ${LINK_PATH} untouched." >&2
fi

exit 0
EOF
chmod 755 "${CLI_SCRIPTS}/postinstall"

pkgbuild \
  --nopayload \
  --scripts "$CLI_SCRIPTS" \
  --identifier "${BUNDLE_ID}.cli" \
  --version "${APP_VERSION}" \
  "${PKG_COMPONENTS}/MomoCLI.pkg" >/dev/null

# 3. Optional Login Item Component Package (/Library/LaunchAgents/com.fieldsofland.momo.plist)
cat > "${AGENT_ROOT}/${BUNDLE_ID}.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${BUNDLE_ID}</string>
  <key>AssociatedBundleIdentifiers</key>
  <array>
    <string>${BUNDLE_ID}</string>
  </array>
  <key>ProgramArguments</key>
  <array>
    <string>/Applications/Momo.app/Contents/MacOS/momo</string>
    <string>--standby</string>
  </array>
  <key>LimitLoadToSessionType</key>
  <string>Aqua</string>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <false/>
  <key>ProcessType</key>
  <string>Interactive</string>
</dict>
</plist>
EOF
chmod 644 "${AGENT_ROOT}/${BUNDLE_ID}.plist"

cat > "${AGENT_SCRIPTS}/postinstall" <<'EOF'
#!/bin/bash
set -euo pipefail

# Only bootstrap the LaunchAgent when installing to the live boot volume
if [[ "${3:-/}" != "/" ]]; then
  exit 0
fi

CONSOLE_USER="$(stat -f '%Su' /dev/console 2>/dev/null || true)"
if [[ -z "$CONSOLE_USER" || "$CONSOLE_USER" == "root" || "$CONSOLE_USER" == "loginwindow" || "$CONSOLE_USER" == "_mbsetupuser" ]]; then
  exit 0
fi

CONSOLE_UID="$(id -u "$CONSOLE_USER" 2>/dev/null || true)"
if [[ -z "$CONSOLE_UID" ]]; then
  exit 0
fi

# Migrate any legacy per-user LaunchAgent from source installs under the console user's own UID/GID
# (never unlink inside user-controlled paths as root) so launchd never sees duplicate labels.
USER_HOME="$(dscl . -read "/Users/${CONSOLE_USER}" NFSHomeDirectory 2>/dev/null | sed -n 's/^NFSHomeDirectory: //p' || true)"
if [[ -n "$USER_HOME" ]]; then
  sudo -u "$CONSOLE_USER" /bin/bash -c '
    home="$1"
    lib="${home}/Library"
    agents="${lib}/LaunchAgents"
    legacy="${agents}/com.fieldsofland.momo.plist"
    if [[ ! -L "$home" && ! -L "$lib" && ! -L "$agents" && -f "$legacy" && ! -L "$legacy" ]]; then
      rm -f "$legacy"
    fi
  ' -- "$USER_HOME" >/dev/null 2>&1 || true
fi

PLIST_PATH="/Library/LaunchAgents/com.fieldsofland.momo.plist"
if [[ -f "$PLIST_PATH" ]]; then
  launchctl bootout "gui/${CONSOLE_UID}/com.fieldsofland.momo" >/dev/null 2>&1 || true
  # Preserve user preference if Momo Login Item was explicitly disabled in System Settings
  DISABLED_STATE="$(launchctl print-disabled "gui/${CONSOLE_UID}" 2>/dev/null | grep '"com.fieldsofland.momo"' || true)"
  if [[ "$DISABLED_STATE" == *"=> disabled"* || "$DISABLED_STATE" == *"=> true"* ]]; then
    exit 0
  fi
  BOOTSTRAPPED=0
  LAST_ERR=""
  for _ in 1 2 3 4 5; do
    if LAST_ERR="$(launchctl bootstrap "gui/${CONSOLE_UID}" "$PLIST_PATH" 2>&1)"; then
      BOOTSTRAPPED=1
      break
    fi
    sleep 0.3
  done
  if [[ "$BOOTSTRAPPED" -eq 0 ]]; then
    echo "Momo Login Item postinstall: failed to bootstrap ${PLIST_PATH} for gui/${CONSOLE_UID}: ${LAST_ERR}" >&2
  fi
fi

exit 0
EOF
chmod 755 "${AGENT_SCRIPTS}/postinstall"

pkgbuild \
  --root "$AGENT_ROOT" \
  --scripts "$AGENT_SCRIPTS" \
  --identifier "${BUNDLE_ID}.launchagent" \
  --version "${APP_VERSION}" \
  --ownership recommended \
  --install-location "/Library/LaunchAgents" \
  "${PKG_COMPONENTS}/MomoLoginItem.pkg" >/dev/null

# Installer Welcome & Conclusion copy (Light & Dark Mode adaptive)
cat > "${RESOURCES_DIR}/welcome.html" <<EOF
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<style>
  :root { color-scheme: light dark; }
  body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; font-size: 13px; line-height: 1.5; color: -apple-system-label; margin: 16px 20px; }
  @media (prefers-color-scheme: dark) { body { color: #e5e5ea; } }
  @media (prefers-color-scheme: light) { body { color: #1d1d1f; } }
  h1 { font-size: 18px; font-weight: 600; margin: 0 0 10px 0; }
  p { margin: 0 0 10px 0; }
  ul { margin: 6px 0 10px 18px; padding: 0; }
  li { margin-bottom: 6px; }
  code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 12px; }
  .meta { opacity: 0.72; font-size: 12px; }
</style>
</head>
<body>
  <h1>Install Momo ${APP_VERSION}</h1>
  <p>Momo is a native macOS trackpad motion capture HUD, curve and motion recipe library, CLI, and local MCP server.</p>
  <p>This installer sets up:</p>
  <ul>
    <li><strong>Momo.app</strong> in <code>/Applications</code></li>
    <li><strong>momo CLI</strong> symlink at <code>/usr/local/bin/momo</code> (optional)</li>
    <li><strong>Start at Login</strong> LaunchAgent so Momo stays ready in standby mode (optional)</li>
  </ul>
  <p class="meta">Requirements: ${ARCH_HUMAN}, macOS ${MIN_MACOS} or later.</p>
</body>
</html>
EOF

cat > "${RESOURCES_DIR}/conclusion.html" <<EOF
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<style>
  :root { color-scheme: light dark; }
  body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; font-size: 13px; line-height: 1.5; color: -apple-system-label; margin: 16px 20px; }
  @media (prefers-color-scheme: dark) { body { color: #e5e5ea; } }
  @media (prefers-color-scheme: light) { body { color: #1d1d1f; } }
  h1 { font-size: 18px; font-weight: 600; margin: 0 0 10px 0; }
  p { margin: 0 0 10px 0; }
  ul { margin: 6px 0 10px 18px; padding: 0; }
  li { margin-bottom: 6px; }
  code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 12px; }
</style>
</head>
<body>
  <h1>Momo Is Ready</h1>
  <p>Open <strong>Momo</strong> from <code>/Applications</code> if it is not already visible in the corner of your screen.</p>
  <ul>
    <li><strong>Hold Control + ~</strong> to capture trackpad motion (release to refine and review)</li>
    <li><strong>Tap Control + ~</strong> to open your Curves and Motion library</li>
    <li><strong>Accessibility Permission:</strong> Click <em>Grant</em> in Momo Settings (or open <em>System Settings &gt; Privacy &amp; Security &gt; Accessibility</em>) for global hotkeys and pointer lock</li>
  </ul>
  <p>Run <code>/Applications/Momo.app/Contents/MacOS/momo --help</code> (or <code>momo --help</code>) in Terminal to inspect CLI commands and the local MCP server (<code>momo mcp</code>).</p>
</body>
</html>
EOF

# Distribution XML (uses start_selected on optional choices so Installer customization works cleanly)
DIST_XML="${WORK_DIR}/distribution.xml"
cat > "${DIST_XML}" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
  <title>Momo ${APP_VERSION}</title>
  <organization>com.fieldsofland</organization>
  <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
  <options customize="allow" require-scripts="false" rootVolumeOnly="true" hostArchitectures="${HOST_ARCHS}"/>
  <volume-check>
    <allowed-os-versions>
      <os-version min="${MIN_MACOS}"/>
    </allowed-os-versions>
  </volume-check>
  <welcome file="welcome.html" mime-type="text/html"/>
  <conclusion file="conclusion.html" mime-type="text/html"/>
  <choices-outline>
    <line choice="choice.app"/>
    <line choice="choice.cli"/>
    <line choice="choice.launchagent"/>
  </choices-outline>
  <choice id="choice.app" title="Momo Application" description="Installs Momo.app into /Applications." enabled="false" start_selected="true">
    <pkg-ref id="${BUNDLE_ID}.app"/>
  </choice>
  <choice id="choice.cli" title="Command-Line Tool (momo)" description="Links /usr/local/bin/momo to Momo.app for Terminal and MCP usage." start_selected="true">
    <pkg-ref id="${BUNDLE_ID}.cli"/>
  </choice>
  <choice id="choice.launchagent" title="Start Momo at Login" description="Starts Momo automatically in corner standby mode when you log in." start_selected="true">
    <pkg-ref id="${BUNDLE_ID}.launchagent"/>
  </choice>
  <pkg-ref id="${BUNDLE_ID}.app">
    <must-close>
      <app id="${BUNDLE_ID}"/>
    </must-close>
  </pkg-ref>
  <pkg-ref id="${BUNDLE_ID}.app" version="${APP_VERSION}" onConclusion="none">MomoApp.pkg</pkg-ref>
  <pkg-ref id="${BUNDLE_ID}.cli" version="${APP_VERSION}" onConclusion="none">MomoCLI.pkg</pkg-ref>
  <pkg-ref id="${BUNDLE_ID}.launchagent" version="${APP_VERSION}" onConclusion="none">MomoLoginItem.pkg</pkg-ref>
</installer-gui-script>
EOF

if [[ "$UNSIGNED" -eq 1 ]]; then
  FINAL_NAME="Momo-${APP_VERSION}-${ARCH_LABEL}-unsigned.pkg"
elif [[ "$SKIP_NOTARIZE" -eq 1 ]]; then
  FINAL_NAME="Momo-${APP_VERSION}-${ARCH_LABEL}-unnotarized.pkg"
else
  FINAL_NAME="Momo-${APP_VERSION}-${ARCH_LABEL}.pkg"
fi
PKG_OUT="${OUT_DIR}/${FINAL_NAME}"
PKG_STAGING="${OUT_DIR}/.${FINAL_NAME}.staging.$$"
rm -f "$PKG_STAGING"

if [[ "$UNSIGNED" -eq 0 ]]; then
  echo "Building and signing installer package with: ${INSTALLER_SIGN_IDENTITY}"
  productbuild \
    --distribution "$DIST_XML" \
    --package-path "$PKG_COMPONENTS" \
    --resources "$RESOURCES_DIR" \
    --sign "$INSTALLER_SIGN_IDENTITY" \
    --timestamp \
    "$PKG_STAGING"
  echo ""
  echo "Verifying installer signature:"
  pkgutil --check-signature "$PKG_STAGING"
else
  echo "Warning: building unsigned installer package (--unsigned)." >&2
  productbuild \
    --distribution "$DIST_XML" \
    --package-path "$PKG_COMPONENTS" \
    --resources "$RESOURCES_DIR" \
    "$PKG_STAGING"
fi

NOTARIZED_STATUS="No (--skip-notarize)"
if [[ "$UNSIGNED" -eq 1 ]]; then
  NOTARIZED_STATUS="No (--unsigned)"
elif [[ "$SKIP_NOTARIZE" -eq 0 ]]; then
  echo ""
  echo "Submitting package to Apple notary service (profile: ${NOTARY_PROFILE})..."
  xcrun notarytool submit "$PKG_STAGING" --keychain-profile "$NOTARY_PROFILE" --wait
  echo "Stapling notarization ticket..."
  xcrun stapler staple "$PKG_STAGING"
  xcrun stapler validate "$PKG_STAGING"
  spctl -a -vv -t install "$PKG_STAGING"
  NOTARIZED_STATUS="Yes (stapled and Gatekeeper accepted)"
else
  echo ""
  echo "Warning: package is signed but NOT notarized (--skip-notarize). Gatekeeper will block quarantined downloads until notarized and stapled." >&2
fi

mv -f "$PKG_STAGING" "$PKG_OUT"
PKG_STAGING=""

SHA256="$(shasum -a 256 "$PKG_OUT" | awk '{print $1}')"
SIZE_BYTES="$(stat -f '%z' "$PKG_OUT")"
echo ""
echo "Built installer package:"
echo "  Package:        ${PKG_OUT}"
echo "  Commit / Build: ${GIT_SHA} (build ${BUILD_NUMBER})"
echo "  Architecture:   ${HOST_ARCHS}"
echo "  Mach-O UUID:    ${BIN_UUID}"
echo "  Size:           ${SIZE_BYTES} bytes"
echo "  SHA-256:        ${SHA256}"
echo "  App signature:  ${APP_SIGN_IDENTITY:-ad-hoc}"
echo "  Pkg signature:  ${INSTALLER_SIGN_IDENTITY:-unsigned}"
echo "  Notarized:      ${NOTARIZED_STATUS}"
