# Momo Roadmap and Feature To-Do

## Shipped Foundations
- [x] **Core HUD and Hardware Polish:** Multi-screen and Space following, hardware Pointer Lock while drawing with Escape failsafe, right-side-up trackpad mapping, minimal Orbit pill, timed hotkey (`Control + ~` Hold to draw / Tap for Curves), six finishes including **Dynamic Black** OLED, and **Curves** terminology.
- [x] **Motion Algorithm Engine:** Smoothing, bounce and spring physics, 2D Pen-tool path fairing, intent classification, physical pad aspect-ratio normalization, and multi-finger transform and stagger accuracy.
- [x] **Easing and Spring Curve Editor + Live MCP Sync:** Draggable Bezier handles, scrubbable numeric inputs, CSS `cubic-bezier(...)` paste, live spring physics editor, real-time display-link motion preview, and MCP `list_presets` / `add_preset` / `delete_preset` with live HUD reload.
- [x] **Two-Page Curves and Motion Drawer + Motion Recipe Editor:** Continuous two-finger swipe between **Curves** and **Motion**, 19 animatable UI element previews with hover-intent settle, count-agnostic stagger recipes, and MCP `list_recipes` / `add_recipe` / `delete_recipe`.
- [x] **Settings Panel and Copy Feedback:** **Copy Only** default, **Auto-Paste** opt-in, six copy formats (Prompt Chip, CSS, SwiftUI, Framer, Reanimated, JSON), animated clipboard check with sparks, and live standby pill confirmation toast.
- [x] **Automatic Codebase Importer:** Scan repositories for easing curves and springs via `momo import`, Settings **Import Repo**, and the `import_from_codebase` MCP tool.
- [x] **Signed App Bundle and Installer (`scripts/install.sh`):** Signed `/Applications/Momo.app` with bundled `AppIcon.icns`, `~/.local/bin/momo` symlink, and LaunchAgent login startup logging to `~/Library/Logs/Momo.log`.

## Planned Features (Backlog)

### Motion Palettes
- Group easing curves, springs, bounces, and paths into named **Palettes** (for example: FactMachine, Menu, MTS, Web UI, Film).
- Fast palette switcher inside the **Curves** drawer so you only see the curves relevant to the project you are working on.
- Support saving a drawn curve or editor curve directly into a chosen palette.
- MCP support for palettes (`list_palettes`, `add_preset` with `palette`, bulk-importing a project's motion tokens from code into its own palette).
- Optional export/share of a palette as JSON, CSS custom properties, Swift tokens, or Framer/Reanimated config.

## Future Ideas
- [ ] **Internal T3 Code Native Motion Chips:** Custom composer/thread inline pill renderer in an internal T3 Code build that recognizes Momo tokens (for example `In Instant (0.09, 0.70, 0.33, 1.00 / 250ms)` or `mo_xxxxxx`) and renders a native interactive pill with a hover curve preview.
- [ ] Optional macOS Menu Bar status item using the monochrome Orbit template mark (for quick quit, settings, or launch-at-login toggle).
- [ ] Rename GitHub repository from `fieldsofland/motionpad` to `fieldsofland/momo`.
