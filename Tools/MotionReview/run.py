#!/usr/bin/env python3
"""Benchmark two builds of MotionAnalyzer on identical inputs and write a review page.

    python3 Tools/MotionReview/run.py
    python3 Tools/MotionReview/run.py --after-src /path/to/Sources/MomoCore
    python3 Tools/MotionReview/run.py --baseline-ref c15ac24 --out momo-algo-review.html
    python3 Tools/MotionReview/run.py --json-out momo-algo-review.json

"Before" is Sources/MomoCore at --baseline-ref, taken with `git archive`. "After" is
--after-src, which defaults to the working tree this script sits in. Both are compiled
with driver.swift and fed the same frames. Each is played by the HUD rules that match its
MomoCore, copied in driver.swift. Standard library only, no network.

--json-out writes the same numbers without time series. --self-test-out writes a copy of
the page that exercises every capture and channel when opened and prints the result.
"""

import argparse
import bisect
import datetime
import hashlib
import io
import json
import math
import shutil
import subprocess
import sys
import tarfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
TAKE_IDS = [
    "rx669p", "gfaewh", "6q2a2e", "ykg9w5", "8chtrb",
    "wsm4wv", "p7rgr6", "dxuyxb", "f4x3xf", "dmuvfx",
]
GRID_MS = 8.0
VELOCITY_HALF_WINDOW_MS = 16.0
BUILDS = ("before", "after")
KINDS_1D = ("easing", "spring", "bounce")
KINDS_TRANSFORM = ("rotation", "scale", "transform")


# ---------------------------------------------------------------------------
# Repository, sources and compilation
# ---------------------------------------------------------------------------

def run(args, cwd=None, data=None, timeout=None):
    return subprocess.run(args, cwd=cwd, input=data, capture_output=True, timeout=timeout)


def git(repo, *args):
    result = run(["git", *args], cwd=repo)
    if result.returncode != 0:
        sys.exit(f"git {' '.join(args)} failed: {result.stderr.decode().strip()}")
    return result.stdout


def main_worktree(repo):
    for line in git(repo, "worktree", "list", "--porcelain").decode().splitlines():
        if line.startswith("worktree "):
            return Path(line[len("worktree "):])
    return repo


def export_baseline(repo, ref, dest):
    archive = git(repo, "archive", "--format=tar", ref, "Sources/MomoCore")
    dest.mkdir(parents=True)
    with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
        for member in tar.getmembers():
            if member.isfile() and member.name.endswith(".swift"):
                target = dest / Path(member.name).relative_to("Sources/MomoCore")
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(tar.extractfile(member).read())


# HUD functions that driver.swift copies, and their fingerprints for each playback contract:
# v1 is c15ac24, v2 is timed cubic paths, sampled transforms and recorded track progress,
# v3 adds spring settling and the hold after short gestures.
# v4 shares the returning-finger projection with MomoCore.
# v5 uses the captured pad proportions in playback and geometry.
# v6 also uses them to project staggered tracks onto the card rail.
HUD_FUNCTIONS = (
    ("TrackpadCanvasView.swift", ("contextualSpecimen", "evalValue", "trackProgress", "playbackKeyframes")),
    ("MomoState.swift", ("tickReplayClock",)),
)
HUD_COPIES = {"v1": "2fcc8cbc7f9c", "v2": "888c86bf4968", "v3": "e1cde20afd00", "v4": "04575f530ef8", "v5": "b2eeedefedd9", "v6": "fe43206b17f8"}


