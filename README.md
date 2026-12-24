<p align="center">
  <img src="Assets/AppIcon-1024.png" width="84" height="84" alt="Momo App Icon" />
</p>

<h1 align="center">Momo</h1>

<p align="center">
  A native macOS translation layer between motion designers and AI coding agents.<br />
  Perform easing curves, springs, bounces, and 2D paths directly on your MacBook Force Touch trackpad, or grab saved Curves and Motion recipes and drop them straight into your prompt or codebase.
</p>

<p align="center">
  <a href="https://github.com/fieldsofland/motionpad/releases/download/v0.2.1/Momo-0.2.1-arm64.pkg"><strong>Download Momo 0.2.1 (.pkg)</strong></a>
  &nbsp;&nbsp;/&nbsp;&nbsp;
  <a href="#how-momo-works">How It Works</a>
  &nbsp;&nbsp;/&nbsp;&nbsp;
  <a href="#local-mcp-server">MCP Setup</a>
  &nbsp;&nbsp;/&nbsp;&nbsp;
  <a href="#cli-reference">CLI</a>
</p>

<p align="center">
  <img src="Assets/momo-hero.png" width="100%" alt="Momo Curves drawer, trackpad motion capture, and Motion recipes drawer" />
</p>

## Why Momo Exists

Describing how an animation should feel in text is slow and imprecise. Asking an agent for "a snappy ease-out that settles quickly" or "a spring with slight overshoot" usually takes five rounds of tweaking numbers by hand.

Momo turns your MacBook trackpad into a physical motion input device. Hold one shortcut, move your finger the way you want the element to move, and Momo fits the raw touch timing into real easing curves, spring physics, bounce falloffs, 2D trajectories, pinch scales, rotations, or multi-finger staggers. One keypress copies a compact reference (or exact CSS, SwiftUI, Framer Motion, Reanimated, or JSON) straight to your clipboard, while saving the full motion data locally so your coding agent can inspect it over MCP.

## How Momo Works

1. **Perform a Gesture or Pick a Preset:** Hold `Control + ~` (`⌃~`) anywhere on macOS to lock the cursor and perform a motion on your Force Touch trackpad, or tap `Control + ~` to open your two-page **Curves** and **Motion** library.
2. **Refine and Preview:** Raw gestures morph into smooth tangential curves or 2D paths and play back inside a matching visual specimen (sliding card, rising sheet, dropping bounce, floating modal, rotating dial, scaling frame, or staggered rows). Open the built-in curve or recipe editor to drag Bezier handles, scrub exact numeric values, or paste any `cubic-bezier(...)` string.
3. **Send Straight to Your Agent or Code:** Press `Return` or click any curve or motion recipe to copy a single-line prompt chip such as `In Snappy (0.14, 0.85, 0.28, 1.00)` or `Ease Out (0.22, 1.00, 0.36, 1.00 / 320ms / mo_xxxxxx)` (or switch output formats in Settings for raw CSS, SwiftUI, Framer Motion, Reanimated, or JSON).

## Core Capabilities

- **Corner Micro-Pill and Edge Snapping:** Sits `20 pt` from any screen corner or edge, follows your active display and Space, springs smoothly when dragged, and always opens inward so it never clips off-screen.
- **Six Hardware Finishes:** Chamfered anodized aluminum with micro-bead grain and recessed etched glass in **Space Black**, **Space Gray**, **Midnight**, **Starlight**, and **Silver**, plus **Dynamic Black** (flat `#000000` OLED).
- **Two-Page Curves and Motion Drawer:** Two-finger horizontal swipe (or Left/Right arrows) moves continuously between **Curves** (personal easing and spring presets in `~/.momo/presets.json`) and **Motion** (reusable choreography recipes in `~/.momo/recipes.json` with live hover previews across 19 animatable UI elements).
- **Curve and Motion Editors:** Drag Bezier handles (hold `Shift` to snap), scrub numeric inputs like Figma, tune spring physics, or configure element type, role, direction, mask clipping, duration, offset, blur, and count-agnostic stagger steps.
- **Automatic Codebase Importer:** Point Momo at any repository via Settings **Import Repo**, `momo import`, or MCP `import_from_codebase` to automatically pull existing CSS, JS/TS, SwiftUI, Framer, Reanimated, and design-token curves and springs into your library.
- **Copy Only Default and Six Formats:** Defaults to **Copy Only** with optional **Auto-Paste** in Settings, outputting **Prompt Chip**, **CSS**, **SwiftUI**, **Framer**, **Reanimated**, or **JSON**.

