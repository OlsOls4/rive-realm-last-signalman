#!/usr/bin/env python3
"""Headless scripted playthrough tests for The Last Signalman.
Each CLI invocation replays the input timeline from the start (deterministic),
stepping in fixed dt increments to simulate low fps, then dumps the view model.
Usage: python3 scripts/playtest.py
"""
import json, os, subprocess, sys

ROOT = "/workspace/rive-realm-last-signalman"
ENV = dict(os.environ)
ENV["PATH"] = os.path.expanduser("~/.rive/bin") + ":" + ENV["PATH"]

# Vessel aim points (artboard coords)
ALD = (275, 382)    # Ch I  SS Alderney: DOT DASH
POD = (980, 396)    # Ch II Singing Pod: DOT DOT DASH
GULL = (365, 367)   # Ch III Black Gull: DASH DOT DASH
JUDE = (225, 374)   # Ch IV MV St. Jude: DOT DASH DOT
CUTTER = (1055, 367)  # Ch IV RNLI Cutter: DASH DASH
BUTTON = (1126, 605)

class Timeline:
    def __init__(self, dt):
        self.dt = dt
        self.ev = []  # (time, flag)
        self.t = 0.0
    def wait(self, s):
        self.t += s
        return self
    def add(self, flag):
        self.ev.append((self.t, flag))
    def click(self, p):
        self.add(f"--pointer=click@{p[0]},{p[1]}")
        return self
    def aim(self, p):
        self.add(f"--pointer=move@{p[0]},{p[1]}")
        return self
    def tap(self, p, hold):
        self.add(f"--pointer=down@{p[0]},{p[1]}")
        self.wait(hold)
        self.add(f"--pointer=up@{p[0]},{p[1]}")
    def key(self, hold):
        self.add("--key=space:down")
        self.wait(hold)
        self.add("--key=space:up")
    def dot(self, p, via="pointer"):
        self.key(0.10) if via == "key" else self.tap(p, 0.10)
    def dash(self, p, via="pointer", hold=0.6):
        self.key(hold) if via == "key" else self.tap(p, hold)
    def args(self):
        out, cur = [], 0.0
        for t, flag in self.ev:
            steps = int(round((t - cur) / self.dt))
            for _ in range(steps):
                out.append(f"--advance={self.dt}s")
            cur += steps * self.dt
            out.append(flag)
        tail = int(round((self.t - cur) / self.dt))
        for _ in range(tail):
            out.append(f"--advance={self.dt}s")
        return out

def run(tl, shot=None):
    dump = os.path.join(ROOT, "build", "playtest.data.json")
    cmd = ["rive", "."] + tl.args() + [f"--data-dump={dump}"]
    if shot:
        cmd.append(f"--screenshot={shot}")
    r = subprocess.run(cmd, cwd=ROOT, env=ENV, capture_output=True, text=True)
    if r.returncode != 0:
        print(r.stdout, r.stderr)
        raise SystemExit("rive failed")
    data = json.load(open(dump))
    props = {p["name"]: p["value"] for p in data["viewModel"]["properties"]}
    keys = [l for l in (r.stdout + r.stderr).splitlines() if "key:" in l]
    return props, keys

def chapter1(dt, via, dash_hold=0.6, shot=None):
    tl = Timeline(dt)
    tl.wait(1.5).click((640, 360))
    tl.wait(0.6).aim(ALD).wait(0.4)
    tl.dot(ALD, via)
    tl.wait(0.5)
    tl.dash(ALD, via, dash_hold)
    tl.wait(0.6)
    return run(tl, shot)

def full_run(dt, via):
    tl = Timeline(dt)
    tl.wait(1.5).click((640, 360))
    tl.wait(0.6).aim(ALD).wait(0.4)
    tl.dot(ALD, via); tl.wait(0.4); tl.dash(ALD, via)
    tl.wait(3.0)  # clear -> ch II
    tl.aim(POD).wait(0.4)
    tl.dot(POD, via); tl.wait(0.4); tl.dot(POD, via); tl.wait(0.4); tl.dash(POD, via)
    tl.wait(3.0)
    tl.aim(GULL).wait(0.4)
    tl.dash(GULL, via); tl.wait(0.4); tl.dot(GULL, via); tl.wait(0.4); tl.dash(GULL, via)
    tl.wait(3.0)
    tl.aim(JUDE).wait(0.4)
    tl.dot(JUDE, via); tl.wait(0.4); tl.dash(JUDE, via); tl.wait(0.4); tl.dot(JUDE, via)
    tl.wait(0.4)
    tl.aim(CUTTER).wait(0.4)
    tl.dash(CUTTER, via); tl.wait(0.4); tl.dash(CUTTER, via)
    tl.wait(7.0)
    return run(tl, os.path.join(ROOT, "assets", "shots", "test_full_run_dawn.png"))

results = []
def check(name, props, want_title, want_status=None):
    ok = want_title in props["chapterTitle"] and (want_status is None or want_status in props["vesselStatus"])
    results.append(ok)
    print(f"{'PASS' if ok else 'FAIL'}  {name}: title={props['chapterTitle']!r} status={props['vesselStatus']!r}")

# 1. Chapter I at simulated 10 fps (0.1s steps), pointer input
p, _ = chapter1(0.1, "pointer", shot=os.path.join(ROOT, "assets", "shots", "test_ch1_lowfps_pointer.png"))
check("Ch I via pointer, 10 fps steps", p, "SIGNAL RECEIVED", "1 OF 5")

# 2. Chapter I at simulated 10 fps, Space key (needs focus)
p, keys = chapter1(0.1, "key")
check("Ch I via Space key, 10 fps steps", p, "SIGNAL RECEIVED", "1 OF 5")
if keys:
    print("   key messages:", keys[:2])

# 3. Long dash holds (3.5s) at 5 fps (0.2s steps)
p, _ = chapter1(0.2, "pointer", dash_hold=3.5)
check("Ch I via pointer, 3.5s dash hold, 5 fps steps", p, "SIGNAL RECEIVED", "1 OF 5")

# 4. Full 5/5 run at 10 fps
p, _ = full_run(0.1, "pointer")
check("Full run via pointer, 10 fps steps", p, "FIRST LIGHT", "5 OF 5")
print("   ending:", p["endingTitle"])
results.append("BEACON UNBROKEN" in p["endingTitle"])

print("ALL PASS" if all(results) else "SOME FAILED")
sys.exit(0 if all(results) else 1)
