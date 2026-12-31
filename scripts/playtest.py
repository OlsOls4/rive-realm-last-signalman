#!/usr/bin/env python3
"""Headless scripted playthrough tests for The Last Signalman.
Each CLI invocation replays the input timeline from the start (deterministic),
stepping in fixed dt increments to simulate low fps, then dumps the view model.

Controls under test: two buttons, DOT (bottom left) and DASH (bottom right).
Space / Z = DOT, X / Enter = DASH. Dragging the sea only aims the light.
Chapter I is a guided tutorial: aim, read, DOT, DASH. Signals are ignored
until the reading step has finished.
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
DOT_BTN = (172, 644)
DASH_BTN = (1108, 644)
SEA = (640, 300)

class Timeline:
    def __init__(self, dt):
        self.dt = dt
        self.ev = []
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
    def tap(self, p):
        self.add(f"--pointer=down@{p[0]},{p[1]}")
        self.wait(0.08)
        self.add(f"--pointer=up@{p[0]},{p[1]}")
    def key(self, name):
        self.add(f"--key={name}:down")
        self.wait(0.08)
        self.add(f"--key={name}:up")
    def dot(self, via="pointer"):
        if via == "key":
            self.key("space")
        elif via == "z":
            self.key("z")
        else:
            self.tap(DOT_BTN)
    def dash(self, via="pointer"):
        if via == "key":
            self.key("x")
        elif via == "enter":
            self.key("enter")
        else:
            self.tap(DASH_BTN)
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

def start_and_aim(tl):
    tl.wait(1.5).click((640, 360))
    tl.wait(0.6).aim(ALD).wait(0.4)
    return tl

def tutorial_ready(tl):
    # Aim, then let the reading step finish so the DOT step begins.
    start_and_aim(tl)
    tl.wait(4.6)
    return tl

def chapter1(dt, via, shot=None):
    tl = Timeline(dt)
    tutorial_ready(tl)
    tl.dot(via)
    tl.wait(0.5)
    tl.dash(via)
    tl.wait(0.6)
    return run(tl, shot)

def tutorial_ignores_early_signal(dt):
    # Pressing DOT before aiming must not advance the signal.
    tl = Timeline(dt)
    start_and_aim(tl)
    tl.dot("pointer")
    tl.wait(0.3)
    tl.dash("pointer")
    tl.wait(0.4)
    return run(tl)

def drag_does_not_signal(dt):
    # A press-and-drag on the sea aims, and releasing it must not send DOT.
    tl = Timeline(dt)
    tutorial_ready(tl)
    tl.add("--pointer=down@640,300")
    tl.wait(0.1)
    tl.add("--pointer=move@275,382")
    tl.wait(0.2)
    tl.add("--pointer=up@275,382")
    tl.wait(0.4)
    tl.dash("pointer")  # wrong: needs DOT first, so ship stays unsaved
    tl.wait(0.4)
    return run(tl)

def full_run(dt, via):
    tl = Timeline(dt)
    tutorial_ready(tl)
    tl.dot(via); tl.wait(0.4); tl.dash(via)
    tl.wait(6.0)  # tutorial wrap-up -> ch II
    tl.aim(POD).wait(0.4)
    tl.dot(via); tl.wait(0.4); tl.dot(via); tl.wait(0.4); tl.dash(via)
    tl.wait(3.6)
    tl.aim(GULL).wait(0.4)
    tl.dash(via); tl.wait(0.4); tl.dot(via); tl.wait(0.4); tl.dash(via)
    tl.wait(3.6)
    tl.aim(JUDE).wait(0.4)
    tl.dot(via); tl.wait(0.4); tl.dash(via); tl.wait(0.4); tl.dot(via)
    tl.wait(0.4)
    tl.aim(CUTTER).wait(0.4)
    tl.dash(via); tl.wait(0.4); tl.dash(via)
    tl.wait(7.0)
    return run(tl, os.path.join(ROOT, "assets", "shots", "test_full_run_dawn.png"))

results = []
def check(name, props, want_title, want_status=None):
    ok = want_title in props["chapterTitle"] and (want_status is None or want_status in props["vesselStatus"])
    results.append(ok)
    print(f"{'PASS' if ok else 'FAIL'}  {name}: title={props['chapterTitle']!r} status={props['vesselStatus']!r}")

p, _ = chapter1(0.1, "pointer", shot=os.path.join(ROOT, "assets", "shots", "test_ch1_lowfps_pointer.png"))
check("Tutorial Ch I via DOT/DASH buttons, 10 fps steps", p, "SIGNAL RECEIVED", "1 OF 5")

p, keys = chapter1(0.1, "key")
check("Tutorial Ch I via Space (DOT) and X (DASH), 10 fps steps", p, "SIGNAL RECEIVED", "1 OF 5")
if keys:
    print("   key messages:", keys[:2])

p, _ = chapter1(0.2, "pointer")
check("Tutorial Ch I via buttons, 5 fps steps", p, "SIGNAL RECEIVED", "1 OF 5")

p, _ = tutorial_ignores_early_signal(0.1)
check("Signals before aiming do not save the tutorial ship", p, "CHAPTER I", "0 OF 5")

p, _ = drag_does_not_signal(0.1)
check("Dragging the sea does not send a signal", p, "CHAPTER I", "0 OF 5")

p, _ = full_run(0.1, "pointer")
check("Full run via buttons, 10 fps steps", p, "FIRST LIGHT", "5 OF 5")
print("   ending:", p["endingTitle"])
results.append("BEACON UNBROKEN" in p["endingTitle"])

print("ALL PASS" if all(results) else "SOME FAILED")
sys.exit(0 if all(results) else 1)
