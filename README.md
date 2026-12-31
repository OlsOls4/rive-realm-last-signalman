# The Last Signalman

> Keep the last lighthouse burning through a night storm, and use dots and dashes of light to guide five vessels home before dawn.

An interactive story for the Rive Realm Challenge by Rive × Contra, submitted by Olly McBride.

- **Play:** [The Last Signalman on Rive Realm](https://rive.app/realm/posts/the-last-signalman-b0uc5j)
- **Source:** [OlsOls4/rive-realm-last-signalman](https://github.com/OlsOls4/rive-realm-last-signalman)
- **Videos:** [full demo](video/demo.mp4) and [short cut](video/x-post.mp4)
- **Submission text:** [SUBMISSION.md](SUBMISSION.md)

![Gameplay](assets/shots/test_ch1_lowfps_pointer.png)

## How to play

1. Click or tap to start and enable sound.
2. Move the mouse over the sea, or drag your finger across it, to aim the lighthouse beam. The light reveals vessels through the fog.
3. Repeat the pattern shown above the lit vessel. A quick click or tap sends a **dot**; holding for at least 0.35 seconds and releasing sends a **dash**. You can also click or hold the brass shutter button at the bottom right, which keeps the beam where it is.
4. A mismatched signal does not reset your progress. Reach each vessel before its time runs out.

There are five chapters:

1. **SS Alderney** — the mail packet.
2. **The Singing Pod** — a mother whale and her calf.
3. **Black Gull** — a smuggler's skiff.
4. **The Split Horizon** — two vessels on opposite sides of the sea at the peak of the storm.
5. **First Light** — dawn, with one of three endings:
   - *The Beacon Unbroken*: all five vessels saved.
   - *The Quiet Crossing*: three or four saved.
   - *The Ghost Watch*: two or fewer saved.

Click or tap on the ending screen to play again. Keyboard controls are also implemented (Left/Right or A/D to aim, Space to start or signal), but the game is fully playable with mouse or touch, which are the recommended controls.

## Setup and development

Built and tested with Rive CLI 1.16.0.

```bash
git clone https://github.com/OlsOls4/rive-realm-last-signalman.git
cd rive-realm-last-signalman
rive login
rive . --verify
rive . --advance=1.8s --screenshot=/tmp/signalman.png
python3 scripts/playtest.py
```

The playtest script replays scripted input headlessly, including low-frame-rate cases. To render the videos, install Python 3 and ffmpeg:

```bash
python3 scripts/render_demo_video.py   # video/demo.mp4
python3 scripts/render_x_video.py      # video/x-post.mp4
```

The render scripts write to the project directory. To sync with the Rive Editor, use `rive push` and `rive pull`. `rive . --publish=realm --check` dry-runs publishing; `rive . --publish=realm` publishes using the identifiers in `rive.yaml`. To publish your own copy, use your own Rive workspace and file.

## Architecture

The game is a self-contained Rive file; Rive Realm serves it without a separate server.

| Path | Purpose |
| --- | --- |
| `rive.yaml` | Project, Rive file and Realm publishing configuration. |
| `scene.rml` | The 1280×720 Main artboard: title card, HUD, ending card, compass rose, seagulls, focus handling and input listeners. |
| `src/main.as` | AnimaScript game logic compiled to WebAssembly. Handles chapters, input, beam aiming, signals and real-time drawing of the sea, sky, weather and vessels. |
| `src/audio.as` | Procedural audio processor that synthesizes surf, rain, foghorns, shutter clicks, chimes, thunder, rescue sounds and the dawn music. |
| `assets/` | Fonts and screenshots. |
| `scripts/` | Headless playtests and video rendering. |
| `video/` | Rendered videos. |

`SignalmanGame` drives the data-bound UI through the `SignalmanVM` view model. State Machine 1 runs the idle state and, in parallel, the GullsDrift Layer, which loops the six-second gull animation.

## How it was built

AI agents built most of this project using the Rive CLI: the gameplay scripts, the RML scene, the procedural audio, the story, the tests and the video pipeline. One refinement pass was then carried out in the Rive Editor UI by an AI computer-use agent operating the Editor with a mouse and pen, under Olly McBride's direction. In that pass, the agent used the Pen tool to draw two seagull wing shapes (colour #E8E2D0, each roughly 40–45 px wide) in the upper sky. It created a new six-second looping timeline, "Timeline 1", and set position keyframes with cubic ease-in/ease-out curves so the gulls drift and bob. It added this timeline to State Machine 1 as a new layer, "GullsDrift Layer". Olly directed the project by choosing to enter the challenge and setting its constraints; he did not hand-draw anything himself.

The Rive Editor refinements were pulled back into this repository in commit 27e3036. `HAND_REFINEMENT_GUIDE.md` records earlier suggestions for further Editor work; those suggestions were not carried out.
