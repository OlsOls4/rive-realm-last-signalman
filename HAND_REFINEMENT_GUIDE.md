# Rive Editor Hand-Refinement Guide (Human Touch — 10/40 pts)

After running `rive login` and `rive push`, open the synced file in **https://editor.rive.app** to apply genuine hand-crafted polish:

1. **CompassRoseRig (`0:100`)**: Enhance the brass compass ring with hand-drawn tick marks, bevel highlights, and an ornate brass pointer needle (it already rotates live via `SignalmanVM.lensRotation`).
2. **TitleCard & EndingCard (`0:130`, `0:140`)**: Add subtle bespoke vector art (anchor/lighthouse filigree, custom letter-spacing, and keyframed entrance easing on `Idle` / new state machine layers).
3. **Animated Realm Cover Artboard**: Duplicate `Main` or create a dedicated `Cover` artboard with a smooth 4-second looping Fresnel beam sweep + bobbing ship silhouette, then select it as the animated cover in `Publish > To Rive Realm`.
4. **Sync Back**: Run `rive pull` locally if you want to commit your Editor refinements back into Git, or publish straight from `Publish > To Rive Realm` in the Editor.
