# Momo Roadmap & Feature To-Do

## Planned Features (Backlog)

### Motion Palettes
- Group easing curves, springs, bounces, and paths into named **Palettes** (for example: FactMachine, Menu, MTS, Web UI, Film).
- Fast palette switcher inside the **Curves** drawer so you only see the curves relevant to the project you are working on.
- Support saving a drawn curve or editor curve directly into a chosen palette.
- MCP support for palettes (`list_palettes`, `add_preset` with `palette`, bulk-importing a project's motion tokens from code into its own palette).
- Optional export/share of a palette as JSON, CSS custom properties, Swift tokens, or Framer/Reanimated config.

## Currently In Progress (Parallel Tracks)
- [ ] **Motion Algorithm Megaswarm + Council** (`gpt-6.3-astra` `xhigh` + 3-provider council): professional-grade smoothing, bounce/spring physics, 2D Pen-tool path fairing, intent classification, and multi-finger transform/stagger accuracy.
- [ ] **Easing & Spring Curve Editor + MCP Import** (`claude-opus-5-5`): draggable Bézier handles, numeric inputs + CSS `cubic-bezier(...)` paste, live spring physics editor, real-time motion preview, and MCP `list_presets` / `add_preset` / `delete_preset` with live HUD reload.
- [x] **Settings Panel & Copy-to-Clipboard Micro-Animation** (`t3/momo-settings-copy-feedback`, ready to merge onto `main`): Copy Only default, Auto-Paste opt-in, 6 copy formats, animated clipboard check with sparks, and live standby pill `Copied` toast.
- [x] **Core HUD Polish** (running live, ready to merge onto `main`): Wispr-style multi-screen & Space following, hardware Pointer Lock while drawing, right-side-up trackpad mapping, minimal Orbit pill, timed hotkey (`Hold` to draw / `Tap` for Curves), and **Curves** terminology.

## Future Ideas
- [ ] **Internal T3 Code Native Motion Chips:** Custom composer/thread inline pill renderer in an internal T3 Code build that recognizes Momo tokens (e.g. `In Instant (0.09, 0.70, 0.33, 1.00 / 250ms)` or `mo_xxxxxx`) and renders a native interactive pill with a hover curve preview.
- [ ] Optional macOS Menu Bar status item using the monochrome Orbit template mark (for quick quit, settings, or launch-at-login toggle).
- [ ] Signed `.app` bundle (`Momo.app`) with bundled Machined Silver `AppIcon.icns` and optional Launch at Login.
- [ ] Rename GitHub repository from `fieldsofland/motionpad` to `fieldsofland/momo`.
