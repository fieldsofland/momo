# Momo

Native macOS trackpad motion capture HUD, curve refinement engine, motion recipe library, CLI, and local MCP server.

Use your MacBook Force Touch trackpad to physically perform easing curves, springs, bounces, 2D position paths, 2-finger pinch scale, midpoint-normalized rotation, and multi-finger choreography with smooth tangential curve refinement, contextual live visual specimens, personal presets, reusable motion recipes, and one-click clipboard or auto-paste delivery into your coding agent.

## Features
- **Corner Micro-Pill and Edge Snapping:** Sits `20 pt` from any screen corner or edge, follows the active display and Space, springs cleanly when dragged, and always blooms inward so it never clips off-screen.
- **Six Hardware Finishes:** Chamfered anodized aluminum shell with fine metallic grain and recessed etched glass matching **Space Gray**, **Space Black**, **Midnight**, **Starlight**, and **Silver**, plus **Dynamic Black** (flat `#000000` OLED finish).
- **Two-Page Curves and Motion Drawer:** Two-finger horizontal swipe (or Left/Right arrows) switches continuously between **Curves** (built-in and personal easing/spring presets in `~/.momo/presets.json`) and **Motion** (reusable choreography recipes in `~/.momo/recipes.json` with a live programmatic hover preview across 19 animatable UI elements).
- **Magic Morph and Contextual Specimens:** Raw hand-drawn gestures visibly morph into smooth tangential curves or silky 2D paths before blooming into a matching visual specimen (floating modal for position paths, sliding card for easing, sheet for springs, dropping card for bounces, rotating dial for rotation, scaling frame for scale, stacked cards for multi-finger stagger).
- **Easing and Spring Curve Editor:** Press `+` on the **Curves** page (or the pencil icon on any custom preset) to drag Bezier handles, scrub exact numeric fields, tune spring physics, and preview motion live. Paste a `cubic-bezier(...)` into any field to load it.
- **Motion Recipe Editor:** Press `+` on the **Motion** page (or edit any recipe) to configure element type, role, curve, direction, mask clipping, duration, count-agnostic stagger step, offset, and blur with a live 60fps preview.
- **Copy Only Default and Six Output Formats:** Defaults to **Copy Only** with optional **Auto-Paste** in Settings, and supports six formats: **Prompt Chip**, **CSS**, **SwiftUI**, **Framer**, **Reanimated**, and **JSON**. Prompt chips copy a concise single-line reference such as `Ease Out (0.22, 1.00, 0.36, 1.00 / 320ms / mo_xxxxxx)` (or `Silk In-Out (0.45, 0.00, 0.55, 1.00)` for duration-free curves) alongside rich HTML/RTF pills while saving complete timing, keyframe, and 2D trajectory JSON locally for MCP agents.
- **Automatic Codebase Importer:** Scan any repository or folder for CSS, JS/TS, SwiftUI, Framer, Reanimated, and token files via `momo import`, Settings **Import Repo**, or the `import_from_codebase` MCP tool.
- **Local MCP Server (11 Tools):** Exposes `record_motion`, `list_takes`, `get_take`, `analyze_motion`, `list_presets`, `add_preset`, `delete_preset`, `list_recipes`, `add_recipe`, `delete_recipe`, and `import_from_codebase` over stdio.

## Installation and Quick Start

**Requirements:** Apple Silicon (`arm64`), macOS 14.0 or later.

### Install With the macOS Package Installer (`.pkg`)

