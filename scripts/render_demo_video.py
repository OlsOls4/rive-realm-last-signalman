#!/usr/bin/env python3
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

ROOT = "/workspace/rive-realm-last-signalman"
FRAMES_DIR = os.path.join(ROOT, "build", "video_frames")
VIDEO_DIR = os.path.join(ROOT, "video")
AUDIO_WAV = os.path.join(ROOT, "build", "demo-audio.wav")
OUT_MP4 = os.path.join(VIDEO_DIR, "demo.mp4")

os.makedirs(FRAMES_DIR, exist_ok=True)
os.makedirs(VIDEO_DIR, exist_ok=True)

ENV = os.environ.copy()
ENV["PATH"] = os.path.expanduser("~/.rive/bin") + ":" + ENV.get("PATH", "")

# Build a single continuous deterministic event timeline (in seconds, 62s total)
# Each event: (time_sec, cli_flag)
EVENTS = []

def add_ev(t, flag):
    EVENTS.append((round(t, 3), flag))

def add_aim(t, x, y):
    add_ev(t, f"--pointer=move@{x},{y}")

def add_dot(t, x, y):
    add_ev(t, f"--pointer=down@{x},{y}")
    add_ev(t + 0.09, f"--pointer=up@{x},{y}")

def add_dash(t, x, y):
    add_ev(t, f"--pointer=down@{x},{y}")
    add_ev(t + 0.60, f"--pointer=up@{x},{y}")

# 0.0 - 6.0s: Title screen showcase (sweeping beam)
# 6.0s: Click to ignite the lamp! -> Enters Chapter I (SS Alderney)
add_ev(6.0, "--pointer=click@640,360")
add_aim(6.8, 275, 382)
add_dot(9.2, 275, 382)
add_dash(11.0, 275, 382)
# Ch.I cleared at ~11.4s -> Ch.II loads at ~14.0s (The Singing Pod at 980,396)
add_aim(15.2, 980, 396)
add_dot(17.5, 980, 396)
add_dot(18.8, 980, 396)
add_dash(20.1, 980, 396)
# Ch.II cleared at ~20.5s -> Ch.III loads at ~23.1s (Black Gull at 365,367)
add_aim(24.2, 365, 367)
add_dash(26.5, 365, 367)
add_dot(28.0, 365, 367)
add_dash(29.3, 365, 367)
# Ch.III cleared at ~29.7s -> Ch.IV Split Horizon loads at ~32.3s!
# West MV St. Jude (225,374: DOT, DASH, DOT) & East RNLI Cutter (1055,367: DASH, DASH)
add_aim(33.2, 225, 374)
add_dot(35.8, 225, 374)
add_dash(37.2, 225, 374)
add_dot(38.8, 225, 374)
# Sweep East across the whole hurricane horizon!
add_aim(39.8, 640, 330)
add_aim(40.4, 1055, 367)
add_dash(42.2, 1055, 367)
add_dash(44.0, 1055, 367)
# Ch.IV cleared at ~44.4s -> Ch.V Dawn Finale loads at ~47.0s -> glides through 62.0s!

EVENTS.sort(key=lambda e: e[0])

def build_args_up_to(target_t):
    args = []
    cur = 0.0
    for ev_t, flag in EVENTS:
        if ev_t > target_t + 1e-6:
            break
        dt = ev_t - cur
        if dt > 0.001:
            args.append(f"--advance={dt:.3f}s")
            cur = ev_t
        args.append(flag)
    rem = target_t - cur
    if rem > 0.001:
        args.append(f"--advance={rem:.3f}s")
    return args

# 1. Render full 62s synchronized procedural audio WAV in ONE fast pass!
print("Rendering 62s synchronized procedural audio...", flush=True)
audio_args = ["rive", "."] + build_args_up_to(62.0) + [f"--render-audio={AUDIO_WAV}"]
r_aud = subprocess.run(audio_args, cwd=ROOT, env=ENV, capture_output=True, text=True)
if r_aud.returncode != 0:
    print("AUDIO RENDER FAILED:", r_aud.stdout, r_aud.stderr, file=sys.stderr)
    sys.exit(1)
