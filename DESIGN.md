# MotionPad Design Principles

These principles govern every interaction, transition, and curve solver decision in MotionPad.

## 1. Never Instant, Always Magical
- No element should ever appear out of nowhere or snap instantaneously into place.
- Every state transition — expanding from the micro-pill, morphing a raw jittery stroke into a refined tangential curve, revealing the contextual specimen, snapping to a screen edge — uses continuous, fluid motion with deliberate easing or tuned springs.
- When a user finishes drawing a motion, the raw trace visibly **morphs** into the refined curve/path before the contextual visual specimen blooms smoothly in the center of the trackpad glass.

## 2. Contextual Visual Specimens
After refining a gesture, MotionPad shows what that motion *actually feels like* right on the trackpad glass:
- **2D Position Path:** A floating modal/card gliding smoothly along the exact smoothed 2D trajectory at the captured velocity profile.
- **Easing:** A clean sliding modal/card moving along the tangential curve with the refined curve silhouette etched behind it.
- **Spring:** A sheet/card snapping into place with real physical overshoot and settle.
- **Bounce:** A dropping element striking the floor and bouncing cleanly through exact bounce keyframes.
- **Rotation:** A rotating dial/card pivoting smoothly around the normalized 2-finger midpoint.
- **Scale:** A scaling frame expanding or contracting smoothly around the midpoint.
- **Multi-Object:** Stacked layers cascading in with the exact performed stagger delays.

## 3. Good Curves Over Raw Noise
- Raw human fingers introduce 6–10 Hz tremor and capacitive lift-off spikes.
- Curves are never blindly least-squares fitted into ugly, broken Béziers (brick-wall landings, mid-curve stalls, or accidental micro-overshoots).
- MotionPad prioritizes **tangential, predictable easing families** (`Ease Out`, `Ease In-Out`, `Ease In`, and intentional `Overshoot Out`), clearly separates **2D spatial paths** from **1D timing curves**, distinguishes **floor bounces** (`0 -> 1 -> 0.7 -> 1`) from **springs** (`> 5.5%` overshoot) and **monotonic easing**, and smooths 2D trajectories while faithfully preserving the designer's velocity profile.

## 4. Hardware-Crafted Restraint
- Styled like a real MacBook Pro trackpad: chamfered anodized aluminum bezel, fine procedural micro-grain noise texture, recessed etched glass, and finishes matching Apple hardware (Space Gray, Space Black, Midnight, Starlight, Silver).
- Lives quietly as a tiny Wispr-style micro-pill padded `20 pt` from the screen edge, snapping smoothly with spring physics to perimeter anchors and always blooming **inward** so it never clips off-screen.
- Prompts stay readable: auto-pasting drops a clean single-line `[motion: ... | id:mp_xxxxxx]` reference chip rather than a wall of raw JSON, while saving the complete machine-readable keyframes and trajectories locally for MCP agents (`get_take`).
