#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Momo"
BUNDLE_ID="com.fieldsofland.momo"
APP_DEST="/Applications/${APP_NAME}.app"
CLI_DIR="${HOME}/.local/bin"
CLI_DEST="${CLI_DIR}/momo"
LAUNCH_AGENTS_DIR="${HOME}/Library/LaunchAgents"
LAUNCH_AGENT_PLIST="${LAUNCH_AGENTS_DIR}/${BUNDLE_ID}.plist"
LOG_DIR="${HOME}/Library/Logs"
LOG_PATH="${LOG_DIR}/Momo.log"
APP_VERSION="0.2.1"

SKIP_BUILD=0
NO_LAUNCH=0
NO_LOGIN_ITEM=0

for arg in "$@"; do
  case "$arg" in
    --skip-build) SKIP_BUILD=1 ;;
    --no-launch) NO_LAUNCH=1 ;;
    --no-login-item) NO_LOGIN_ITEM=1 ;;
    -h|--help)
      cat <<'EOF'
Usage: scripts/install.sh [--skip-build] [--no-launch] [--no-login-item]

Builds Momo in release mode, packages and signs /Applications/Momo.app,
symlinks ~/.local/bin/momo, installs the LaunchAgent for login startup,
and starts Momo in standby mode.
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

if [[ ! -w "/Applications" ]] || { [[ -e "$APP_DEST" ]] && [[ ! -w "$APP_DEST" ]]; }; then
  echo "Error: cannot write to ${APP_DEST}. Check permissions on /Applications." >&2
  exit 1
fi

cd "$REPO_ROOT"

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  echo "Building release binary..."
  swift build -c release
fi

BIN_PATH="${REPO_ROOT}/.build/release/momo"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Release binary not found at ${BIN_PATH}" >&2
  exit 1
fi

BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

if [[ -n "${MOMO_SIGN_IDENTITY:-}" ]]; then
  SIGN_IDENTITY="$MOMO_SIGN_IDENTITY"
