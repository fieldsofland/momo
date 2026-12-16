# Momo

Native macOS trackpad motion capture HUD, curve refinement engine, CLI, and local MCP server.

Use your MacBook Force Touch trackpad to physically perform easing curves, springs, bounces, 2D position paths, 2-finger pinch scale, midpoint-normalized rotation, and multi-finger choreography — with smooth tangential curve refinement, contextual live visual specimens, personal presets, and Wispr Flow-style auto-paste straight into your coding agent.

## Features
- **Wispr Flow-style Micro-Pill & Edge Snapping:** Sits `20 pt` from any screen corner or edge, springs cleanly when dragged, and always blooms inward so it never clips off-screen.
- **MacBook Pro Hardware Finishes:** Chamfered anodized aluminum shell with fine metallic grain and recessed etched glass matching **Space Gray**, **Space Black**, **Midnight**, **Starlight**, and **Silver**.
- **Magic Morph & Contextual Specimens:** Raw hand-drawn gestures visibly morph into smooth tangential curves or silky 2D paths before blooming into a matching visual specimen (floating modal for position paths, sliding card for easing, sheet for springs, dropping card for bounces, rotating dial for rotation, scaling frame for scale, stacked cards for multi-finger stagger).
- **Curated + Personal Presets:** Built-in tangential motion presets plus 1-click saving of your own trackpad captures (`~/.momo/presets.json`).
- **Easing & Spring Editor:** Press `+` in the Presets drawer (or the pencil on any custom preset) to drag Bezier handles, tune spring physics, and feel the motion live. Paste a `cubic-bezier(...)` into any field to load it.
- **Clean Prompt Chips + Local MCP Server:** Auto-pastes a readable 1-line `[motion: ... | id:mo_xxxxxx]` reference chip into your active text box while saving complete timing, keyframe, and 2D trajectory JSON locally for MCP agents (`record_motion`, `get_take`, `list_takes`, `analyze_motion`, `list_presets`, `add_preset`, `delete_preset`).

## Quick Start

```bash
swift build -c release
./.build/release/momo
```

### Controls
- **Hold `Control + ~` (`⌃~`):** Left-hand Push-to-Talk capture (right hand glides naturally on the trackpad). Release to refine, preview, and auto-paste straight into your active text box.
- **Tap `Control + ~`:** Toggles the **Presets** & finish/hotkey drawer. Click any preset to immediately paste it.
- **`Control + ~` + `Space`:** Hands-Free Lock for independent two-hand multi-finger animation.
- **`Space`:** Redo cleanly.
- **`Escape`:** Immediate fail-safe unlock and collapse.

## CLI & Testing Harness

```bash
# Run the floating micro-pill HUD (starts collapsed at ~0% idle CPU)
./.build/release/momo

# One-shot CLI capture returning structured JSON or code snippets
./.build/release/momo record --format json

# Run the noisy-gesture curve classification & smoothing harness
./.build/release/momo harness --html harness-report.html

# Start the local stdio MCP server
./.build/release/momo mcp
```

### Importing Curves From a Codebase

Any MCP agent can add easings and springs to Momo with `add_preset`. They appear in the running HUD right away. Saving again with the same name or `id` updates the preset.

```json
{ "name": "Sheet Out", "cubicBezier": "cubic-bezier(0.22, 1, 0.36, 1)", "durationMs": 320 }
{ "name": "Modal Spring", "stiffness": 320, "damping": 26, "mass": 1 }
{ "name": "Drawer Spring", "response": 0.35, "dampingFraction": 0.85 }
{ "name": "Playful Spring", "duration": 0.5, "bounce": 0.3 }
```

See [DESIGN.md](DESIGN.md) for Momo's animation and interaction philosophy.
