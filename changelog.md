# Changelog

## December 16, 2026

### Gesture Capture And Playback

- Momo trims resting contact at the start and end of a stroke. Pauses, reversals and sharp impacts inside the stroke keep their recorded timing.
- Easing curves preserve fast mid-stroke acceleration while keeping time strictly increasing. Momo checks spring and floor-bounce fits against the gesture and keeps position keyframes when a single curve would lose motion.
- Paths store cubic geometry, an arc-length timing curve and joint X/Y error. Pinches and rotations share a midpoint and clock. Staggered tracks start and stop with each finger’s motion. A pinch or pivot ends at the earlier of the last movement and the first lift. Parallel strokes with different start times play as separate objects even when both fingers stay down.
- A rejected gesture now clears the recording and restores input handling for the current capture mode.
- Momo uses the trackpad’s measured width and height to preserve circles, rotation angles and pinch distances. When the device dimensions are unavailable, it keeps the original square coordinate system. Path exports start at the layer’s position and use 100 display units per pad height.
- The dataset harness checks playback error, contact timing and lost motion against the recorded touches. It also compares the exported easing curve’s progress and peak speed with the original swipe. Labeled recordings still have to match their expected gesture.
- Exports use reduced position and transform keyframes. Selecting Raw for a scalar gesture exports the recorded samples. Older takes can play from their saved samples.
- Run `python3 Tools/MotionReview/run.py` to compare local recordings with the original solver in `momo-algo-review.html`. Add `--pad-aspect-ratio WIDTH_DIVIDED_BY_HEIGHT` to test an assumed surface for recordings without dimensions. The report embeds the recordings and stays out of Git. Saved takes lack sensor frames, so the report reconstructs them from the available points or fitted tracks.
