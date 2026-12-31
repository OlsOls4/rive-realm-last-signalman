# The Last Signalman — Rive Realm Challenge Entry

> *The storm is rising. Five vessels are blind in the fog. Aim the Fresnel beam, snap the brass shutter, and guide them past the reef before the lamp goes dark.*

Built for the **Rive Realm Challenge (Rive × Contra)** by Olly McBride (Bristol, UK).

## Features
- **100% Native Rive Realm Architecture**: Pure AnimaScript (`scripting: wasm`) + native RML vector artboards, View Models, Data Binding, and real-time procedural audio — zero external JS/HTML/server.
- **Dual Tactile Mechanics**:
  - **Sweep the Fresnel Beam** (Mouse/Touch drag or Left/Right / A/D keys) with spring-damped mechanical inertia to physically illuminate hidden vessels and jagged reefs.
  - **Snap the Brass Shutter** (Click/Tap, Bottom-Right Brass Shutter button, or Spacebar: short tap = **DOT `•`**, hold ≥0.24s = **DASH `━`**) to answer each vessel's diegetic acoustic signal rings.
- **5-Chapter Interactive Story with 3 Endings**:
  1. *Chapter I — SS Alderney* (Mail Packet)
  2. *Chapter II — The Singing Pod* (Mother Whale & Calf)
  3. *Chapter III — Black Gull* (The Smuggler's Skiff)
  4. *Chapter IV — The Split Horizon* (Peak hurricane dual-vessel climax on opposite reefs!)
  5. *Chapter V — First Light* (Molten amber dawn finale with 3 endings: *The Beacon Unbroken*, *The Quiet Crossing*, *The Ghost Watch*)
- **Real-Time Procedural Audio (`src/audio.as`)**: AnimaScript `AudioProcessor` synthesizing ocean surf & storm rain, detuned brass foghorn chords, mechanical brass shutter clacks, warm lantern dot/dash chimes, rolling thunder, rescue triad swells, and dawn harmonic pad (with graceful `failed` fallback on non-COI browsers).
- **Rive Editor Hand-Refinable Hybrid Rig**: Native RML nodes (`TitleCard`, `HudOverlay`, `EndingCard`, `CompassRoseRig`) bound to `SignalmanVM` View Model properties so artwork, typography, easing curves, and an animated Realm cover can be refined directly in the Rive Editor via `rive push` / `rive pull`.

## Local Build & Verification
```bash
rive . --verify
rive . --advance=1.8s --screenshot=assets/cover.png
rive . --pointer=click@640,360 --advance=2s --render-audio=build/audio-test.wav
```

## Honest Attribution (AI Agents & Hand Refinement)
- Core AnimaScript gameplay engine (`src/main.as`), procedural audio synthesizer (`src/audio.as`), initial RML scene (`scene.rml`), and headless CLI verification were built using Grok Bot + Rive CLI 1.16.0.
- See `HAND_REFINEMENT_GUIDE.md` for the exact Rive Editor hand-refinement pass (custom vector lighthouse/compass styling, easing curves, and animated Realm cover) before final submission.