Download `Momo-0.2.1-arm64.pkg` from the [GitHub Releases](https://github.com/fieldsofland/motionpad/releases) page, or build a signed and notarized installer locally:

```bash
# Signed and notarized release package (requires a stored notarytool keychain profile)
./scripts/build-pkg.sh --notary-profile <keychain-profile>

# Locally signed unnotarized package (outputs dist/Momo-0.2.1-arm64-unnotarized.pkg)
./scripts/build-pkg.sh --skip-notarize
```

`scripts/build-pkg.sh` builds a clean release binary, strips local debug paths, signs `Momo.app` with hardened runtime, and outputs `dist/Momo-0.2.1-arm64.pkg` (when notarized) installing `/Applications/Momo.app`, an optional `/usr/local/bin/momo` CLI symlink, and an optional Start at Login LaunchAgent.

### Install Signed App Bundle From Source

```bash
./scripts/install.sh
```

`scripts/install.sh` builds the release binary, packages and signs `/Applications/Momo.app`, symlinks `~/.local/bin/momo`, installs a per-user LaunchAgent logging to `~/Library/Logs/Momo.log`, and launches Momo in standby mode. Pass `--skip-build`, `--no-launch`, or `--no-login-item` to customize. (If `/Applications/Momo.app` was previously installed by the `.pkg` as `root`, remove it with `sudo rm -rf /Applications/Momo.app` before switching to a source install.)

To regenerate `Assets/AppIcon.icns` and `Assets/AppIcon-1024.png` from the Starlight Kinetic Cut vector spec:

```bash
swift scripts/generate-app-icon.swift
```

### Run Directly From Source

```bash
swift build -c release
./.build/release/momo
```

### Controls
- **Hold `Control + ~` (`⌃~`):** Left-hand Push-to-Talk capture (right hand glides naturally on the trackpad). Release to refine and review.
- **Tap `Control + ~`:** Toggles the **Curves and Motion** drawer. Click any curve or motion recipe to copy or paste it immediately.
- **`Trigger + Space`:** Hands-Free Lock for independent two-hand multi-finger animation.
- **`Space`:** Redo with a brief 3-2-1 countdown from Review or the drawer.
- **`Return`:** Copy/send the current take from Review (or finish an active capture).
- **`Escape`:** Immediate fail-safe pointer unlock and collapse.

Trigger choices (`Control + ~`, `Left Control`, `Left Option`, `Hold ~`), delivery mode, copy format, finish, and Accessibility permission status are configurable in **Settings**.

## CLI Reference

```bash
# Run the floating micro-pill HUD (starts in standby pill; pass --open to expand immediately)
momo [hud] [--standby | --open] [--context card|sheet|modal|list|canvas|path] [--time-scale <n>]

# One-shot capture returning structured JSON or framework snippets on stdout
momo record [--context card|sheet|modal|list|canvas|path] [--format json|css|framer|swiftui|reanimated|remotion|ae] [--time-scale <n>]

# List recent saved takes in ~/.momo/takes/ or inspect one take as JSON
momo list
momo show <id>

# Scan a repository or folder for easing curves and springs
momo import <path> [--dry-run] [--json] [--max <n>]

# Run the curve classification and smoothing harness
momo harness [--dataset ./dataset] [--html <output.html>] [--json-out <output.json>]

# Open the Dev Dataset Collector window for rapid-fire labeled captures
momo collect [--dir ./dataset]

# Render @2x Retina offscreen PNG snapshots of all HUD states and motion previews
momo snapshot-ui [--out ./ui-snapshots] [--dataset ./dataset]

# Start the local stdio MCP server
momo mcp
```

## Importing Curves From a Codebase

You can import motion tokens automatically with `momo import /path/to/repo` (or Settings **Import Repo**, or the `import_from_codebase` MCP tool), or let any MCP agent add individual easings, springs, and motion recipes via `add_preset` and `add_recipe`. Changes appear in the running HUD right away. Saving again with the same name or `id` updates the item.

```json
{ "name": "Sheet Out", "cubicBezier": "cubic-bezier(0.22, 1, 0.36, 1)", "durationMs": 320 }
{ "name": "Modal Spring", "stiffness": 320, "damping": 26, "mass": 1 }
{ "name": "Drawer Spring", "response": 0.35, "dampingFraction": 0.85 }
{ "name": "Playful Spring", "duration": 0.5, "bounce": 0.3 }
```

See [DESIGN.md](DESIGN.md) for Momo's animation and interaction philosophy.

## Uninstall

To completely remove Momo installed via the `.pkg` installer or `scripts/install.sh`:

```bash
launchctl bootout "gui/$(id -u)/com.fieldsofland.momo" 2>/dev/null || true
sudo rm -rf /Applications/Momo.app /Library/LaunchAgents/com.fieldsofland.momo.plist
rm -f ~/Library/LaunchAgents/com.fieldsofland.momo.plist
if [ "$(readlink /usr/local/bin/momo 2>/dev/null)" = "/Applications/Momo.app/Contents/MacOS/momo" ]; then
  sudo rm -f /usr/local/bin/momo
fi
if [ "$(readlink ~/.local/bin/momo 2>/dev/null)" = "/Applications/Momo.app/Contents/MacOS/momo" ]; then
  rm -f ~/.local/bin/momo
fi
sudo pkgutil --forget com.fieldsofland.momo.app 2>/dev/null || true
sudo pkgutil --forget com.fieldsofland.momo.cli 2>/dev/null || true
sudo pkgutil --forget com.fieldsofland.momo.launchagent 2>/dev/null || true
```

Your personal curves, recipes, and takes remain untouched in `~/.momo/` unless you remove that folder manually.