def swift_function(source, name):
    """Text of one function, found by brace matching. Empty when absent."""
    start = source.find(f"func {name}(")
    if start < 0:
        return ""
    depth = 0
    for index in range(source.index("{", start), len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    return ""


def hud_warning(label, read, contract):
    """Say when the app's playback code is no longer what driver.swift copies."""
    digest = hashlib.sha256()
    try:
        for name, functions in HUD_FUNCTIONS:
            source = read(name)
            if contract >= "v5" and name == "TrackpadCanvasView.swift":
                functions += ("mapPadPoint",)
            for function in functions:
                digest.update(" ".join(swift_function(source, function).split()).encode() + b"\0")
    except FileNotFoundError:
        return f"{label} HUD sources were not found, so its playback rules follow MomoCore alone."
    if digest.hexdigest()[:12] != HUD_COPIES[contract]:
        return (f"{label} HUD playback functions differ from the copy in driver.swift, so its cards "
                "and card scores may not match the app.")
    return None


def playback_contract(core_dir):
    text = "".join(p.read_text() for p in sorted(core_dir.rglob("*.swift")))
    timed = "struct PathEvaluator" in text
    sampled = "func sample(at progress: Double) -> TransformKeyframe" in text
    if timed != sampled:
        sys.exit(f"{core_dir} has only part of the new playback contract. Update driver.swift first.")
    if not timed:
        return "v1"
    if "func specimenProgress(at time: Double, padAspectRatio:" in text:
        return "v6"
    if "let padAspectRatio: Double?" in text:
        return "v5"
    if "func specimenProgress(at" in text:
        return "v4"
    return "v3" if "func playbackDurationMs(capturedMs" in text else "v2"


def checkout_of(directory):
    """Commit that the After sources sit on, without touching the index."""
    head = run(["git", "rev-parse", "--short", "HEAD"], cwd=directory)
    if head.returncode != 0:
        return "not in a git checkout"
    dirty = run(["git", "--no-optional-locks", "status", "--porcelain", "--", "."], cwd=directory)
    note = " with uncommitted changes" if dirty.stdout.strip() else ""
    return f"at {head.stdout.decode().strip()}{note}"


def source_hash(directory):
    digest = hashlib.sha256()
    for path in sorted(directory.rglob("*.swift")):
        digest.update(str(path.relative_to(directory)).encode())
        digest.update(b"\0")
        digest.update(path.read_bytes())
        digest.update(b"\0")
    return digest.hexdigest()


def snapshot_after(core_dir, dest):
    """Copy the After sources and HUD files, so one run hashes, classifies and compiles the same bytes.

    The live checkout can change while swiftc reads it. Retries until a copy matches it.
    """
    app = [core_dir.parent / "MomoApp" / name for name, _ in HUD_FUNCTIONS]
    for _ in range(5):
        shutil.rmtree(dest, ignore_errors=True)
        (dest / "MomoApp").mkdir(parents=True)
        shutil.copytree(core_dir, dest / "MomoCore")
        copied = [p for p in app if p.is_file()]
        for path in copied:
            shutil.copyfile(path, dest / "MomoApp" / path.name)
        time.sleep(1)
        if source_hash(core_dir) == source_hash(dest / "MomoCore") and all(
                p.read_bytes() == (dest / "MomoApp" / p.name).read_bytes() for p in copied):
            return dest / "MomoCore"
    sys.exit(f"{core_dir} kept changing while it was being copied. Run again when it settles.")


def compile_driver(core_dir, build_root, label):
    """Compile driver.swift with one copy of MomoCore. Cached by source hash."""
    driver = HERE / "driver.swift"
    contract = playback_contract(core_dir)
    flags = [item for name in ("v2", "v3", "v4", "v5", "v6") if name <= contract
             for item in ("-D", f"MOMO_CONTRACT_{name.upper()}")]
    seed = source_hash(core_dir) + driver.read_text() + " ".join(flags)
    out_dir = build_root / hashlib.sha256(seed.encode()).hexdigest()[:16]
    binary = out_dir / "momo-review"
    if binary.exists():
        return binary
    out_dir.mkdir(parents=True, exist_ok=True)
    main = out_dir / "main.swift"
    shutil.copyfile(driver, main)
    sources = sorted(str(p) for p in core_dir.rglob("*.swift"))
    print(f"Compiling the {label} build ({len(sources)} MomoCore files)...", flush=True)
    partial = out_dir / "momo-review.partial"
    result = run(["swiftc", "-O", "-swift-version", "6", *flags, *sources, str(main), "-o", str(partial)])
    if result.returncode != 0:
        sys.exit(f"swiftc failed for the {label} build:\n{result.stderr.decode()}")
    partial.rename(binary)
    return binary


# ---------------------------------------------------------------------------
# Inputs
# ---------------------------------------------------------------------------

def touch(finger, t_ms, x, y):
    return {"id": finger, "tMs": t_ms, "x": x, "y": y, "vx": 0.0, "vy": 0.0, "size": 1.0, "state": 5}


def lerp_series(series, t):
    """Linear interpolation over [(t, a, b, ...)] sorted by t, clamped at both ends."""
    if t <= series[0][0]:
        return series[0][1:]
    if t >= series[-1][0]:
        return series[-1][1:]
    hi = bisect.bisect_left(series, (t,))
    lo = hi - 1
    a, b = series[lo], series[hi]
    f = (t - a[0]) / max(1e-9, b[0] - a[0])
    return tuple(a[i] + (b[i] - a[i]) * f for i in range(1, len(a)))


def extract_tracks(frames):
    """Per-finger (t, x, y) lists, mirroring SignalProcessor.extractTracks."""
    by_finger = {}
    for frame in frames:
        for t in frame["touches"]:
            by_finger.setdefault(t["id"], []).append((t["tMs"], t["x"], t["y"]))
    tracks = {}
    for finger, samples in by_finger.items():
        samples.sort(key=lambda s: s[0])
        deduped = []
        for s in samples:
            if deduped and abs(s[0] - deduped[-1][0]) < 0.05:
                deduped[-1] = s
            else:
                deduped.append(s)
        if len(deduped) >= 2:
            tracks[finger] = deduped
    return tracks


def dataset_captures(directory):
    captures = []
    for path in sorted(directory.glob("*.json")):
        doc = json.loads(path.read_text())
        if not doc.get("frames"):
            continue
        captures.append({
            "id": doc["id"],
            "group": "dataset",
            "title": doc["id"],
            "frames": doc["frames"],
            "reference": "Input is the raw recorded frames",
            "intent": f"Dataset label: {doc.get('label', 'none')}"
                      + (f". Note: {doc['note']}" if doc.get("note") else ""),
        })
    return captures


def frames_from_series(series):
    """Resample {finger: [(t, x, y)]} onto a shared 8 ms grid plus each track's ends."""
    end = max(points[-1][0] for points in series.values())
    times = [k * GRID_MS for k in range(int(end // GRID_MS) + 1)]
    for points in series.values():
        times += [points[0][0], points[-1][0]]
    times.sort()
    unique = [times[0]]
    for t in times[1:]:
        if t - unique[-1] > 0.05:
            unique.append(t)
    frames = []
    for t in unique:
        touches = []
        for finger, points in series.items():
            if points[0][0] - 0.05 <= t <= points[-1][0] + 0.05:
                x, y = lerp_series(points, t)
                touches.append(touch(finger, t, x, y))
        if touches:
            frames.append({"tMs": t, "touches": touches})
    return frames


def take_capture(path):
    saved = json.loads(path.read_text())
    fits = saved["fits"]
    scale = saved["timing"].get("timeScale") or 1.0
    multi = fits.get("multi")
    if multi and multi.get("tracks"):
        series = {
            track["fingerId"]: [
                ((track["onsetMs"] + p["tMs"]) / scale, p["x"], p["y"]) for p in track["sampled"]
            ]
            for track in multi["tracks"]
        }
        reference = ("Input is a proxy rebuilt from the saved fitted tracks "
                     "(fits.multi.tracks[].sampled) at their saved onsets. These are analyzer "
                     "output, not raw touches")
    else:
        series = {1: [(p["tMs"] / scale, p["x"], p["y"]) for p in fits["path"]["rawPoints"]]}
        reference = ("Input is a proxy rebuilt from 64 saved raw points of the primary finger "
                     "(fits.path.rawPoints), resampled to 8 ms")
    return {
        "id": saved["id"],
        "group": "take",
        "title": saved["id"],
        "frames": frames_from_series(series),
        "reference": reference,
        "intent": f"Saved by the HUD at {saved['createdAt']}",
        "saved": saved,
    }


def cubic_bezier(x, x1, y1, x2, y2):
    """Independent evaluator for synthetic inputs and the rounded CSS export."""
    if x <= 0:
        return 0.0
    if x >= 1:
        return 1.0
    lo, hi = 0.0, 1.0
    for _ in range(40):
        u = (lo + hi) / 2
        if 3 * (1 - u) ** 2 * u * x1 + 3 * (1 - u) * u * u * x2 + u ** 3 < x:
            lo = u
        else:
            hi = u
    u = (lo + hi) / 2
    return 3 * (1 - u) ** 2 * u * y1 + 3 * (1 - u) * u * u * y2 + u ** 3


def spring_position(seconds, stiffness, damping):
    if seconds <= 0:
        return 0.0
    w0 = math.sqrt(stiffness)
    zeta = damping / (2 * w0)
    wd = w0 * math.sqrt(1 - zeta * zeta)
    decay = math.exp(-zeta * w0 * seconds)
    return 1 - decay * (math.cos(wd * seconds) + zeta * w0 / wd * math.sin(wd * seconds))


def tremor(t_ms, finger, moving):
    """Deterministic 6 to 9 Hz hand tremor. Smaller while the finger rests."""
    amplitude = 0.0025 if moving else 0.0003
    s = t_ms / 1000.0
    phase = finger * 1.3
    dx = math.sin(2 * math.pi * 8.3 * s + 0.7 + phase) + 0.5 * math.sin(2 * math.pi * 6.1 * s + 2.1)
    dy = math.sin(2 * math.pi * 7.4 * s + 1.9 + phase) + 0.5 * math.sin(2 * math.pi * 9.2 * s + 0.4)
    return amplitude * dx, amplitude * dy


def synthetic_capture(key, title, intent, total_ms, fingers, truth_extra, *, add_tremor=True):
    """fingers: {id: (position(t_ms) -> (x, y), motion_start_ms, motion_end_ms)}"""
    frames = []
    for k in range(int(total_ms // GRID_MS) + 1):
        t = k * GRID_MS
        touches = []
        for finger, (position, start, end) in fingers.items():
            x, y = position(t)
            dx, dy = tremor(t, finger, start <= t <= end) if add_tremor else (0, 0)
            touches.append(touch(finger, t, x + dx, y + dy))
        frames.append({"tMs": t, "touches": touches})
    truth = {
        "tracks": {
            finger: [(k * GRID_MS, *position(k * GRID_MS)) for k in range(int(total_ms // GRID_MS) + 1)]
            for finger, (position, _, _) in fingers.items()
        },
        "onsetMs": min(start for _, start, _ in fingers.values()),
        "endMs": max(end for _, _, end in fingers.values()),
        "motion": {finger: (start, end) for finger, (_, start, end) in fingers.items()},
        **truth_extra,
    }
    return {
        "id": key,
        "group": "synthetic",
        "title": title,
        "frames": frames,
        "reference": ("Input is authored with tremor added. Noise-free truth is also scored"
                      if add_tremor else "The authored input has no added noise"),
        "intent": intent,
        "truth": truth,
    }


def synthetic_captures():
    ease_io = (0.42, 0.0, 0.58, 1.0)
    ease_out = (0.22, 1.0, 0.36, 1.0)

    def ringing(t):
        return 0.24 + 0.40 * spring_position((t - 120) / 1000.0, 900.0, 7.0), 0.5

    def impact(t):
        if t <= 440:
            u = max(0.0, (t - 120) / 320.0)
            return 0.18 + 0.32 * u * u, 0.18 + 0.70 * u * u
        u = min(1.0, (t - 440) / 320.0)
        e = 1 - (1 - u) ** 2
        return 0.50 + 0.32 * e, 0.88 - 0.43 * e

    def pause(t):
        first = cubic_bezier((t - 120) / 260.0, *ease_io)
        second = cubic_bezier((t - 800) / 260.0, *ease_io)
        return 0.15 + 0.35 * first + 0.35 * second, 0.5

    def diagonal(t):
        e = cubic_bezier((t - 120) / 520.0, *ease_io)
        return 0.15 + 0.70 * e, 0.82 - 0.64 * e

    def short_pause(t):
        progress = 0.5 * min(1, t / 152) + 0.5 * max(0, (t - 248) / 152)
        return 0.1 + 0.65 * progress, 0.5

    def rounded(t):
        u = t / 400
        progress = u * u * (3 - 2 * u) if u <= 1 else 1 - 0.4 * math.sin(math.pi * (u - 1)) ** 2
        return 0.1 + 0.65 * progress, 0.5

    def returning(y):
        return lambda t: (0.2 + 0.48 * math.sin(math.pi * t / 800), y + 0.003 * t / 800)

    def staggered(onset, y):
        return lambda t: (0.18 + 0.60 * cubic_bezier((t - onset) / 320.0, *ease_out), y)

    return [
        synthetic_capture(
            "syn_ringing", "High Ringing",
            "Underdamped spring (stiffness 900, damping 7) with about six visible swings. Intent: spring",
            1544, {1: (ringing, 120, 1424)}, {"durationMs": None},
        ),
        synthetic_capture(
            "syn_impact", "Hard Impact",
            "Accelerate into a floor at 440 ms, then rebound at a new angle. Intent: keep the sharp corner",
            880, {1: (impact, 120, 760)}, {"durationMs": 640, "impactMs": 440},
        ),
        synthetic_capture(
            "syn_pause", "Pause Between Moves",
            "Two ease-in-out moves with a 420 ms hold between them. Intent: keep the hold",
            1184, {1: (pause, 120, 1060)}, {"durationMs": 940, "holdMs": [380, 800]},
        ),
        synthetic_capture(
            "syn_diagonal", "Straight Diagonal",
            "One ease-in-out stroke from bottom left to top right. Intent: easing",
            760, {1: (diagonal, 120, 640)}, {"durationMs": 520},
        ),
        synthetic_capture(
            "syn_stagger", "Three-Finger Stagger",
            "Three fingers rest, then start 90 ms apart and each move for 320 ms. Intent: multi",
            760,
            {
                31: (staggered(120, 0.25), 120, 440),
                32: (staggered(210, 0.50), 210, 530),
                33: (staggered(300, 0.75), 300, 620),
            },
            {"durationMs": 500, "trackDurationMs": 320, "staggerMs": [0, 90, 180]},
        ),
        synthetic_capture(
            "syn_short_pause", "Short Hold",
            "Two linear moves stop at the midpoint for 96 ms. The card should stay still during the hold.",
            400, {1: (short_pause, 0, 400)}, {"durationMs": 400, "holdMs": [152, 248]}, add_tremor=False,
        ),
        synthetic_capture(
            "syn_rounded", "Soft Reversal",
            "The finger slows to a stop before each turn. A hard impact would change the motion.",
            800, {1: (rounded, 0, 800)}, {"durationMs": 800}, add_tremor=False,
        ),
        synthetic_capture(
            "syn_glide", "Long Ease Out",
            "The finger keeps moving through the final fraction of the stroke.",
            504, {1: (lambda t: (0.1 + 0.65 * cubic_bezier(t / 504, *ease_out), 0.5), 0, 504)},
            {"durationMs": 504}, add_tremor=False,
        ),
        synthetic_capture(
            "syn_return", "Returning Fingers",
            "Both cards should travel their full width and come back despite a slight vertical drift.",
            800, {1: (returning(0.3), 0, 800), 2: (returning(0.6), 0, 800)},
            {"durationMs": 800, "trackDurationMs": 800, "staggerMs": [0, 0]}, add_tremor=False,
        ),
    ]


# ---------------------------------------------------------------------------
# Analysis
# ---------------------------------------------------------------------------

def scrub_non_finite(value, found):
    if isinstance(value, dict):
        return {k: scrub_non_finite(v, found) for k, v in value.items()}
    if isinstance(value, list):
        return [scrub_non_finite(v, found) for v in value]
    if value in ("NaN", "Infinity", "-Infinity"):
        found.append(value)
        return None
    return value


def analyze(binary, capture):
    payload = json.dumps({"id": capture["id"], "frames": capture["frames"]}).encode()
    try:
        result = run([str(binary)], data=payload, timeout=120)
    except subprocess.TimeoutExpired:
        return None, "Analyzer did not finish within 120 s"
    if result.returncode != 0:
        message = result.stderr.decode(errors="replace").strip().splitlines()
        return None, f"Analyzer exited {result.returncode}: {message[-1] if message else 'no output'}"
    non_finite = []
    output = scrub_non_finite(json.loads(result.stdout), non_finite)
    if output.get("analysis") is None:
        return None, "Analyzer returned no result"
    for key in ("path", "transform", "gestureStartMs", "settle"):  # Swift omits nil optionals
        output["playback"].setdefault(key, None)
    output["nonFinite"] = len(non_finite)
    return output, None


def comparable(output):
    if output is None:
        return None
    analysis = dict(output["analysis"])
    analysis.pop("createdAt", None)
    return json.dumps([analysis, output["playback"]], sort_keys=True)


# ---------------------------------------------------------------------------
# Alignment and metrics
# ---------------------------------------------------------------------------

def time_scale(analysis):
    return analysis["timing"].get("timeScale") or 1.0


def replay_input_ms(analysis):
    """Input time covered by one HUD replay of a fit."""
    return analysis["timing"]["scaledDurationMs"] / time_scale(analysis)


def hud_card_ms(analysis, playback):
    """Input time over which the cards run from start to finish."""
    return playback["cardMs"] / time_scale(analysis)


def path_series(analysis, field):
    scale = time_scale(analysis)
    return [(p["tMs"] / scale, p["x"], p["y"]) for p in analysis["fits"]["path"][field]]


def rms_between(reference, start, points):
    total = 0.0
    for t, x, y in points:
        rx, ry = lerp_series(reference, start + t)
        total += (rx - x) ** 2 + (ry - y) ** 2
    return math.sqrt(total / len(points))


def align_primary(tracks, max_fingers, analysis):
    """Find which finger, and which start time, the build's primary path came from."""
    candidates = dict(tracks)
    if max_fingers == 1 and len(tracks) > 1:
        candidates["merged"] = sorted(s for samples in tracks.values() for s in samples)
    raw = path_series(analysis, "rawPoints")
    lead = analysis["timing"]["trimmedLeadMs"]
    best = min(
        ((rms_between(samples, samples[0][0] + lead, raw), key, samples[0][0] + lead)
         for key, samples in candidates.items()),
        key=lambda item: item[0],
    )
    if best[0] > 0.002:
        searched = min(
            ((rms_between(samples, s[0], raw), key, s[0])
             for key, samples in candidates.items() for s in samples),
            key=lambda item: item[0],
        )
        if searched[0] < best[0]:
            best = searched
    residual, key, start = best
    return {"finger": key, "reference": candidates[key], "start": start, "residual": residual}


def align_saved(saved, tracks):
    """Place the saved primary path on the reconstruction's clock."""
    multi = saved["fits"].get("multi")
    raw = path_series(saved, "rawPoints")
    scale = time_scale(saved)
    if not (multi and multi.get("tracks")):
        return {"finger": 1, "reference": tracks[1], "start": 0.0, "residual": 0.0}
    scored = []
    for track in multi["tracks"]:
        sampled = [(p["tMs"] / scale, p["x"], p["y"]) for p in track["sampled"]]
        scored.append((rms_between(sampled, 0.0, raw), track["fingerId"], track["onsetMs"] / scale))
    residual, finger, start = min(scored)
    return {"finger": finger, "reference": tracks[finger], "start": start, "residual": residual}


def time_grid(start, end):
    count = int((end - start) // GRID_MS)
    grid = [start + k * GRID_MS for k in range(count + 1)]
    if end - grid[-1] > 0.05:
        grid.append(end)
    return grid


def velocities(times, points):
    """Central difference over about +/- 16 ms, or one sample on coarser grids."""
    out = []
    last = len(times) - 1
    spacing = sorted(b - a for a, b in zip(times, times[1:]))
    step = max(1, round(VELOCITY_HALF_WINDOW_MS / spacing[len(spacing) // 2])) if spacing else 1
    for i in range(len(times)):
        a = max(0, i - step)
        b = min(last, i + step)
        dt = max(1e-6, (times[b] - times[a]) / 1000.0)
        out.append(((points[b][0] - points[a][0]) / dt, (points[b][1] - points[a][1]) / dt))
    return out


def speeds(times, points):
    return [math.hypot(*v) for v in velocities(times, points)]


def percentile(values, q):
    ordered = sorted(values)
    position = (len(ordered) - 1) * q
    lo = int(math.floor(position))
    hi = min(lo + 1, len(ordered) - 1)
    return ordered[lo] + (ordered[hi] - ordered[lo]) * (position - lo)


def position_metrics(times, reference, playback):
    """Time-aligned 2D error. Distances are percent of the normalized pad axes."""
    errors = [math.dist(a, b) for a, b in zip(reference, playback)]
    n = len(errors)
    mean_x = sum(p[0] for p in reference) / n
    mean_y = sum(p[1] for p in reference) / n
    total = sum((p[0] - mean_x) ** 2 + (p[1] - mean_y) ** 2 for p in reference)
    residual = sum(e * e for e in errors)
    ref_v = velocities(times, reference)
    play_v = velocities(times, playback)
    ref_speed = [math.hypot(*v) for v in ref_v]
    play_speed = [math.hypot(*v) for v in play_v]
    peak = max(ref_speed)
    return {
        "rmse": math.sqrt(residual / n) * 100,
        "p95": percentile(errors, 0.95) * 100,
        "max": max(errors) * 100,
        "r2": 1 - residual / total if total / n > 1e-6 else None,
        "velocityRmse": math.sqrt(sum(math.dist(a, b) ** 2 for a, b in zip(ref_v, play_v)) / n),
        "peakSpeedRatio": max(play_speed) / peak if peak > 1e-6 else None,
    }


def segments_cross(a, b, c, d):
    def side(p, q, r):
        return (q[0] - p[0]) * (r[1] - p[1]) - (q[1] - p[1]) * (r[0] - p[0])

    eps = 1e-12
    d1, d2, d3, d4 = side(c, d, a), side(c, d, b), side(a, b, c), side(a, b, d)
    return d1 * d2 < -eps and d3 * d4 < -eps


def crossed_path_handles(segments):
    crossed = sum(
        1 for s in segments
        if segments_cross((s["p0x"], s["p0y"]), (s["c1x"], s["c1y"]),
                          (s["p3x"], s["p3y"]), (s["c2x"], s["c2y"]))
    )
    return [crossed, len(segments)]


def crossed_easing_handles(fits):
    curves = [fits["bezier"]]
    curves += [t["bezier"] for t in (fits.get("multi") or {}).get("tracks", [])]
    transform = fits.get("transform") or {}
    curves += [c for c in (transform.get("scaleCurve"), transform.get("rotationCurve")) if c]
    # Descriptive only. A strong ease-in-out can have overlapping time
    # controls while its time coordinate remains strictly increasing.
    crossed = sum(c["x1"] > c["x2"] for c in curves)
    return [crossed, len(curves)]


def easing_metrics(analysis, primary, aspect):
    """Compare the exported CSS curve with the unfiltered active contact."""
    if analysis["selectedModel"] != "bezier" or not primary:
        return {}
    duration = replay_input_ms(analysis)
    origin = primary["start"]
    times = time_grid(0, duration)
    samples = [lerp_series(primary["reference"], origin + t) for t in times]
    # Project both exports onto the same physical stroke direction.
    samples = [(x * aspect, y) for x, y in samples]
    x, y = samples[0]
    dx, dy = samples[-1][0] - x, samples[-1][1] - y
    length_sq = dx * dx + dy * dy
    if length_sq < 1e-6 or duration <= 0:
        return {}
    measured = [((px - x) * dx + (py - y) * dy) / length_sq for px, py in samples]
    css = analysis["fits"]["bezier"]["css"]
    controls = [float(v) for v in css.split("(")[1].rstrip(")").split(",")]
    fitted = [cubic_bezier(t / duration, *controls) for t in times]
    error = math.sqrt(sum((a - b) ** 2 for a, b in zip(fitted, measured)) / len(times))
    span = min(32, duration)
    windows = [t for t in times if t + span < duration] + [duration - span]

    def peak(values):
        series = list(zip(times, values))
        return max(abs(lerp_series(series, t + span)[0] - lerp_series(series, t)[0]) for t in windows)

    observed = peak(measured)
    return {"easingRmse": error * 100, "easingPeakRatio": peak(fitted) / observed if observed > 1e-9 else None}


def played_1d_r2(analysis, specimen):
    """R² of the values the HUD plays against that build's own 1D projection. Unclamped."""
    curve = [(p["t"], p["value"]) for p in analysis["rawCurve"]]
    actual = [p[1] for p in curve]
    series = [(i / (len(specimen) - 1), v) for i, v in enumerate(specimen) if v is not None]
    predicted = [lerp_series(series, t)[0] for t, _ in curve]
    mean = sum(actual) / len(actual)
    total = sum((v - mean) ** 2 for v in actual)
    if total < 1e-9:
        return None
    return 1 - sum((a - p) ** 2 for a, p in zip(actual, predicted)) / total


def place(analysis, playback, tracks, max_fingers, t0):
    """Input time at which the build's replay starts, and the finger its path follows."""
    if analysis["fits"].get("path") and playback["path"]:
        return align_primary(tracks, max_fingers, analysis)
    # Multi-finger fits have no path. The analyzer states their start as trimmedLeadMs.
    lead = playback["gestureStartMs"]
    if lead is None:
        lead = analysis["timing"]["trimmedLeadMs"]
    return {"finger": None, "reference": None, "start": t0 + lead, "residual": 0.0}


def search_base(tracks, fitted, scale, hint):
    """Zero of the finger tracks' onsets when the build does not state it.

    For pinch and rotation, v2 and v3 count onsets from the first movement, while
    trimmedLeadMs marks where both fingers are down. Adding both would count the gap twice,
    so this finds the one shift that puts every track back on its own raw samples.
    """
    series = [(t["fingerId"], t["onsetMs"] / scale,
               [(p["tMs"] / scale, p["x"], p["y"]) for p in t["sampled"]])
              for t in fitted if t["fingerId"] in tracks]
    if not series:
        return hint
    candidates = {hint} | {sample[0] - onset for finger, onset, _ in series
                           for sample in tracks[finger] if sample[0] - onset <= hint + 1}
    scored = [(sum(rms_between(tracks[finger], base + onset, points) for finger, onset, points in series), base)
              for base in candidates]
    best = min(cost for cost, _ in scored)
    return min((abs(base - hint), base) for cost, base in scored if cost <= best + 5e-5)[1]


def track_entries(analysis, contract, tracks, max_fingers, t0):
    """Each finger's fitted tracks on the input clock, keyed by finger id."""
    scale = time_scale(analysis)
    fitted = (analysis["fits"].get("multi") or {}).get("tracks", [])
    base = t0  # c15ac24 counts onsets from the first touch, without trimmedLeadMs.
    if contract != "v1" and fitted:
        base = t0 + analysis["timing"]["trimmedLeadMs"]
        if contract in ("v2", "v3") and analysis["detectedKind"] != "multi":
            base = search_base(tracks, fitted, scale, base)
    contacts = {}
    for index, track in enumerate(fitted):
        finger = track["fingerId"]
        if finger in tracks:
            contacts.setdefault(finger, []).append({
                "index": index,
                "start": base + track["onsetMs"] / scale,
                "points": [(p["tMs"] / scale, p["x"], p["y"]) for p in track["sampled"]],
            })
    entries = {}
    for finger, parts in contacts.items():
        parts.sort(key=lambda part: part["start"])
        start = parts[0]["start"]
        points = []
        for part in parts:
            offset = part["start"] - start
            if points:  # the finger is up between contacts, so hold the last position
                points.append((max(points[-1][0], offset - 0.01), points[-1][1], points[-1][2]))
            points += [(offset + t, x, y) for t, x, y in part["points"]]
        reference = tracks[finger]
        if max_fingers == 1 and start + points[-1][0] > reference[-1][0] + 1:
            reference = sorted(s for samples in tracks.values() for s in samples)
        entries[finger] = {
            "start": start, "points": points, "reference": reference, "segments": parts,
            "residual": max(rms_between(reference, p["start"], p["points"]) for p in parts),
        }
    return base, entries


def unit_sample(values, u):
    x = min(1.0, max(0.0, u)) * (len(values) - 1)
    i = int(x)
    j = min(len(values) - 1, i + 1)
    return values[i] + (values[j] - values[i]) * (x - i)


def progress_along(reference, times, aspect):
    """A finger's travel along its own net direction, scaled by its farthest reach, as the cards do."""
    points = [(x * aspect, y) for x, y in (lerp_series(reference, t) for t in times)]
    first = points[0]
    farthest = max(points, key=lambda p: math.dist(p, first))
    extent = math.dist(farthest, first)
    if extent < 0.01:
        return None  # a resting finger has no progress to compare
    net = (points[-1][0] - first[0], points[-1][1] - first[1])
    if math.hypot(*net) < 0.5 * extent:
        net = (farthest[0] - first[0], farthest[1] - first[1])
    length = math.hypot(*net)
    return [((p[0] - first[0]) * net[0] + (p[1] - first[1]) * net[1]) / length / extent for p in points]


def card_progress(present, analyses, playbacks, bases):
    """What the stacked cards show for one finger against that finger's progress, on one clock."""
    builds = [b for b in present if analyses[b]["detectedKind"] == "multi"]
    if not builds:
        return None
    reference = next(iter(present.values()))["reference"]
    lo = max(reference[0][0], min(e["start"] for e in present.values()))
    hi = min(reference[-1][0], max(e["start"] + e["points"][-1][0] for e in present.values()))
    times = time_grid(lo, max(hi, lo + GRID_MS))
    aspect = next((a["timing"]["padAspectRatio"] for a in analyses.values() if a["timing"].get("padAspectRatio")), 1)
    ref = progress_along(reference, times, aspect)
    if ref is None:
        return None
    card = {"times": times, "ref": ref, "play": {}, "metrics": {}}
    for build in builds:
        fitted = analyses[build]["fits"]["multi"]["tracks"]
        replay = hud_card_ms(analyses[build], playbacks[build])
        played = []
        for t in times:
            now = min(1.0, max(0.0, (t - bases[build]) / replay)) * playbacks[build]["stackMs"]
            index = present[build]["segments"][0]["index"]
            for part in present[build]["segments"]:
                if fitted[part["index"]]["onsetMs"] <= now:
                    index = part["index"]
            local = (now - fitted[index]["onsetMs"]) / max(1.0, fitted[index]["durationMs"])
            played.append(unit_sample(playbacks[build]["tracks"][index], local))
        card["play"][build] = played
        card["metrics"][build] = math.sqrt(sum((a - b) ** 2 for a, b in zip(ref, played)) / len(ref)) * 100
    return card


def playback_at(entry, t):
    return lerp_series(entry["points"], t - entry["start"])


def build_channel(key, label, note, reference, entries, truth, times=None):
    """entries: {build: {"start", "points"}} sharing one reference finger.

    The window is the union of every build's active window (and the authored motion for
    synthetic input), so all builds are scored over the same span. A playback holds its
    first or last position outside its own window. `times` overrides the grid.
    """
    if times is None:
        starts = [e["start"] for e in entries.values()]
        ends = [e["start"] + e["points"][-1][0] for e in entries.values()]
        if truth:
            starts.append(truth["window"][0])
            ends.append(truth["window"][1])
        lo = max(reference[0][0], min(starts))
        hi = min(reference[-1][0], max(ends))
        times = time_grid(lo, max(hi, lo + GRID_MS))
    ref = [lerp_series(reference, t) for t in times]
    channel = {"key": key, "label": label, "note": note, "times": times, "ref": ref,
               "play": {}, "metrics": {}, "speed": {"ref": speeds(times, ref)}}
    if truth:
        channel["truth"] = [lerp_series(truth["points"], t) for t in times]
        channel["noiseRmse"] = position_metrics(times, channel["truth"], ref)["rmse"]
        channel["speed"]["truth"] = speeds(times, channel["truth"])
    for build, entry in entries.items():
        play = [playback_at(entry, t) for t in times]
        channel["play"][build] = play
        channel["speed"][build] = speeds(times, play)
        if build == "saved" and key.startswith("f"):
            continue  # the reference is the saved track itself
        metrics = position_metrics(times, ref, play)
        if truth:
            against = position_metrics(times, channel["truth"], play)
            metrics.update({f"truth_{k}": against[k] for k in ("rmse", "r2", "velocityRmse", "peakSpeedRatio")})
        channel["metrics"][build] = metrics
    return channel


def transform_pair(tracks):
    ordered = sorted(tracks.values(), key=lambda s: s[0][0])
    best, best_overlap = None, 25.0
    for i, a in enumerate(ordered):
        for b in ordered[i + 1:]:
            overlap = min(a[-1][0], b[-1][0]) - max(a[0][0], b[0][0])
            if overlap > best_overlap:
                best, best_overlap = (a, b), overlap
    return best


def transform_channel(tracks, analyses, playbacks, starts, aspect):
    """Score what each pinch or rotation card plays, on the HUD's clock."""
    builds = [b for b in analyses
              if analyses[b]["detectedKind"] in KINDS_TRANSFORM and playbacks[b]["transform"]]
    if not builds:
        return None
    pair = None
    for build in reversed(builds):
        fingers = {t["fingerId"] for t in (analyses[build]["fits"].get("multi") or {}).get("tracks", [])}
        if len(fingers) == 2 and fingers <= tracks.keys():
            pair = sorted((tracks[f] for f in fingers), key=lambda s: s[0][0])
            break
    pair = pair or transform_pair(tracks)
    if not pair:
        return None
    a, b = pair
    overlap = (max(a[0][0], b[0][0]), min(a[-1][0], b[-1][0]))
    lo = max(overlap[0], min(starts[x] for x in builds))
    hi = min(overlap[1], max(starts[x] + hud_card_ms(analyses[x], playbacks[x]) for x in builds))
    times = time_grid(lo, max(hi, lo + GRID_MS))
    separation, angles, middles = [], [], []
    for t in times:
        ax, ay = lerp_series(a, t)
        bx, by = lerp_series(b, t)
        separation.append(math.hypot((bx - ax) * aspect, by - ay))
        angle = math.atan2(by - ay, (bx - ax) * aspect)
        if angles:
            angle += 2 * math.pi * round((angles[-1] - angle) / (2 * math.pi))
        angles.append(angle)
        middles.append(((ax + bx) / 2, (ay + by) / 2))

    def progress(values):
        change = values[-1] - values[0]
        return [(v - values[0]) / change for v in values] if abs(change) >= 0.05 else None

    def rms(x, y):
        return math.sqrt(sum((i - j) ** 2 for i, j in zip(x, y)) / len(x))

    reference = {
        "rotation": [math.degrees(v - angles[0]) for v in angles],
        # Momo's own separation to screen scale mapping, the same in both builds.
        "scale": [max(0.35, 1 + 0.95 * math.log((v + 0.10) / (separation[0] + 0.10))) for v in separation],
        "shift": [math.dist(m, middles[0]) * 100 for m in middles],
    }
    reference["progress"] = progress(reference["scale"])
    out = {"times": times, "ref": reference, "play": {}, "metrics": {}}
    for build in builds:
        duration = hud_card_ms(analyses[build], playbacks[build])
        series = [(u * duration, r, s, x, y) for u, r, s, x, y in playbacks[build]["transform"]["frames"]]
        played = [lerp_series(series, t - starts[build]) for t in times]
        play = {
            "rotation": [p[0] for p in played],
            "scale": [p[1] for p in played],
            "shift": [math.hypot(p[2], p[3]) * 100 for p in played],
        }
        play["progress"] = progress(play["scale"])
        out["play"][build] = play
        out["metrics"][build] = {
            "rotationRmse": rms(reference["rotation"], play["rotation"]),
            "scaleRmse": rms(reference["scale"], play["scale"]),
            "progressRmse": rms(reference["progress"], play["progress"]) * 100
            if reference["progress"] and play["progress"] else None,
            "translationRmse": math.sqrt(sum(
                math.dist((p[2], p[3]), (m[0] - middles[0][0], m[1] - middles[0][1])) ** 2
                for p, m in zip(played, middles)) / len(times)) * 100,
            "endRotation": series[-1][1],
            "endScale": series[-1][2],
        }
    out["endRotation"] = reference["rotation"][-1]
    out["endScale"] = reference["scale"][-1]
    out["endShift"] = reference["shift"][-1]
    return out


# ---------------------------------------------------------------------------
# Per-capture assembly
# ---------------------------------------------------------------------------

def build_summary(analysis, playback, start_rel):
    fits = analysis["fits"]
    path = fits.get("path") or {}
    multi = fits.get("multi")
    kind = analysis["detectedKind"]
    model = analysis["selectedModel"]
    fit_key = {"bezier": "bezier", "spring": "spring", "bounce": "bounce", "keyframes": "bounce"}.get(model)
    scale = time_scale(analysis)
    summary = {
        "kind": kind,
        "model": model,
        "onsetMs": start_rel,
        "leadMs": analysis["timing"]["trimmedLeadMs"],
        "durationMs": analysis["timing"]["scaledDurationMs"],
        "cubics": len(path.get("cubicSegments", [])),
        "keyframes": len(path.get("keyframes", [])),
        "crossedPath": crossed_path_handles(path.get("cubicSegments", [])),
        "crossedEasing": crossed_easing_handles(fits),
        "impactsMs": [start_rel + t / scale for t in path.get("impactTimesMs", [])]
        if start_rel is not None else [],
        "staggerMs": multi["staggerDelaysMs"] if multi else None,
        "trackCount": len(multi["tracks"]) if multi else 1,
        "curve": fits["bezier"]["css"],
        "reportedR2": fits[fit_key]["rSquared"] if fit_key and kind in KINDS_1D else None,
        "playedR2": played_1d_r2(analysis, playback["values"])
        if playback and kind in KINDS_1D else None,
        "summary": analysis["metrics"]["summary"],
    }
    return summary


def motion_end(series):
    """First time from which a track stays within 0.5% of pad of where it ends up."""
    end = series[-1][1:]
    for t, x, y in reversed(series):
        if math.dist((x, y), end) >= 0.005:
            return t
    return series[0][0]


def score_against_truth(truth, t0, channel, build, analysis, summary, values, entries):
    """Checks that only authored input can answer."""
    onset = truth["onsetMs"] - t0
    row = {"onsetError": summary["onsetMs"] - onset,
           "authoredMotionMs": truth["endMs"] - truth["onsetMs"]}
    if truth.get("durationMs"):
        row["durationError"] = summary["durationMs"] - truth["durationMs"]
    play = channel["play"].get(build, []) if channel else []
    if truth.get("impactMs"):
        nearest = min(summary["impactsMs"], key=lambda v: abs(v - truth["impactMs"]), default=None)
        row["impactDetected"] = nearest is not None
        row["impactError"] = None if nearest is None else nearest - truth["impactMs"]
        corner = lerp_series(truth["tracks"][1], truth["impactMs"])
        row["cornerMiss"] = min(math.dist(p, corner) for p in play) * 100 if play else None
    if truth.get("holdMs"):
        lo, hi = truth["holdMs"]
        held = [p for t, p in zip(channel["times"], play) if lo + 16 <= t <= hi - 16] if channel else []
        if held:
            spot = lerp_series(truth["tracks"][1], (lo + hi) / 2)
            row["holdDrift"] = max(math.dist(p, spot) for p in held) * 100
        if summary["kind"] in KINDS_1D:  # other kinds do not play the scalar curve
            series = [(i / (len(values) - 1), v) for i, v in enumerate(values) if v is not None]
            start = t0 + summary["onsetMs"]
            during = [
                lerp_series(series, (t - start) / summary["durationMs"])[0]
                for t in time_grid(lo + 16, hi - 16)
            ]
            row["specimenHoldTravel"] = (max(during) - min(during)) * 100
    if truth.get("staggerMs"):
        multi = analysis["fits"].get("multi")
        for key in ("staggerError", "trackOnsetError", "motionEndError", "trackDurationError"):
            row[key] = None
        if multi and len(multi["tracks"]) == len(truth["staggerMs"]) and len(entries) == len(truth["motion"]):
            delays = multi["staggerDelaysMs"]
            measured = [v - delays[0] for v in delays]
            row["staggerError"] = max(abs(a - b) for a, b in zip(measured, truth["staggerMs"]))
            row["trackOnsetError"] = max(
                (entries[f]["start"] - start for f, (start, _) in truth["motion"].items()), key=abs)
            row["motionEndError"] = max(
                (motion_end([(entries[f]["start"] + t, x, y) for t, x, y in entries[f]["points"]])
                 - motion_end(truth["tracks"][f]) for f in truth["motion"]), key=abs)
            row["trackDurationError"] = max(
                (track["durationMs"] - truth["trackDurationMs"] for track in multi["tracks"]), key=abs)
    return row


def evaluate(capture, outputs, errors, contracts):
    frames = capture["frames"]
    tracks = extract_tracks(frames)
    max_fingers = max(len(f["touches"]) for f in frames)
    t0 = min(f["tMs"] for f in frames)
    truth = capture.get("truth")
    saved = capture.get("saved")

    analyses = {b: outputs[b]["analysis"] for b in BUILDS if outputs[b]}
    playbacks = {b: outputs[b]["playback"] for b in analyses}
    kinds = {b: a["detectedKind"] for b, a in analyses.items()}
    flags = [f"{b.title()} build failed. {errors[b]}" for b in BUILDS if errors[b]]
    for build in BUILDS:
        if outputs[build] and outputs[build]["nonFinite"]:
            flags.append(f"{build.title()} output holds {outputs[build]['nonFinite']} non-finite numbers.")

    placed = {b: place(a, playbacks[b], tracks, max_fingers, t0) for b, a in analyses.items()}
    starts = {b: p["start"] for b, p in placed.items()}
    primary = {}
    for build, p in placed.items():
        if p["residual"] > 0.005:
            flags.append(f"{build.title()} primary path could not be placed on the input clock "
                         f"exactly (residual {p['residual'] * 100:.2f}% of pad).")
        if p["finger"] is None:
            flags.append(f"{build.title()} has no path fit for this {kinds[build]} capture, so it has no "
                         "primary path number. Compare the finger tracks.")
            continue
        duration = replay_input_ms(analyses[build])
        primary[build] = {"start": p["start"], "finger": p["finger"], "reference": p["reference"],
                          "points": [(u * duration, x, y) for u, x, y, _ in playbacks[build]["path"]]}
    if saved:
        p = align_saved(saved, tracks)
        primary["saved"] = {"start": p["start"], "finger": p["finger"], "reference": p["reference"],
                            "points": path_series(saved, "sampledPoints")}

    def truth_for(finger):
        if not truth:
            return None
        key = finger if finger in truth["tracks"] else next(iter(truth["tracks"]))
        return {"points": truth["tracks"][key], "window": (truth["onsetMs"], truth["endMs"])}

    channels = []
    if primary:
        anchor = "saved" if saved else "before" if "before" in primary else next(iter(primary))
        same = {b: e for b, e in primary.items() if e["finger"] == primary[anchor]["finger"]}
        moved = [b for b in primary if b not in same]
        for build in moved:
            flags.append(f"{build.title()} fitted a different primary finger than {anchor.title()}. "
                         "It has its own path entry and no side-by-side path number.")
        reference, times = primary[anchor]["reference"], None
        if saved:
            # Every take keeps the primary finger's raw samples, so score against those,
            # even when the input to the rebuild was a reconstruction.
            shift = primary["saved"]["start"]
            reference = [(shift + t, x, y) for t, x, y in path_series(saved, "rawPoints")]
            times = [r[0] for r in reference]
            note = "the primary finger's 64 saved raw points (fits.path.rawPoints)"
        elif truth:
            note = "the authored input"
        else:
            note = "the raw touches of the primary finger"
        channels.append(build_channel("primary", "Primary Finger Path", note, reference, same,
                                      truth_for(primary[anchor]["finger"]), times))
        for build in moved:
            channels.append(build_channel(
                f"primary-{build}", f"{build.title()} Primary Finger Path",
                "the finger that this build chose as primary", primary[build]["reference"],
                {build: primary[build]}, truth_for(primary[build]["finger"])))

    bases, entries = {}, {}
    for build, analysis in analyses.items():
        bases[build], entries[build] = track_entries(analysis, contracts[build], tracks, max_fingers, t0)
    fingers = sorted(set().union(*[set(e) for e in entries.values()]) if entries else set(),
                     key=lambda f: tracks[f][0][0])
    tracked = [b for b in analyses if entries[b]]
    if len(fingers) > 1 or len(primary) - bool(saved) < len(analyses):
        for build in analyses:
            if not entries[build]:
                flags.append(f"{build.title()} fits no finger tracks for this capture.")
        for number, finger in enumerate(fingers, 1):
            present = {b: e[finger] for b, e in entries.items() if finger in e}
            reference = next(iter(present.values()))["reference"]
            if saved:
                note = ("the saved fitted track, which is not raw, so these numbers are distance "
                        "from the saved result rather than error")
            elif truth:
                note = "the authored input"
            else:
                note = "the raw touches"
            channel = build_channel(f"f{finger}", f"Finger {number} Track", note, reference, present,
                                    truth_for(finger) if truth and finger in truth["tracks"] else None)
            channel["finger"] = finger
            channel["card"] = card_progress(present, analyses, playbacks, bases)
            channels.append(channel)
            for build in tracked:
                if finger not in entries[build]:
                    flags.append(f"{build.title()} has no track for finger {number}.")
                    continue
                if len(entries[build][finger]["segments"]) > 1:
                    flags.append(f"{build.title()} splits finger {number} into "
                                 f"{len(entries[build][finger]['segments'])} contacts.")
                if contracts[build] != "v1" and entries[build][finger]["residual"] > 0.01:
                    flags.append(f"{build.title()} finger {number} track sits "
                                 f"{entries[build][finger]['residual'] * 100:.2f}% of pad from its raw touches. "
                                 "Check its clock before reading its error.")

    pooled = {}
    track_channels = [c for c in channels if c["key"].startswith("f")
                      and all(b in c["metrics"] for b in tracked)]
    for build in tracked:
        if not track_channels:
            continue
        count = sum(len(c["times"]) for c in track_channels)

        def mean_square(key):
            return math.sqrt(sum(c["metrics"][build][key] ** 2 * len(c["times"]) for c in track_channels) / count)

        cards = [c["card"] for c in track_channels if c["card"] and build in c["card"]["metrics"]]
        pooled[build] = {
            "rmse": mean_square("rmse"),
            "max": max(c["metrics"][build]["max"] for c in track_channels),
            "velocityRmse": mean_square("velocityRmse"),
            "cardRmse": math.sqrt(sum(c["metrics"][build] ** 2 * len(c["times"]) for c in cards)
                                  / sum(len(c["times"]) for c in cards)) if cards else None,
        }

    aspect = next((f["padAspectRatio"] for f in frames if f.get("padAspectRatio")), None)
    transform = transform_channel(tracks, analyses, playbacks, starts, aspect or 1)

    builds = {}
    for build, analysis in analyses.items():
        builds[build] = build_summary(analysis, playbacks[build], starts[build] - t0)
        builds[build].update(easing_metrics(analysis, primary.get(build), aspect or 1))
        multi = analysis["fits"].get("multi")
        if analysis["detectedKind"] == "multi" and multi:
            scaled = analysis["timing"]["scaledDurationMs"]
            loop = playbacks[build]["stackMs"]
            last = max(t["onsetMs"] + t["durationMs"] for t in multi["tracks"])
            if last > loop + 16:
                builds[build]["stackCutoff"] = {"loopMs": loop, "lastMs": last}
                flags.append(f"{build.title()} HUD stack loops over {loop:.0f} ms but its last "
                             f"track ends at {last:.0f} ms, so the specimen cuts it off.")
            elif last > scaled + 16:
                flags.append(f"{build.title()} HUD stack fits {last:.0f} ms of tracks into {scaled:.0f} ms, "
                             "so its cards move faster than the input.")
            if len(multi["tracks"]) > 4:
                flags.append(f"{build.title()} HUD stack shows 4 of {len(multi['tracks'])} tracks.")

    if saved:
        builds["saved"] = build_summary(saved, None, None)
        if "before" in analyses and saved["detectedKind"] != kinds["before"]:
            flags.append(f"Reconstruction changes the result. The HUD saved {saved['detectedKind']} "
                         f"and the same baseline code reads the proxy input as {kinds['before']}.")

    synthetic = {}
    if truth:
        for build, analysis in analyses.items():
            channel = next((c for c in channels if c["key"] in ("primary", f"primary-{build}")
                            and build in c["play"]), None)
            synthetic[build] = score_against_truth(truth, t0, channel, build, analysis, builds[build],
                                                   playbacks[build]["values"], entries[build])

    identical = comparable(outputs["before"]) == comparable(outputs["after"]) \
        if outputs["before"] and outputs["after"] else False

    return {
        "id": capture["id"],
        "group": capture["group"],
        "padAspectRatio": aspect,
        "title": capture["title"],
        "reference": capture["reference"],
        "intent": capture["intent"],
        "flags": flags,
        "identical": identical,
        "t0": t0,
        "channels": channels,
        "pooled": pooled,
        "transform": transform,
        "builds": builds,
        "synthetic": synthetic,
        "analyses": analyses,
        "playbacks": playbacks,
        "bases": bases,
        "tracks": tracks,
    }


def round_all(value, digits=5):
    if isinstance(value, float):
        return round(value, digits) if math.isfinite(value) else None
    if isinstance(value, dict):
        return {k: round_all(v, digits) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [round_all(v, digits) for v in value]
    return value


def thin(rows, count=181):
    """Fewer rows for the page. Scores use the full series."""
    if len(rows) <= count:
        return rows
    return [rows[round(i * (len(rows) - 1) / (count - 1))] for i in range(count)]


def page_record(result):
    """Trim one evaluated capture to what the page draws."""
    t0 = result.pop("t0")
    analyses = result.pop("analyses")
    playbacks = result.pop("playbacks")
    bases = result.pop("bases")
    tracks = result.pop("tracks")
    for channel in result["channels"]:
        channel["times"] = [t - t0 for t in channel["times"]]
        if channel.get("card"):
            channel["card"]["times"] = [t - t0 for t in channel["card"]["times"]]
    if result["transform"]:
        result["transform"]["times"] = [t - t0 for t in result["transform"]["times"]]
    result["input"] = [
        {"finger": finger, "points": [(t - t0, x, y) for t, x, y in samples]}
        for finger, samples in sorted(tracks.items(), key=lambda item: item[1][0][0])
    ]
    result["endMs"] = max(samples[-1][0] for samples in tracks.values()) - t0
    result["playback"] = {}
    for build, analysis in analyses.items():
        playback = playbacks[build]
        multi = analysis["fits"].get("multi")
        transform = playback["transform"]
        result["playback"][build] = {
            "padAspectRatio": analysis["timing"].get("padAspectRatio"),
            "cardMs": playback["cardMs"],
            "settle": playback["settle"],
            "values": playback["values"],
            "projection": [p["value"] for p in analysis["rawCurve"]],
            "floorBounce": playback["floorBounce"],
            "cardRange": playback["cardRange"],
            "path": thin(playback["path"]) if playback["path"] else None,
            "transform": {**transform, "frames": thin(transform["frames"])} if transform else None,
            "tracks": [
                {"finger": t["fingerId"], "onsetMs": t["onsetMs"], "durationMs": t["durationMs"],
                 "specimen": playback["tracks"][i]}
                for i, t in enumerate(multi["tracks"])
            ] if multi else [],
            "stackMs": playback["stackMs"],
            "stackOriginMs": bases[build] - t0,
            "timeScale": time_scale(analysis),
        }
    return round_all(result)


def path_metric(record, build, key):
    """A build's primary path number, wherever its channel sits. None without a path fit."""
    for channel in record["channels"]:
        if channel["key"] in ("primary", f"primary-{build}") and build in channel["metrics"]:
            return channel["metrics"][build][key]
    return None


def summarize(records):
    """Group counts. "Same" means within 0.1% of pad."""
    groups = {}
    for group in ("dataset", "take", "synthetic"):
        rows = [r for r in records if r["group"] == group]

        def tally(value):
            out = {"lower": 0, "higher": 0, "same": 0, "notCompared": 0}
            for r in rows:
                before, after = value(r, "before"), value(r, "after")
                if before is None or after is None:
                    out["notCompared"] += 1
                else:
                    out["lower" if after < before - 0.1 else "higher" if after > before + 0.1 else "same"] += 1
            return out

        groups[group] = {
            "captures": len(rows),
            "changedOutput": sum(not r["identical"] for r in rows),
            "changedKind": sum((r["builds"].get("before") or {}).get("kind")
                               != (r["builds"].get("after") or {}).get("kind") for r in rows),
            "pathRmse": tally(lambda r, b: path_metric(r, b, "rmse")),
            "trackRmse": tally(lambda r, b: (r["pooled"].get(b) or {}).get("rmse")),
            "crossedHandles": {
                b: sum(r["builds"][b]["crossedPath"][0] + r["builds"][b]["crossedEasing"][0]
                       for r in rows if b in r["builds"])
                for b in BUILDS},
        }
    return groups


def json_summary(meta, groups, records):
    """The page's numbers without any time series."""
    def per_build(source, keys=None):
        return {b: (v if keys is None else {k: v[k] for k in keys if k in v})
                for b, v in source.items() if v is not None}

    captures = []
    for r in records:
        builds = r["builds"]
        path = {}
        for channel in r["channels"]:
            if channel["key"].startswith("primary"):
                path.update(channel["metrics"])
        fingers = [
            {"finger": c["label"].split()[1],
             **per_build(c["metrics"], ("rmse", "max", "r2", "velocityRmse")),
             **({"cardRmse": c["card"]["metrics"]} if c.get("card") else {})}
            for c in r["channels"] if c["key"].startswith("f")
        ]
        entry = {"id": r["id"], "group": r["group"], "identical": r["identical"]}
        for key in ("kind", "model", "onsetMs", "leadMs", "durationMs", "trackCount", "playedR2", "easingRmse", "easingPeakRatio"):
            entry[key] = {b: v[key] for b, v in builds.items() if v.get(key) is not None}
        entry["crossedHandles"] = {b: v["crossedPath"][0] + v["crossedEasing"][0] for b, v in builds.items()}
        entry["path"] = path
        if fingers:
            entry["tracks"] = per_build(r["pooled"])
            entry["fingers"] = fingers
        if r["transform"]:
            entry["transform"] = r["transform"]["metrics"]
        if r["synthetic"]:
            entry["synthetic"] = r["synthetic"]
        entry["flags"] = r["flags"]
        captures.append(entry)
    units = {"path and tracks rmse, p95, max": "percent of pad", "velocityRmse": "pad widths per second",
             "cardRmse, progressRmse, easingRmse": "percent", "easingPeakRatio": "export / input over 32 ms", "rotationRmse, endRotation": "degrees",
             "scaleRmse, endScale": "scale factor", "translationRmse": "percent of pad"}
    return round_all({"meta": meta, "units": units, "groups": groups, "captures": captures}, 4)


def console_report(records):
    def cell(value, spec=".2f"):
        return "n/a" if value is None else format(value, spec)

    header = (f"{'Capture':<14}{'Kind Before > After':<24}{'Path RMSE %':<14}{'Path 2D R²':<16}"
              f"{'Path Vel':<12}{'Ease RMS %':<13}{'Ease Peak':<12}{'Tracks %':<12}{'Cards %':<12}{'1D R²':<16}{'Onset ms':<11}Duration ms")
    print("Paired values read Before/After.")
    for group, name in (("dataset", "Dataset"), ("take", "Takes"), ("synthetic", "Synthetic")):
        rows = [r for r in records if r["group"] == group]
        print(f"\n{name} ({len(rows)})\n{header}")
        for r in rows:
            b, a = r["builds"].get("before"), r["builds"].get("after")

            def pair(source, key, spec=".2f"):
                return "/".join(cell((source.get(x) or {}).get(key), spec) for x in BUILDS)

            def path(key, spec=".2f"):
                return "/".join(cell(path_metric(r, x, key), spec) for x in BUILDS)

            kind = f"{b['kind'] if b else 'failed'} > {a['kind'] if a else 'failed'}"
            print(f"{r['id']:<14}{kind:<24}{path('rmse'):<14}{path('r2', '.4f'):<16}{path('velocityRmse'):<12}"
                  f"{pair(r['builds'], 'easingRmse'):<13}{pair(r['builds'], 'easingPeakRatio'):<12}"
                  f"{pair(r['pooled'], 'rmse'):<12}{pair(r['pooled'], 'cardRmse', '.1f'):<12}"
                  f"{pair(r['builds'], 'playedR2', '.3f'):<16}{pair(r['builds'], 'onsetMs', '.0f'):<11}"
                  f"{pair(r['builds'], 'durationMs', '.0f')}")
        for r in rows:
            for build, checks in r["synthetic"].items():
                if build == "after" or r["synthetic"].get("before") != r["synthetic"].get("after"):
                    values = ", ".join(f"{k} {cell(v, '.1f') if isinstance(v, float) else v}"
                                       for k, v in checks.items())
                    print(f"  {r['id']} {build} against truth: {values}")
        for r in rows:
            for flag in r["flags"]:
                print(f"  {r['id']}: {flag}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--baseline-ref", default="c15ac24", help="git ref for the Before build")
    parser.add_argument("--after-src", type=Path, help="MomoCore folder for the After build")
    parser.add_argument("--dataset", type=Path, help="labelled capture folder")
    parser.add_argument("--takes-dir", type=Path, default=Path.home() / ".momo" / "takes")
    parser.add_argument("--out", type=Path, help="output HTML file")
    parser.add_argument("--json-out", type=Path, help="also write the numbers as compact JSON")
    parser.add_argument("--self-test-out", type=Path, help="also write a page that tests itself when opened")
    parser.add_argument("--pad-aspect-ratio", type=float, help="assume this width/height for untagged real recordings")
    args = parser.parse_args()
    if args.pad_aspect_ratio is not None and not 0.25 <= args.pad_aspect_ratio <= 4:
        parser.error("Pad aspect ratio must be between 0.25 and 4.")

    repo = Path(git(HERE, "rev-parse", "--show-toplevel").decode().strip())
    after_src = (args.after_src or repo / "Sources" / "MomoCore").resolve()
    dataset = args.dataset
    if dataset is None:
        dataset = repo / "dataset"
        if not any(dataset.glob("*.json")):
            dataset = main_worktree(repo) / "dataset"
    out = (args.out or repo / "momo-algo-review.html").resolve()
    build_root = repo / ".build" / "motion-review"

    before_src = build_root / "baseline-src"
    shutil.rmtree(before_src, ignore_errors=True)
    export_baseline(repo, args.baseline_ref, before_src)
    if not any(after_src.rglob("*.swift")):
        sys.exit(f"No Swift files in {after_src}")
    after_live = after_src
    after_src = snapshot_after(after_live, build_root / "after-src")
    hashes = {"before": source_hash(before_src), "after": source_hash(after_src)}
    contracts = {"before": playback_contract(before_src), "after": playback_contract(after_src)}

    def baseline_app(name):
        return git(repo, "show", f"{args.baseline_ref}:Sources/MomoApp/{name}").decode()

    def after_app(name):
        return (after_src.parent / "MomoApp" / name).read_text()

    hud_warnings = [w for w in (hud_warning("Before", baseline_app, contracts["before"]),
                                hud_warning("After", after_app, contracts["after"])) if w]
    binaries = {
        "before": compile_driver(before_src, build_root, "before"),
        "after": compile_driver(after_src, build_root, "after"),
    }

    takes = [args.takes_dir / f"mo_{name}.json" for name in TAKE_IDS]
    missing = [str(p) for p in takes if not p.is_file()]
    if missing:
        sys.exit("Missing takes:\n  " + "\n  ".join(missing))
    captures = dataset_captures(dataset) + [take_capture(p) for p in takes] + synthetic_captures()
    dataset_count = sum(c["group"] == "dataset" for c in captures)
    if dataset_count == 0:
        sys.exit(f"No captures with frames in {dataset}")
    print(f"{dataset_count} dataset captures, {len(takes)} takes, "
          f"{len(captures) - dataset_count - len(takes)} synthetic inputs", flush=True)

    input_digest = hashlib.sha256()
    records = []
    for capture in captures:
        input_digest.update(json.dumps([capture["id"], capture["frames"]], sort_keys=True).encode())
        if capture["group"] != "synthetic":
            timing = capture.get("saved", {}).get("timing", {})
            recorded = timing.get("padAspectRatio") or next(
                (f["padAspectRatio"] for f in capture["frames"] if f.get("padAspectRatio")), None)
            if recorded or args.pad_aspect_ratio:
                capture["frames"][0]["padAspectRatio"] = recorded or args.pad_aspect_ratio
                if not recorded:
                    capture["reference"] += f". Assumed sensor width/height {args.pad_aspect_ratio:.4f}"
        outputs, errors = {}, {}
        for build in BUILDS:
            outputs[build], errors[build] = analyze(binaries[build], capture)
        if not any(outputs.values()):
            sys.exit(f"Both builds failed on {capture['id']}: {errors}")
        records.append(page_record(evaluate(capture, outputs, errors, contracts)))

    same_source = hashes["before"] == hashes["after"]
    if same_source:
        drift = [r["id"] for r in records if not r["identical"]]
        if drift:
            sys.exit(f"Identical sources gave different output on: {', '.join(drift)}")

    meta = {
        "generated": datetime.datetime.now().astimezone().strftime("%B %d, %Y at %H:%M %Z"),
        "baselineRef": args.baseline_ref,
        "baselineCommit": git(repo, "rev-parse", "--short", args.baseline_ref).decode().strip(),
        "afterCheckout": checkout_of(after_live),
        "sameSource": same_source,
        "contracts": contracts,
        "hudWarnings": hud_warnings,
        "beforeHash": hashes["before"][:12],
        "afterHash": hashes["after"][:12],
        "inputHash": input_digest.hexdigest()[:12],
        "assumedAspectRatio": args.pad_aspect_ratio,
        "datasetCount": dataset_count,
        "takeCount": len(takes),
        "syntheticCount": len(captures) - dataset_count - len(takes),
    }
    groups = summarize(records)
    template = (HERE / "template.html").read_text()
    if template.count("__REVIEW_DATA__") != 1:
        sys.exit("template.html must contain __REVIEW_DATA__ exactly once")

    def write_page(path, extra):
        data = json.dumps({"meta": {**meta, **extra}, "groups": groups, "captures": records},
                          separators=(",", ":"), allow_nan=False)
        path.write_text(template.replace("__REVIEW_DATA__", data.replace("<", "\\u003c")))

    write_page(out, {})
    if args.self_test_out:
        write_page(args.self_test_out, {"selfTest": True})
    if args.json_out:
        args.json_out.write_text(json.dumps(json_summary(meta, groups, records),
                                            separators=(",", ":"), allow_nan=False) + "\n")

    console_report(records)
    if same_source:
        print("\nBefore and After compile the same sources, so every difference is zero by construction.")
    else:
        changed = sum(not r["identical"] for r in records)
        print(f"\nAfter differs from Before on {changed} of {len(records)} captures.")
    for warning in hud_warnings:
        print(warning)
    print(f"Wrote {out} ({out.stat().st_size / 1e6:.2f} MB)")
    if args.json_out:
        print(f"Wrote {args.json_out.resolve()} ({args.json_out.stat().st_size / 1e3:.0f} KB)")


if __name__ == "__main__":
    main()
