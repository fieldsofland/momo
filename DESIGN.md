# Momo Design Principles

These principles govern every interaction, transition, and curve solver decision in Momo.

## 1. Never Instant, Always Magical
- No element should ever appear out of nowhere or snap instantaneously into place.
- Every state transition — expanding from the micro-pill, paging between Curves and Motion, morphing a raw jittery stroke into a refined tangential curve, revealing the contextual specimen, snapping to a screen edge — uses continuous, fluid motion with deliberate named easing curves or tuned edge-snap physics.
- When a user finishes drawing a motion, the raw trace visibly **morphs** into the refined curve or path before the contextual visual specimen blooms smoothly in the center of the trackpad glass.

## 2. Contextual Visual Specimens
After refining a gesture, Momo shows what that motion *actually feels like* right on the trackpad glass:
- **2D Position Path:** A floating modal/card gliding smoothly along the exact smoothed 2D trajectory at the captured velocity profile.
- **Easing:** A clean sliding modal/card moving along the tangential curve with the refined curve silhouette etched behind it.
- **Spring:** A sheet/card snapping into place with real physical overshoot and settle.
- **Bounce:** A dropping element striking the floor and bouncing cleanly through exact bounce keyframes.
- **Rotation:** A rotating dial/card pivoting smoothly around the normalized 2-finger midpoint.
- **Scale:** A scaling frame expanding or contracting smoothly around the midpoint.
- **Multi-Object:** Stacked layers cascading in with the exact performed stagger delays.
- **Motion Recipes:** 19 predetermined UI elements (list rows, masked text, cards, grids, sheets, modals, toasts, buttons, tabs, popovers, accordions, container morphs, rolling numbers, icon swaps, drawers, carousels, toggles, progress rings, and ambient shimmers) previewed programmatically with hover-intent settle.

## 3. Good Curves Over Raw Noise
- Raw human fingers introduce 6–10 Hz tremor and capacitive lift-off spikes.
- Curves are never blindly least-squares fitted into ugly, broken Beziers (brick-wall landings, mid-curve stalls, or accidental micro-overshoots).
- Preserve the speed peak of a decisive ease and the quiet start of an anticipation. Bezier time must always move forward.
- A floor bounce accelerates into contact. A spring overshoots and settles. Keep timed positions when a fitted curve would erase a pause, soften an impact, or invent a rebound.
- Measure angles and distances using the trackpad's physical proportions when available. A circle should stay round in the preview and the export. Older captures without dimensions keep their original square coordinates.
- Keep a shared pan, zoom, and turn on one layer even when the motions start at different times. When two fingers repeat a stroke with a delay, preserve both layers, including each stroke's windup, overshoot, and settle.

## 4. Hardware-Crafted Restraint
- Styled like a real MacBook Pro trackpad: chamfered anodized aluminum bezel, fine procedural micro-grain noise texture, recessed etched glass, and finishes matching Apple hardware (Space Gray, Space Black, Midnight, Starlight, Silver), alongside a flat `#000000` **Dynamic Black** OLED option.
- Lives quietly as a tiny corner micro-pill padded `20 pt` from the screen edge, snapping smoothly to perimeter anchors and always blooming **inward** so it never clips off-screen.
- Prompts stay readable: **Copy Only** is the default (with optional **Auto-Paste** in Settings) across six formats (Prompt Chip, CSS, SwiftUI, Framer, Reanimated, JSON). Prompt chips copy a single-line human-readable reference such as `Ease Out (0.22, 1.00, 0.36, 1.00 / 320ms / mo_xxxxxx)` (or `Silk In-Out (0.45, 0.00, 0.55, 1.00)` for duration-free presets) while saving the complete machine-readable keyframes and trajectories locally for MCP agents (`get_take`).