print("Audio rendered:", AUDIO_WAV, os.path.getsize(AUDIO_WAV), "bytes", flush=True)

# 2. Render 62s at 8 fps (496 real Rive frames) in parallel across 8 workers
FPS = 8
DURATION = 62.0
TOTAL_FRAMES = int(DURATION * FPS)

def render_frame(idx):
    t = idx / float(FPS)
    out_png = os.path.join(FRAMES_DIR, f"frame_{idx:04d}.png")
    cmd = ["rive", "."] + build_args_up_to(t) + [f"--screenshot={out_png}"]
    res = subprocess.run(cmd, cwd=ROOT, env=ENV, capture_output=True, text=True)
    if res.returncode != 0 or not os.path.exists(out_png) or os.path.getsize(out_png) < 20000:
        raise RuntimeError(f"Frame {idx} failed: rc={res.returncode} {res.stderr}")
    return idx

print(f"Rendering {TOTAL_FRAMES} real Rive frames ({FPS}fps x {DURATION}s) with 8 workers...", flush=True)
with ThreadPoolExecutor(max_workers=8) as ex:
    done = 0
    for _ in ex.map(render_frame, range(TOTAL_FRAMES)):
        done += 1
        if done % 100 == 0 or done == TOTAL_FRAMES:
            print(f"  rendered {done}/{TOTAL_FRAMES} frames", flush=True)

# 3. Assemble 1920x1080 30fps MP4 with real procedural audio & subtle narrative captions!
FONT = os.path.join(ROOT, "assets", "fonts", "SansSemiBold.ttf")

def cap(text, t0, t1):
    safe = text.replace(":", r"\:").replace("'", "")
    return (
        f"drawtext=fontfile='{FONT}':text='{safe}':"
        f"fontcolor=0xFFF4D6:fontsize=28:box=1:boxcolor=0x08101CCC:boxborderw=14:"
        f"x=(w-text_w)/2:y=h-120:enable='between(t,{t0},{t1})'"
    )

vf = ",".join([
    "scale=1920:1080:flags=lanczos",
    "framerate=fps=30:interp_start=0:interp_end=255:scene=100",
    cap("THE LAST SIGNALMAN  |  Native Rive Realm Story + Procedural Audio", 0.4, 5.5),
    cap("Sweep the Fresnel beam to reveal hidden ships & reefs in the fog", 6.8, 13.5),
    cap("Snap the brass shutter in rhythm: SHORT = DOT, HOLD = DASH", 15.0, 22.0),
    cap("5 chapters, 5 distinct vessels, real-time AnimaScript + RML", 23.8, 31.2),
    cap("CHAPTER IV CLIMAX: Two vessels cry out on opposite reefs at once", 32.8, 44.5),
    cap("CHAPTER V DAWN: 3 endings shaped by every vessel you guide home", 48.0, 57.5),
    cap("Built with Rive CLI + Rive Editor  |  Play on Rive Realm", 58.0, 61.8),
    "fade=t=in:st=0:d=0.6",
    "fade=t=out:st=61.0:d=1.0",
])

af = "volume=8dB,alimiter=limit=0.92,afade=t=in:st=6.0:d=0.5,afade=t=out:st=60.5:d=1.5"

ff_cmd = [
    "ffmpeg", "-y", "-hide_banner", "-loglevel", "warning",
    "-framerate", str(FPS),
    "-i", os.path.join(FRAMES_DIR, "frame_%04d.png"),
    "-i", AUDIO_WAV,
    "-vf", vf,
    "-af", af,
    "-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", "yuv420p",
    "-c:a", "aac", "-b:a", "192k", "-ar", "48000",
    "-t", str(DURATION),
    "-movflags", "+faststart",
    OUT_MP4,
]
print("Encoding 1920x1080 MP4 with ffmpeg...", flush=True)
r_ff = subprocess.run(ff_cmd, cwd=ROOT, capture_output=True, text=True)
if r_ff.returncode != 0:
    print("FFMPEG FAILED:", r_ff.stderr, file=sys.stderr)
    sys.exit(1)

print("SUCCESS! Wrote", OUT_MP4, os.path.getsize(OUT_MP4), "bytes", flush=True)