## Installation

**Requirements:** Apple Silicon (`arm64`), macOS 14.0 or later, MacBook Force Touch trackpad (or external Magic Trackpad).

### Download the Notarized macOS Installer (`.pkg`)

Download [Momo-0.2.1-arm64.pkg](https://github.com/fieldsofland/motionpad/releases/download/v0.2.1/Momo-0.2.1-arm64.pkg) from [GitHub Releases](https://github.com/fieldsofland/motionpad/releases) and double-click to install:

- `/Applications/Momo.app` (signed, hardened runtime, Apple-notarized and stapled)
- `/usr/local/bin/momo` CLI symlink (optional, enabled by default)
- Start at Login LaunchAgent in `/Library/LaunchAgents/com.fieldsofland.momo.plist` (optional, enabled by default)

On first launch, click **Grant** in Momo Settings (or open *System Settings > Privacy & Security > Accessibility*) so Momo can listen for global hotkeys and lock the pointer while you draw.

### Install From Source

```bash
./scripts/install.sh
```

`scripts/install.sh` builds the release binary, signs `/Applications/Momo.app`, symlinks `~/.local/bin/momo`, installs a per-user LaunchAgent logging to `~/Library/Logs/Momo.log`, and launches Momo in standby mode. Pass `--skip-build`, `--no-launch`, or `--no-login-item` to customize. (If `/Applications/Momo.app` was previously installed by the `.pkg` as `root`, remove it with `sudo rm -rf /Applications/Momo.app` first.)

To build a signed and notarized `.pkg` locally:

```bash
# Signed and notarized release package (requires a stored notarytool keychain profile)
./scripts/build-pkg.sh --notary-profile <keychain-profile>

# Locally signed unnotarized package (outputs dist/Momo-0.2.1-arm64-unnotarized.pkg)
./scripts/build-pkg.sh --skip-notarize
```

To regenerate `Assets/AppIcon.icns` and `Assets/AppIcon-1024.png` from the Starlight Kinetic Cut vector generator:

```bash
swift scripts/generate-app-icon.swift
```

## Controls

| Shortcut | Action |
| --- | --- |
| **Hold `Control + ~` (`⌃~`)** | Push-to-Talk trackpad capture (release to refine and review) |
| **Tap `Control + ~`** | Toggle the **Curves and Motion** drawer |
| **`Trigger + Space`** | Hands-Free Lock for two-hand or multi-finger capture |
| **`Space`** | Redo capture with a brief 3-2-1 countdown |
| **`Return`** | Copy or send the current take from Review (or finish an active capture) |
| **`Escape`** | Immediate fail-safe pointer unlock and collapse |

Trigger choices (`Control + ~`, `Left Control`, `Left Option`, `Hold ~`), delivery mode, copy format, finish, and Accessibility status are configurable in **Settings**.

## Local MCP Server

Momo ships with a local stdio MCP server (`momo mcp`) exposing 11 tools:

- **Capture and Takes:** `record_motion`, `list_takes`, `get_take`, `analyze_motion`
- **Curve Presets:** `list_presets`, `add_preset`, `delete_preset`
- **Motion Recipes:** `list_recipes`, `add_recipe`, `delete_recipe`
- **Codebase Discovery:** `import_from_codebase`

Add Momo to any MCP-compatible coding agent (Claude Code, Codex, Cursor, T3 Code):

```json
{
  "mcpServers": {
    "momo": {
      "command": "/Applications/Momo.app/Contents/MacOS/momo",
      "args": ["mcp"]
    }
  }
}
```

Any curves or recipes added through MCP sync into `~/.momo/` and appear live inside the running HUD immediately.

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

See [DESIGN.md](DESIGN.md) for Momo's motion language and interaction philosophy.

## Uninstall

To remove Momo installed via the `.pkg` installer or `scripts/install.sh`:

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

Your personal curves, recipes, and takes remain safely in `~/.momo/` unless you remove that folder manually.
