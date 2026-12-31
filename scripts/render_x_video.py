#!/usr/bin/env python3
"""Cut a 38.5s social video from the frames and audio rendered by render_demo_video.py."""
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FRAMES = os.path.join(ROOT, "build", "video_frames")
AUDIO = os.path.join(ROOT, "build", "demo-audio.wav")
FONT = os.path.join(ROOT, "assets", "fonts", "SansSemiBold.ttf")
OUT = os.path.join(ROOT, "video", "x-post.mp4")

# (start, end) in the main demo timeline, with captions.
SEGMENTS = [
    (34.5, 46.0, "Two ships. One lighthouse. Can you save them both?"),
    (7.5, 13.5, "Aim the beam. Click or tap for a dot, hold for a dash"),
    (16.0, 22.5, "Guide a mother whale and her calf to safety"),
    (25.0, 31.5, "Five chapters through the storm, with procedural sound"),
    (47.5, 55.5, "THE LAST SIGNALMAN  |  Three endings  |  Play on Rive Realm"),
]

with tempfile.TemporaryDirectory() as tmp:
    vf = ["scale=1920:1080:flags=lanczos", "framerate=fps=30:interp_start=0:interp_end=255:scene=100"]
    af = []
    n = 0
    t = 0.0
    for i, (a, b, text) in enumerate(SEGMENTS):
        for k in range(round(a * 8), round(b * 8)):
            os.symlink(os.path.join(FRAMES, f"frame_{k:04d}.png"), os.path.join(tmp, f"frame_{n:04d}.png"))
            n += 1
        d = b - a
        end = t + d
        caption = text.replace(":", r"\:")
        vf.append(
            f"drawtext=fontfile='{FONT}':text='{caption}':fontcolor=0xFFF4D6:fontsize=30:"
            f"box=1:boxcolor=0x08101CE6:boxborderw=14:x=(w-text_w)/2:y=h-165:"
            f"enable='gte(t,{t})*lt(t,{end})'"
        )
        af.append(
            f"[1:a]atrim=start={a}:end={b},asetpts=PTS-STARTPTS,volume=8dB,alimiter=limit=0.92,"
            f"afade=t=in:st=0:d=0.08,afade=t=out:st={d-0.15:.2f}:d=0.15[a{i}]"
        )
        t = end

    af.append("".join(f"[a{i}]" for i in range(len(SEGMENTS))) + f"concat=n={len(SEGMENTS)}:v=0:a=1[a]")
    filters = "[0:v]" + ",".join(vf) + "[v];" + ";".join(af)
    cmd = [
        "ffmpeg", "-y", "-hide_banner", "-loglevel", "warning",
        "-framerate", "8", "-i", os.path.join(tmp, "frame_%04d.png"),
        "-i", AUDIO,
        "-filter_complex", filters,
        "-map", "[v]", "-map", "[a]",
        "-r", "30", "-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", "yuv420p",
        "-c:a", "aac", "-b:a", "192k", "-ar", "48000",
        "-t", str(t), "-movflags", "+faststart", OUT,
    ]
    r = subprocess.run(cmd)
    if r.returncode:
        sys.exit(r.returncode)
print("SUCCESS! Wrote", OUT, os.path.getsize(OUT), "bytes")