else
  SIGN_IDENTITY="$(
    security find-identity -v -p codesigning 2>/dev/null \
      | awk -F'"' '/Developer ID Application:/ { print $2; exit }'
  )"
  if [[ -z "$SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY="$(
      security find-identity -v -p codesigning 2>/dev/null \
        | awk -F'"' '/Apple Development:/ { print $2; exit }'
    )"
  fi
  if [[ -z "$SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY="-"
  fi
fi

STAGING_DIR="$(mktemp -d /tmp/momo-bundle.XXXXXX)"
trap 'rm -rf "$STAGING_DIR"' EXIT
STAGING_APP="${STAGING_DIR}/${APP_NAME}.app"

mkdir -p "${STAGING_APP}/Contents/MacOS" "${STAGING_APP}/Contents/Resources"
cp "$BIN_PATH" "${STAGING_APP}/Contents/MacOS/momo"
chmod 755 "${STAGING_APP}/Contents/MacOS/momo"

if [[ -f "${REPO_ROOT}/Assets/AppIcon.icns" ]]; then
  cp "${REPO_ROOT}/Assets/AppIcon.icns" "${STAGING_APP}/Contents/Resources/AppIcon.icns"
fi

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
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSSupportsAutomaticGraphicsSwitching</key>
  <true/>
</dict>
</plist>
EOF

echo "Signing ${APP_NAME}.app with: ${SIGN_IDENTITY}"
if [[ "$SIGN_IDENTITY" == Developer\ ID\ Application:* ]]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "${STAGING_APP}/Contents/MacOS/momo"
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$STAGING_APP"
else
  codesign --force --timestamp=none --sign "$SIGN_IDENTITY" "${STAGING_APP}/Contents/MacOS/momo"
  codesign --force --timestamp=none --sign "$SIGN_IDENTITY" "$STAGING_APP"
fi
codesign --verify --deep --strict "$STAGING_APP"

UID_NUM="$(id -u)"

echo "Stopping any running Momo HUD instances..."
launchctl bootout "gui/${UID_NUM}/${BUNDLE_ID}" >/dev/null 2>&1 || true

# Stop only anchored Momo HUD binaries (skip unrelated processes and CLI/MCP subcommands)
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  pid="${line%% *}"
  rest="${line#* }"
  exe="${rest%% *}"
  if [[ "$pid" == "$$" || "$pid" == "$PPID" ]]; then
    continue
  fi
  case "$exe" in
    /Applications/Momo.app/Contents/MacOS/momo|/usr/local/bin/momo|*/.local/bin/momo|*/.build/release/momo|*/.build/debug/momo) ;;
    *) continue ;;
  esac
  args_after_exe=""
  if [[ "$rest" == *" "* ]]; then
    args_after_exe="${rest#* }"
    args_after_exe="${args_after_exe#"${args_after_exe%%[![:space:]]*}"}"
  fi
  subcmd="${args_after_exe%% *}"
  case "$subcmd" in
    mcp|harness|list|show|import|snapshot-ui|collect|record) continue ;;
  esac
  kill "$pid" >/dev/null 2>&1 || true
done < <(ps -axo pid=,args= 2>/dev/null | sed -e 's/^[[:space:]]*//' || true)

sleep 0.3

echo "Installing to ${APP_DEST}..."
BACKUP_APP=""
if [[ -e "$APP_DEST" ]]; then
  BACKUP_APP="/Applications/.${APP_NAME}.app.backup.$$"
  mv "$APP_DEST" "$BACKUP_APP"
fi

if ! mv "$STAGING_APP" "$APP_DEST"; then
  if [[ -n "$BACKUP_APP" && -e "$BACKUP_APP" ]]; then
    mv "$BACKUP_APP" "$APP_DEST" >/dev/null 2>&1 || true
  fi
  echo "Error: failed to move staged app into ${APP_DEST}; restored previous installation." >&2
  exit 1
fi

if [[ -n "$BACKUP_APP" && -e "$BACKUP_APP" ]]; then
  rm -rf "$BACKUP_APP"
fi

xattr -dr com.apple.quarantine "$APP_DEST" >/dev/null 2>&1 || true

# Refresh LaunchServices registration so Spotlight / Finder see the icon and bundle immediately
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DEST" >/dev/null 2>&1 || true

mkdir -p "$CLI_DIR"
if [[ -L "$CLI_DEST" ]]; then
  existing_cli_target="$(readlink "$CLI_DEST" 2>/dev/null || true)"
  if [[ "$existing_cli_target" == "${APP_DEST}/Contents/MacOS/momo" ]]; then
    ln -sfn "${APP_DEST}/Contents/MacOS/momo" "$CLI_DEST"
  else
    echo "Warning: leaving existing symlink ${CLI_DEST} -> ${existing_cli_target} untouched." >&2
  fi
elif [[ ! -e "$CLI_DEST" ]]; then
  ln -s "${APP_DEST}/Contents/MacOS/momo" "$CLI_DEST"
else
  echo "Warning: leaving existing non-Momo file at ${CLI_DEST} untouched." >&2
fi

mkdir -p "$LOG_DIR"

if [[ -f "/Library/LaunchAgents/${BUNDLE_ID}.plist" ]]; then
  echo "Note: /Library/LaunchAgents/${BUNDLE_ID}.plist is present from a .pkg install; remove it with sudo rm if you want only the per-user LaunchAgent." >&2
fi

if [[ "$NO_LOGIN_ITEM" -eq 0 ]]; then
  mkdir -p "$LAUNCH_AGENTS_DIR"
  cat > "$LAUNCH_AGENT_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>${BUNDLE_ID}</string>
  <key>ProgramArguments</key>
  <array>
    <string>${APP_DEST}/Contents/MacOS/momo</string>
    <string>--standby</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <false/>
  <key>ProcessType</key>
  <string>Interactive</string>
  <key>StandardOutPath</key>
  <string>${LOG_PATH}</string>
  <key>StandardErrorPath</key>
  <string>${LOG_PATH}</string>
</dict>
</plist>
EOF
else
  if [[ -f "$LAUNCH_AGENT_PLIST" ]]; then
    rm -f "$LAUNCH_AGENT_PLIST"
  fi
fi

if [[ "$NO_LAUNCH" -eq 0 ]]; then
  : > "$LOG_PATH"
  if [[ "$NO_LOGIN_ITEM" -eq 0 ]]; then
    DISABLED_STATE="$(launchctl print-disabled "gui/${UID_NUM}" 2>/dev/null | grep "\"${BUNDLE_ID}\"" || true)"
    if [[ "$DISABLED_STATE" == *"=> disabled"* || "$DISABLED_STATE" == *"=> true"* ]]; then
      echo "LaunchAgent ${BUNDLE_ID} is disabled in System Settings; leaving it disabled."
    else
      echo "Starting Momo via LaunchAgent..."
      BOOTSTRAPPED=0
      for _ in 1 2 3 4 5; do
        if launchctl bootstrap "gui/${UID_NUM}" "$LAUNCH_AGENT_PLIST" >/dev/null 2>&1; then
          BOOTSTRAPPED=1
          break
        fi
        sleep 0.3
      done
      if [[ "$BOOTSTRAPPED" -eq 0 ]]; then
        launchctl bootstrap "gui/${UID_NUM}" "$LAUNCH_AGENT_PLIST"
      fi
    fi
  else
    echo "Launching ${APP_DEST}..."
    open -a "$APP_DEST"
  fi
fi

echo ""
echo "Installed:"
echo "  App:          ${APP_DEST}"
echo "  CLI:          ${CLI_DEST} -> ${APP_DEST}/Contents/MacOS/momo"
if [[ "$NO_LOGIN_ITEM" -eq 0 ]]; then
  echo "  LaunchAgent:  ${LAUNCH_AGENT_PLIST}"
  echo "  Log:          ${LOG_PATH}"
fi
echo "  Signed by:    ${SIGN_IDENTITY}"
