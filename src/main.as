import { Layout, Context } from "rive/host";
import { Renderer } from "rive/renderer";
import { Paint, PaintStyle, BlendMode, Gradient, GradientStop } from "rive/paint";
import { Path } from "rive/path";
import { Vector } from "rive/vector";
import { Color } from "rive/color";
import { PointerEvent, KeyboardEvent } from "rive/events";
import { PropertyNumber, PropertyString } from "rive/data";
import { Audio, AudioHandle } from "rive/audio";
import { Snapshot } from "rive/shared";
import { AudioParams, StormAudioProcessor } from "./audio";

// Game phases
const PHASE_TITLE: i32 = 0;
const PHASE_PLAYING: i32 = 1;
const PHASE_CHAPTER_CLEAR: i32 = 2;
const PHASE_DAWN: i32 = 3;

// Signal symbols: 0 = DOT, 1 = DASH
const SYM_DOT: i32 = 0;
const SYM_DASH: i32 = 1;

// Vessel kinds
const KIND_STEAMER: i32 = 0;
const KIND_WHALE: i32 = 1;
const KIND_SKIFF: i32 = 2;
const KIND_TRAWLER: i32 = 3;
const KIND_CUTTER: i32 = 4;

class DrawSlot {
    path: Path = new Path();
    paint: Paint = new Paint();
}

class Raindrop {
    x: f64 = 0.0;
    y: f64 = 0.0;
    speed: f64 = 1.0;
    len: f64 = 18.0;
}

class AcousticRing {
    active: bool = false;
    x: f64 = 0.0;
    y: f64 = 0.0;
    age: f64 = 0.0;
    maxAge: f64 = 2.0;
    isDash: bool = false;
    isWarm: bool = false;
}

class Vessel {
    active: bool = false;
    rescued: bool = false;
    lost: bool = false;
    kind: i32 = 0;
    name: string = "";
    callLine: string = "";
    savedLine: string = "";
    // Normalized coordinates (0..1)
    x: f64 = 0.2;
    y: f64 = 0.45;
    startX: f64 = 0.2;
    targetX: f64 = 0.45;
    driftSpeed: f64 = 0.012;
    dangerTimer: f64 = 0.0;
    maxDanger: f64 = 38.0;
    fogFreq: f64 = 110.0;

    // Signal pattern (up to 4 symbols)
    patLen: i32 = 2;
    pat0: i32 = 0;
    pat1: i32 = 1;
    pat2: i32 = 0;
    pat3: i32 = 0;
    matched: i32 = 0;

    // Acoustic pulse timing
    pulseTimer: f64 = 0.0;
    pulseIdx: i32 = 0;
    illumination: f64 = 0.0;
    sailAway: f64 = 0.0;
}

function clamp(v: f64, lo: f64, hi: f64): f64 {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

function lerp(a: f64, b: f64, t: f64): f64 {
    return a + (b - a) * t;
}

function lerpColor(r1: f64, g1: f64, b1: f64, r2: f64, g2: f64, b2: f64, t: f64, alpha: f64 = 255.0): Color {
    let ct = clamp(t, 0.0, 1.0);
    let r = <i32>clamp(lerp(r1, r2, ct), 0.0, 255.0);
    let g = <i32>clamp(lerp(g1, g2, ct), 0.0, 255.0);
    let b = <i32>clamp(lerp(b1, b2, ct), 0.0, 255.0);
    let a = <i32>clamp(alpha, 0.0, 255.0);
    return Color.rgba(r, g, b, a);
}

export class SignalmanGame extends Layout {
    context: Context? = null;
    width: f64 = 1280.0;
    height: f64 = 720.0;
    elapsed: f64 = 0.0;

    // ViewModel properties for RML UI & Editor-refinable nodes
    vmChapterTitle: PropertyString? = null;
    vmStoryCaption: PropertyString? = null;
    vmVesselStatus: PropertyString? = null;
    vmControlHint: PropertyString? = null;
    vmTitleHeadline: PropertyString? = null;
    vmTitleSub: PropertyString? = null;
    vmEndingTitle: PropertyString? = null;
    vmEndingBody: PropertyString? = null;
    vmTitleOpacity: PropertyNumber? = null;
    vmHudOpacity: PropertyNumber? = null;
    vmEndingOpacity: PropertyNumber? = null;
    vmLensRotation: PropertyNumber? = null;
    vmShutterGlow: PropertyNumber? = null;

    // Audio
    audioSnap: Snapshot<AudioParams>? = null;
    audioParams: AudioParams = new AudioParams();
    audioHandle: AudioHandle? = null;
    audioStarted: bool = false;

    // Game state
    phase: i32 = PHASE_TITLE;
    chapter: i32 = 1;
    phaseTimer: f64 = 0.0;
    savedCount: i32 = 0;
    lostCount: i32 = 0;
    dawnProgress: f64 = 0.0;
    stormIntensity: f64 = 0.72;

    // Beam & brass shutter mechanics
    // Beam angle in radians: -PI/2 is straight up; range [-PI*0.86, -PI*0.14]
    beamAngle: f64 = -1.5707963;
    targetBeamAngle: f64 = -1.5707963;
    beamVel: f64 = 0.0;
    keyLeft: bool = false;
    keyRight: bool = false;

    shutterPressed: bool = false;
    shutterHoldTime: f64 = 0.0;
    shutterFlare: f64 = 0.0;
    pointerDownPos: Vector = Vector.xy(0, 0);
    pointerMovedDist: f64 = 0.0;
    isDraggingShutterBtn: bool = false;

    // Feedback flash for wrong/right signal
    feedbackGlow: f64 = 0.0;
    feedbackGood: bool = true;
    lightningFlash: f64 = 0.0;
    lightningTimer: f64 = 5.0;
    lightningX: f64 = 0.35;

    // Vessels (2 slots to support Chapter 4 dual-vessel climax!)
    vessels: Vessel[] = [];
    rings: AcousticRing[] = [];
    rain: Raindrop[] = [];

    // Reusable per-frame DrawSlot pool (never mutate a Path drawn in same frame)
    pool: DrawSlot[] = [];
    poolIdx: i32 = 0;

    override init(context: Context): bool {
        this.context = context;

        // Pre-allocate vessels
        this.vessels = [new Vessel(), new Vessel()];

        // Pre-allocate acoustic rings
        this.rings = [];
        for (let i = 0; i < 24; i++) {
            this.rings.push(new AcousticRing());
        }

        // Pre-allocate rain particles deterministically
        this.rain = [];
        let seed: u32 = 0x9E3779B9;
        for (let i = 0; i < 95; i++) {
            seed ^= seed << 13;
            seed ^= seed >> 17;
            seed ^= seed << 5;
            let r = new Raindrop();
            r.x = <f64>(seed & 0xFFFF) / 65536.0;
            seed ^= seed << 13;
            seed ^= seed >> 17;
            seed ^= seed << 5;
            r.y = <f64>(seed & 0xFFFF) / 65536.0;
            r.speed = 0.65 + (<f64>((seed >> 16) & 0xFF) / 255.0) * 0.85;
            r.len = 14.0 + (<f64>((seed >> 8) & 0xFF) / 255.0) * 18.0;
            this.rain.push(r);
        }

        // Bind ViewModel properties if present
        let vm = context.viewModel();
        if (vm != null) {
            this.vmChapterTitle = vm.getString("chapterTitle");
            this.vmStoryCaption = vm.getString("storyCaption");
            this.vmVesselStatus = vm.getString("vesselStatus");
            this.vmControlHint = vm.getString("controlHint");
            this.vmTitleHeadline = vm.getString("titleHeadline");
            this.vmTitleSub = vm.getString("titleSub");
            this.vmEndingTitle = vm.getString("endingTitle");
            this.vmEndingBody = vm.getString("endingBody");
            this.vmTitleOpacity = vm.getNumber("titleOpacity");
            this.vmHudOpacity = vm.getNumber("hudOpacity");
            this.vmEndingOpacity = vm.getNumber("endingOpacity");
            this.vmLensRotation = vm.getNumber("lensRotation");
            this.vmShutterGlow = vm.getNumber("shutterGlow");
        }

        this.syncViewModel();
        return true;
    }

    ensureAudioStarted(): void {
        if (this.audioStarted) {
            let h = this.audioHandle;
            if (h != null && h.failed) {
                // Gracefully stay silent if browser is not cross-origin isolated
                return;
            }
            return;
        }
        this.audioStarted = true;
        let snap = Snapshot.create<AudioParams>(512);
        this.audioSnap = snap;
        this.audioParams.masterGain = 0.78;
        this.audioParams.stormIntensity = this.stormIntensity;
        snap.publish(this.audioParams);
        this.audioHandle = Audio.start<Snapshot<AudioParams>>(
            (): AudioProcessor<Snapshot<AudioParams>> => new StormAudioProcessor(),
            snap,
        );
    }

    publishAudio(): void {
        let snap = this.audioSnap;
        if (snap != null) {
            this.audioParams.stormIntensity = this.stormIntensity;
            this.audioParams.dawnLevel = this.dawnProgress;
            this.audioParams.lampHold = this.shutterPressed ? 1.0 : 0.0;
            snap.publish(this.audioParams);
        }
    }

    triggerShutterAudio(): void {
        this.audioParams.shutterEvent += 1.0;
        this.publishAudio();
    }

    triggerChimeAudio(freq: f64): void {
        this.audioParams.chimeFreq = freq;
        this.audioParams.chimeEvent += 1.0;
        this.publishAudio();
    }

    triggerFoghornAudio(freq: f64): void {
        this.audioParams.foghornFreq = freq;
        this.audioParams.foghornEvent += 1.0;
        this.publishAudio();
    }

    triggerThunderAudio(): void {
        this.audioParams.thunderEvent += 1.0;
        this.publishAudio();
    }

    triggerRescueAudio(): void {
        this.audioParams.rescueEvent += 1.0;
        this.publishAudio();
    }

    spawnRing(nx: f64, ny: f64, isDash: bool, isWarm: bool): void {
        for (let i = 0; i < this.rings.length; i++) {
            let r = this.rings[i];
            if (!r.active) {
                r.active = true;
                r.x = nx;
                r.y = ny;
                r.age = 0.0;
                r.maxAge = isDash ? 2.4 : 1.5;
                r.isDash = isDash;
                r.isWarm = isWarm;
                return;
            }
        }
    }

    startNewGame(): void {
        this.ensureAudioStarted();
        this.savedCount = 0;
        this.lostCount = 0;
        this.dawnProgress = 0.0;
        this.stormIntensity = 0.65;
        this.chapter = 1;
        this.phase = PHASE_PLAYING;
        this.phaseTimer = 0.0;
        this.shutterFlare = 1.0;
        this.triggerShutterAudio();
        this.loadChapter(1);
    }

    loadChapter(ch: i32): void {
        this.chapter = ch;
        this.phase = PHASE_PLAYING;
        this.phaseTimer = 0.0;

        let v0 = this.vessels[0];
        let v1 = this.vessels[1];
        v0.active = false;
        v0.rescued = false;
        v0.lost = false;
        v0.matched = 0;
        v0.dangerTimer = 0.0;
        v0.pulseTimer = 0.6;
        v0.pulseIdx = 0;
        v0.sailAway = 0.0;

        v1.active = false;
        v1.rescued = false;
        v1.lost = false;
        v1.matched = 0;
        v1.dangerTimer = 0.0;
        v1.pulseTimer = 1.4;
        v1.pulseIdx = 0;
        v1.sailAway = 0.0;

        if (ch == 1) {
            this.stormIntensity = 0.58;
            v0.active = true;
            v0.kind = KIND_STEAMER;
            v0.name = "SS ALDERNEY";
            v0.callLine = "CHAPTER I — SS ALDERNEY: 'Boiler failing in the fog... where is the reef?'";
            v0.savedLine = "SS ALDERNEY clears the West Teeth! Her whistle echoes gratefully into the night.";
            v0.x = 0.19;
            v0.startX = 0.19;
            v0.y = 0.51;
            v0.maxDanger = 45.0;
            v0.fogFreq = 110.0;
            v0.patLen = 2;
            v0.pat0 = SYM_DOT;
            v0.pat1 = SYM_DASH;
            this.triggerFoghornAudio(110.0);
        } else if (ch == 2) {
            this.stormIntensity = 0.68;
            v0.active = true;
            v0.kind = KIND_WHALE;
            v0.name = "THE SINGING POD";
            v0.callLine = "CHAPTER II — THE SINGING POD: A mother whale and calf drift toward the East Shoals.";
            v0.savedLine = "The pod dives beneath the golden beam, turning safely for the deep channel.";
            v0.x = 0.78;
            v0.startX = 0.78;
            v0.y = 0.54;
            v0.maxDanger = 42.0;
            v0.fogFreq = 146.8;
            v0.patLen = 3;
            v0.pat0 = SYM_DOT;
            v0.pat1 = SYM_DOT;
            v0.pat2 = SYM_DASH;
            this.triggerFoghornAudio(146.8);
        } else if (ch == 3) {
            this.stormIntensity = 0.82;
            v0.active = true;
            v0.kind = KIND_SKIFF;
            v0.name = "BLACK GULL";
            v0.callLine = "CHAPTER III — THE SMUGGLER'S SKIFF: Running dark in the squall. Flash her course.";
            v0.savedLine = "A single red lantern blinks back from the stern — 'Obliged, Keeper.'";
            v0.x = 0.28;
            v0.startX = 0.28;
            v0.y = 0.47;
            v0.maxDanger = 38.0;
            v0.fogFreq = 123.5;
            v0.patLen = 3;
            v0.pat0 = SYM_DASH;
            v0.pat1 = SYM_DOT;
            v0.pat2 = SYM_DASH;
            this.triggerFoghornAudio(123.5);
        } else if (ch == 4) {
            // SHOWSTOPPER CLIMAX: Dual vessels on opposite reefs!
            this.stormIntensity = 1.0;
            v0.active = true;
            v0.kind = KIND_TRAWLER;
            v0.name = "MV ST. JUDE";
            v0.callLine = "CHAPTER IV — THE SPLIT HORIZON: Two vessels cry out on opposite reefs at once!";
            v0.savedLine = "Both ships find the channel! The hurricane breaks above the headland.";
            v0.x = 0.16;
            v0.startX = 0.16;
            v0.y = 0.50;
            v0.maxDanger = 44.0;
            v0.fogFreq = 98.0;
            v0.patLen = 3;
            v0.pat0 = SYM_DOT;
            v0.pat1 = SYM_DASH;
            v0.pat2 = SYM_DOT;

            v1.active = true;
            v1.kind = KIND_CUTTER;
            v1.name = "RNLI CUTTER";
            v1.callLine = "RNLI CUTTER on the East Reef!";
            v1.savedLine = "RNLI CUTTER clears the rocks!";
            v1.x = 0.84;
            v1.startX = 0.84;
            v1.y = 0.49;
            v1.maxDanger = 44.0;
            v1.fogFreq = 130.8;
            v1.patLen = 2;
            v1.pat0 = SYM_DASH;
            v1.pat1 = SYM_DASH;

            this.lightningFlash = 1.0;
            this.lightningX = 0.52;
            this.triggerThunderAudio();
            this.triggerFoghornAudio(98.0);
        } else {
            // Chapter 5: Dawn Finale!
            this.phase = PHASE_DAWN;
            this.phaseTimer = 0.0;
            this.stormIntensity = 0.15;
            this.triggerRescueAudio();
            this.triggerFoghornAudio(146.83);
        }

        this.syncViewModel();
    }

    getVesselPatternAt(v: Vessel, idx: i32): i32 {
        if (idx == 0) return v.pat0;
        if (idx == 1) return v.pat1;
        if (idx == 2) return v.pat2;
        return v.pat3;
    }

    handleSignalRelease(holdSeconds: f64): void {
        let sym = holdSeconds >= 0.24 ? SYM_DASH : SYM_DOT;
        this.shutterFlare = 1.0;
        this.triggerShutterAudio();
        this.triggerChimeAudio(sym == SYM_DASH ? 392.0 : 587.33);

        if (this.phase != PHASE_PLAYING) return;

        // Check if beam is illuminating an active vessel
        let bestVessel: Vessel? = null;
        let bestIllum: f64 = 0.35;
        for (let i = 0; i < this.vessels.length; i++) {
            let v = this.vessels[i];
            if (v.active && !v.rescued && !v.lost && v.illumination > bestIllum) {
                bestIllum = v.illumination;
                bestVessel = v;
            }
        }

        if (bestVessel != null) {
            let v = bestVessel;
            let expected = this.getVesselPatternAt(v, v.matched);
            this.spawnRing(v.x, v.y, sym == SYM_DASH, true);
            if (sym == expected) {
                v.matched += 1;
                this.feedbackGood = true;
                this.feedbackGlow = 1.0;
                if (v.matched >= v.patLen) {
                    v.rescued = true;
                    this.savedCount += 1;
                    this.triggerRescueAudio();
                    this.triggerFoghornAudio(v.fogFreq * 1.25);
                    this.checkChapterDone();
                } else {
                    this.triggerChimeAudio(sym == SYM_DASH ? 440.0 : 659.25);
                }
            } else {
                // Gentle forgiveness: reset current pattern progress and flash amber warning
                v.matched = 0;
                this.feedbackGood = false;
                this.feedbackGlow = 1.0;
                this.triggerChimeAudio(220.0);
            }
            this.syncViewModel();
        }
    }

    checkChapterDone(): void {
        let allDone = true;
        for (let i = 0; i < this.vessels.length; i++) {
            let v = this.vessels[i];
            if (v.active && !v.rescued && !v.lost) {
                allDone = false;
            }
        }
        if (allDone) {
            this.phase = PHASE_CHAPTER_CLEAR;
            this.phaseTimer = 0.0;
            this.syncViewModel();
        }
    }

    syncViewModel(): void {
        let chTitle = "";
        let caption = "";
        let status = "VESSELS GUIDED: " + this.savedCount.toString() + " / 5";
        let hint = "MOVE / DRAG TO AIM BEAM  •  TAP / SPACE = DOT (•)   HOLD = DASH (━)";

        if (this.phase == PHASE_TITLE) {
            chTitle = "CAPE WRATH LIGHTHOUSE — 02:14 GMT";
            caption = "";
        } else if (this.phase == PHASE_PLAYING) {
            let v0 = this.vessels[0];
            if (this.chapter == 1) chTitle = "CHAPTER I  •  SS ALDERNEY";
            else if (this.chapter == 2) chTitle = "CHAPTER II  •  THE SINGING POD";
            else if (this.chapter == 3) chTitle = "CHAPTER III  •  BLACK GULL";
            else chTitle = "CHAPTER IV  •  THE SPLIT HORIZON";
            caption = v0.callLine;
        } else if (this.phase == PHASE_CHAPTER_CLEAR) {
            let v0 = this.vessels[0];
            chTitle = "SIGNAL RECEIVED";
            caption = v0.rescued ? v0.savedLine : "The reef claimed a hull in the dark... keep the lamp burning.";
        } else {
            chTitle = "CHAPTER V  •  FIRST LIGHT";
            caption = "The gale breaks into molten gold. Click or press Space to keep watch again.";
        }

        let endTitle = "";
        let endBody = "";
        if (this.phase == PHASE_DAWN) {
            if (this.savedCount >= 5) {
                endTitle = "ENDING I — THE BEACON UNBROKEN";
                endBody = "All 5 vessels cleared the reef. At dawn, five foghorns answer across the calm sea.";
            } else if (this.savedCount >= 3) {
                endTitle = "ENDING II — THE QUIET CROSSING";
                endBody = this.savedCount.toString() + " of 5 vessels reached deep water. The survivors dip their flags to the tower.";
            } else {
                endTitle = "ENDING III — THE GHOST WATCH";
                endBody = "The storm was merciless tonight. Only " + this.savedCount.toString() + " vessels saw the lantern through the fog.";
            }
        }

        if (this.vmChapterTitle != null) this.vmChapterTitle!.value = chTitle;
        if (this.vmStoryCaption != null) this.vmStoryCaption!.value = caption;
        if (this.vmVesselStatus != null) this.vmVesselStatus!.value = status;
        if (this.vmControlHint != null) this.vmControlHint!.value = hint;
        if (this.vmTitleHeadline != null) this.vmTitleHeadline!.value = "THE LAST SIGNALMAN";
        if (this.vmTitleSub != null) this.vmTitleSub!.value = "CLICK ANYWHERE OR PRESS SPACE TO IGNITE THE LAMP";
        if (this.vmEndingTitle != null) this.vmEndingTitle!.value = endTitle;
        if (this.vmEndingBody != null) this.vmEndingBody!.value = endBody;
        if (this.vmTitleOpacity != null) this.vmTitleOpacity!.value = this.phase == PHASE_TITLE ? 1.0 : 0.0;
        if (this.vmHudOpacity != null) this.vmHudOpacity!.value = this.phase == PHASE_TITLE ? 0.0 : 1.0;
        if (this.vmEndingOpacity != null) this.vmEndingOpacity!.value = this.phase == PHASE_DAWN ? 1.0 : 0.0;
    }

    override resize(width: f64, height: f64, scale: f64): void {
        if (width > 0.0) this.width = width;
        if (height > 0.0) this.height = height;
    }

    aimAtPoint(px: f64, py: f64): void {
        let lx = this.width * 0.5;
        let ly = this.height * 0.74;
        let dx = px - lx;
        let dy = Math.min(py - ly, -25.0);
        let a = Math.atan2(dy, dx);
        this.targetBeamAngle = clamp(a, -2.85, -0.29);
    }

    isInShutterButton(px: f64, py: f64): bool {
        let bx = this.width * 0.88;
        let by = this.height * 0.84;
        let dx = px - bx;
        let dy = py - by;
        return (dx * dx + dy * dy) <= (58.0 * 58.0);
    }

    override pointerDown(event: PointerEvent): void {
        let px = <f64>event.position.x;
        let py = <f64>event.position.y;
        this.pointerDownPos = event.position;
        this.pointerMovedDist = 0.0;

        if (this.phase == PHASE_TITLE) {
            this.startNewGame();
            event.hit();
            return;
        }
        if (this.phase == PHASE_DAWN && this.phaseTimer > 1.8) {
            this.startNewGame();
            event.hit();
            return;
        }

        this.ensureAudioStarted();
        if (this.isInShutterButton(px, py)) {
            this.isDraggingShutterBtn = true;
            this.shutterPressed = true;
            this.shutterHoldTime = 0.0;
            this.triggerShutterAudio();
        } else {
            this.isDraggingShutterBtn = false;
            this.aimAtPoint(px, py);
            this.shutterPressed = true;
            this.shutterHoldTime = 0.0;
            this.triggerShutterAudio();
        }
        event.hit();
    }

    override pointerMove(event: PointerEvent): void {
        let px = <f64>event.position.x;
        let py = <f64>event.position.y;
        let dx = px - <f64>this.pointerDownPos.x;
        let dy = py - <f64>this.pointerDownPos.y;
        this.pointerMovedDist = Math.sqrt(dx * dx + dy * dy);

        if (!this.isDraggingShutterBtn && this.phase != PHASE_TITLE) {
            this.aimAtPoint(px, py);
        }
        event.hit();
    }

    override pointerUp(event: PointerEvent): void {
        if (this.shutterPressed) {
            this.shutterPressed = false;
            // If user dragged far on the ocean (touch aiming), don't fire an accidental signal
            if (this.isDraggingShutterBtn || this.pointerMovedDist < 28.0) {
                this.handleSignalRelease(this.shutterHoldTime);
            }
            this.shutterHoldTime = 0.0;
            this.isDraggingShutterBtn = false;
        }
        event.hit();
    }

    override keyboardEvent(event: KeyboardEvent): bool {
        let down = event.phase == "down";
        let up = event.phase == "up";
        let k = <i32>event.key;

        // Space (32) or Enter (13 / 257)
        if (k == 32 || k == 13 || k == 257) {
            if (down) {
                if (this.phase == PHASE_TITLE) {
                    this.startNewGame();
                    return true;
                }
                if (this.phase == PHASE_DAWN && this.phaseTimer > 1.8) {
                    this.startNewGame();
                    return true;
                }
                if (!this.shutterPressed) {
                    this.ensureAudioStarted();
                    this.shutterPressed = true;
                    this.shutterHoldTime = 0.0;
                    this.triggerShutterAudio();
                }
            } else if (up && this.shutterPressed) {
                this.shutterPressed = false;
                this.handleSignalRelease(this.shutterHoldTime);
                this.shutterHoldTime = 0.0;
            }
            return true;
        }

        // Left / A (263 / 37 / 65 / 97)
        if (k == 263 || k == 37 || k == 65 || k == 97) {
            if (down) this.keyLeft = true;
            if (up) this.keyLeft = false;
            return true;
        }
        // Right / D (262 / 39 / 68 / 100)
        if (k == 262 || k == 39 || k == 68 || k == 100) {
            if (down) this.keyRight = true;
            if (up) this.keyRight = false;
            return true;
        }
        return false;
    }

    override advance(seconds: f64): bool {
        let dt = clamp(seconds, 0.0, 0.05);
        this.elapsed += dt;
        this.phaseTimer += dt;

        // Title screen: gentle sweeping beam showcase
        if (this.phase == PHASE_TITLE) {
            this.targetBeamAngle = -1.5707963 + Math.sin(this.elapsed * 0.55) * 0.92;
        } else {
            if (this.keyLeft) this.targetBeamAngle = clamp(this.targetBeamAngle - dt * 1.45, -2.85, -0.29);
            if (this.keyRight) this.targetBeamAngle = clamp(this.targetBeamAngle + dt * 1.45, -2.85, -0.29);
        }

        // Spring-damped mechanical Fresnel rotation
        let angleDiff = this.targetBeamAngle - this.beamAngle;
        this.beamVel += angleDiff * 52.0 * dt;
        this.beamVel *= Math.exp(-9.5 * dt);
        this.beamAngle += this.beamVel * dt;

        if (this.shutterPressed) {
            this.shutterHoldTime += dt;
        }
        this.shutterFlare = Math.max(0.0, this.shutterFlare - dt * 2.4);
        this.feedbackGlow = Math.max(0.0, this.feedbackGlow - dt * 2.2);

        // Lightning & storm dynamics
        this.lightningFlash = Math.max(0.0, this.lightningFlash - dt * 3.2);
        if (this.phase != PHASE_DAWN) {
            this.lightningTimer -= dt;
            if (this.lightningTimer <= 0.0) {
                this.lightningTimer = this.stormIntensity > 0.85 ? 5.5 : 10.5;
                this.lightningFlash = 0.85;
                this.lightningX = 0.18 + ((Math.sin(this.elapsed * 7.3) * 0.5 + 0.5) * 0.64);
                if (this.audioStarted) this.triggerThunderAudio();
            }
        }

        // Update rain
        let windX = 0.16 * this.stormIntensity;
        for (let i = 0; i < this.rain.length; i++) {
            let r = this.rain[i];
            r.y += dt * r.speed * (0.85 + 0.55 * this.stormIntensity);
            r.x -= dt * windX * r.speed;
            if (r.y > 1.05) {
                r.y -= 1.1;
                r.x = (r.x + 1.37) % 1.0;
            }
            if (r.x < -0.05) r.x += 1.1;
        }

        // Update acoustic rings
        for (let i = 0; i < this.rings.length; i++) {
            let ring = this.rings[i];
            if (ring.active) {
                ring.age += dt;
                if (ring.age >= ring.maxAge) ring.active = false;
            }
        }

        // Update vessels & illumination
        let lx = this.width * 0.5;
        let ly = this.height * 0.74;
        let beamHalfAngle = 0.21;

        for (let i = 0; i < this.vessels.length; i++) {
            let v = this.vessels[i];
            if (!v.active) continue;

            let vx = v.x * this.width;
            let vy = v.y * this.height;
            let va = Math.atan2(vy - ly, vx - lx);
            let adiff = Math.abs(va - this.beamAngle);
            let rawIllum = clamp(1.0 - (adiff / beamHalfAngle), 0.0, 1.0);
            let targetIllum = rawIllum * rawIllum;
            v.illumination = lerp(v.illumination, targetIllum, clamp(dt * 12.0, 0.0, 1.0));

            if (this.phase == PHASE_PLAYING && !v.rescued && !v.lost) {
                v.dangerTimer += dt;
                // Slowly drift slightly closer to the reef edge
                let driftDir = v.startX < 0.5 ? 1.0 : -1.0;
                v.x = clamp(v.startX + driftDir * (v.dangerTimer / v.maxDanger) * 0.08, 0.10, 0.90);

                // Emit diegetic acoustic signal rings showing its requested pattern!
                v.pulseTimer -= dt;
                if (v.pulseTimer <= 0.0) {
                    let sym = this.getVesselPatternAt(v, v.pulseIdx);
                    this.spawnRing(v.x, v.y, sym == SYM_DASH, false);
                    if (v.pulseIdx == 0 && this.audioStarted) {
                        this.triggerFoghornAudio(v.fogFreq);
                    }
                    v.pulseIdx += 1;
                    if (v.pulseIdx >= v.patLen) {
                        v.pulseIdx = 0;
                        v.pulseTimer = 2.4;
                    } else {
                        v.pulseTimer = sym == SYM_DASH ? 0.85 : 0.55;
                    }
                }

                if (v.dangerTimer >= v.maxDanger) {
                    v.lost = true;
                    this.lostCount += 1;
                    this.triggerThunderAudio();
                    this.checkChapterDone();
                }
            } else if (v.rescued) {
                v.sailAway += dt;
                let dir = v.startX < 0.5 ? -1.0 : 1.0;
                v.x += dir * dt * 0.045;
            }
        }

        // Chapter clear transition
        if (this.phase == PHASE_CHAPTER_CLEAR && this.phaseTimer >= 2.8) {
            this.loadChapter(this.chapter + 1);
        }

        // Dawn transition
        if (this.phase == PHASE_DAWN) {
            this.dawnProgress = clamp(this.dawnProgress + dt * 0.22, 0.0, 1.0);
            this.stormIntensity = lerp(0.55, 0.08, this.dawnProgress);
            this.targetBeamAngle = -1.5707963 + Math.sin(this.elapsed * 0.35) * 0.45;
        }

        // Drive RML Editor-refinable nodes
        if (this.vmLensRotation != null) {
            this.vmLensRotation!.value = this.beamAngle + 1.5707963;
        }
        if (this.vmShutterGlow != null) {
            this.vmShutterGlow!.value = this.shutterPressed ? 1.0 : (0.35 + this.shutterFlare * 0.65);
        }

        if (this.audioStarted) {
            this.publishAudio();
        }
        return true;
    }

    // Pool allocator: every shape in a frame gets its own Path & Paint
    nextSlot(): DrawSlot {
        if (this.poolIdx >= this.pool.length) {
            this.pool.push(new DrawSlot());
        }
        let s = this.pool[this.poolIdx];
        this.poolIdx += 1;
        s.path.reset();
        s.paint.style = PaintStyle.fill;
        s.paint.feather = 0.0;
        s.paint.blendMode = BlendMode.srcOver;
        s.paint.thickness = 1.0;
        return s;
    }

    drawRect(renderer: Renderer, x: f64, y: f64, w: f64, h: f64, color: Color, feather: f32 = 0.0, blend: BlendMode = BlendMode.srcOver): void {
        let s = this.nextSlot();
        s.path.moveTo(Vector.xy(<f32>x, <f32>y));
        s.path.lineTo(Vector.xy(<f32>(x + w), <f32>y));
        s.path.lineTo(Vector.xy(<f32>(x + w), <f32>(y + h)));
        s.path.lineTo(Vector.xy(<f32>x, <f32>(y + h)));
        s.path.close();
        s.paint.color = color;
        s.paint.feather = feather;
        s.paint.blendMode = blend;
        renderer.drawPath(s.path, s.paint);
    }

    drawCircle(renderer: Renderer, cx: f64, cy: f64, r: f64, color: Color, stroke: bool = false, thick: f32 = 2.0, feather: f32 = 0.0, blend: BlendMode = BlendMode.srcOver): void {
        let s = this.nextSlot();
        let segs = 24;
        for (let i = 0; i < segs; i++) {
            let a = (6.283185307179586 * <f64>i) / <f64>segs;
            let px = <f32>(cx + Math.cos(a) * r);
            let py = <f32>(cy + Math.sin(a) * r);
            if (i == 0) s.path.moveTo(Vector.xy(px, py));
            else s.path.lineTo(Vector.xy(px, py));
        }
        s.path.close();
        s.paint.color = color;
        s.paint.style = stroke ? PaintStyle.stroke : PaintStyle.fill;
        s.paint.thickness = thick;
        s.paint.feather = feather;
        s.paint.blendMode = blend;
        renderer.drawPath(s.path, s.paint);
    }

    drawVesselSilhouette(renderer: Renderer, v: Vessel, dawn: f64): void {
        let w = this.width;
        let h = this.height;
        let vx = v.x * w;
        let bob = Math.sin(this.elapsed * 2.4 + v.startX * 12.0) * 4.5;
        let vy = v.y * h + bob;
        let vis = clamp(0.14 + v.illumination * 0.86 + this.lightningFlash * 0.65 + dawn * 0.85, 0.0, 1.0);

        // Rim-lit hull color when struck by golden beam
        let hullCol = lerpColor(12, 20, 32, 28, 38, 52, vis, 245.0 * clamp(vis + 0.15, 0.0, 1.0));
        let rimCol = lerpColor(80, 110, 140, 255, 212, 128, v.illumination, (v.illumination * 220.0 + dawn * 120.0));

        if (v.kind == KIND_WHALE) {
            // Mother whale & calf silhouettes
            let s = this.nextSlot();
            s.path.moveTo(Vector.xy(<f32>(vx - 46), <f32>(vy + 8)));
            s.path.cubicTo(
                Vector.xy(<f32>(vx - 26), <f32>(vy - 18)),
                Vector.xy(<f32>(vx + 14), <f32>(vy - 16)),
                Vector.xy(<f32>(vx + 36), <f32>(vy + 4)),
            );
            s.path.lineTo(Vector.xy(<f32>(vx + 52), <f32>(vy - 10)));
            s.path.lineTo(Vector.xy(<f32>(vx + 46), <f32>(vy + 10)));
            s.path.close();
            s.paint.color = hullCol;
            renderer.drawPath(s.path, s.paint);

            // Calf
            let c = this.nextSlot();
            c.path.moveTo(Vector.xy(<f32>(vx - 72), <f32>(vy + 14)));
            c.path.cubicTo(
                Vector.xy(<f32>(vx - 62), <f32>(vy + 1)),
                Vector.xy(<f32>(vx - 44), <f32>(vy + 2)),
                Vector.xy(<f32>(vx - 34), <f32>(vy + 14)),
            );
            c.path.close();
            c.paint.color = hullCol;
            renderer.drawPath(c.path, c.paint);

            // Misty spout
            if (Math.sin(this.elapsed * 2.2) > 0.25) {
                this.drawCircle(renderer, vx - 12, vy - 26, 9.0, Color.rgba(190, 230, 255, <i32>(110.0 * vis)), false, 1.0, 8.0, BlendMode.screen);
            }
        } else {
            // Hull
            let hullW = v.kind == KIND_STEAMER ? 58.0 : (v.kind == KIND_SKIFF ? 38.0 : 48.0);
            let s = this.nextSlot();
            s.path.moveTo(Vector.xy(<f32>(vx - hullW), <f32>(vy - 2)));
            s.path.lineTo(Vector.xy(<f32>(vx + hullW), <f32>(vy - 5)));
            s.path.lineTo(Vector.xy(<f32>(vx + hullW * 0.78), <f32>(vy + 14)));
            s.path.lineTo(Vector.xy(<f32>(vx - hullW * 0.82), <f32>(vy + 14)));
            s.path.close();
            s.paint.color = hullCol;
            renderer.drawPath(s.path, s.paint);

            // Golden rim highlight along deck when illuminated
            if (v.illumination > 0.1 || dawn > 0.2) {
                let rim = this.nextSlot();
                rim.path.moveTo(Vector.xy(<f32>(vx - hullW), <f32>(vy - 2)));
                rim.path.lineTo(Vector.xy(<f32>(vx + hullW), <f32>(vy - 5)));
                rim.paint.style = PaintStyle.stroke;
                rim.paint.thickness = 2.5;
                rim.paint.color = rimCol;
                renderer.drawPath(rim.path, rim.paint);
            }

            // Cabin & Funnel / Mast
            this.drawRect(renderer, vx - 18, vy - 18, 34, 15, hullCol);
            if (v.kind == KIND_STEAMER || v.kind == KIND_TRAWLER || v.kind == KIND_CUTTER) {
                this.drawRect(renderer, vx - 6, vy - 36, 10, 20, hullCol);
                if (v.kind == KIND_STEAMER) {
                    this.drawRect(renderer, vx + 10, vy - 32, 9, 16, hullCol);
                }
            } else {
                // Schooner mast & sail silhouette
                let m = this.nextSlot();
                m.path.moveTo(Vector.xy(<f32>vx, <f32>(vy - 5)));
                m.path.lineTo(Vector.xy(<f32>vx, <f32>(vy - 48)));
                m.path.lineTo(Vector.xy(<f32>(vx + 22), <f32>(vy - 12)));
                m.path.close();
                m.paint.color = hullCol;
                renderer.drawPath(m.path, m.paint);
            }

            // Warm porthole / masthead lantern
            let lampAlpha = <i32>clamp(140.0 + vis * 115.0, 0.0, 255.0);
            this.drawCircle(renderer, vx - 8, vy - 10, 2.6, Color.rgba(255, 206, 112, lampAlpha));
            this.drawCircle(renderer, vx + 4, vy - 10, 2.6, Color.rgba(255, 206, 112, lampAlpha));
            this.drawCircle(renderer, vx, vy - 40, 3.5, v.rescued ? Color.rgba(110, 245, 190, 240) : Color.rgba(255, 170, 90, lampAlpha), false, 1.0, 4.0, BlendMode.additive);
        }

        // Diegetic signal pattern pips floating above the vessel when active & illuminated (or calling)
        if (this.phase == PHASE_PLAYING && !v.rescued && !v.lost) {
            let pipVis = clamp(0.32 + v.illumination * 0.68, 0.0, 1.0);
            let pipY = vy - 62.0;
            let totalW = (<f64>v.patLen - 1.0) * 28.0;
            let startX = vx - totalW * 0.5;
            for (let i = 0; i < v.patLen; i++) {
                let sym = this.getVesselPatternAt(v, i);
                let px = startX + <f64>i * 28.0;
                let done = i < v.matched;
                let nextUp = i == v.matched;
                let col = done
                    ? Color.rgba(120, 245, 185, 245)
                    : (nextUp ? Color.rgba(255, 214, 115, <i32>(245.0 * pipVis)) : Color.rgba(170, 200, 230, <i32>(165.0 * pipVis)));
                if (sym == SYM_DOT) {
                    this.drawCircle(renderer, px, pipY, nextUp ? 6.0 : 5.0, col);
                } else {
                    this.drawRect(renderer, px - 10.0, pipY - 3.5, 20.0, 7.0, col);
                }
            }

            // Subtle urgency bar beneath pips
            let remain = clamp(1.0 - (v.dangerTimer / v.maxDanger), 0.0, 1.0);
            let barW = 54.0;
            this.drawRect(renderer, vx - barW * 0.5, pipY + 12.0, barW, 3.0, Color.rgba(255, 255, 255, 45));
            let urgCol = remain < 0.3 ? Color.rgba(255, 95, 85, 220) : Color.rgba(245, 198, 108, 190);
            this.drawRect(renderer, vx - barW * 0.5, pipY + 12.0, barW * remain, 3.0, urgCol);
        }
    }

    override draw(renderer: Renderer): void {
        this.poolIdx = 0;
        let w = this.width;
        let h = this.height;
        let horizonY = h * 0.54;
        let dawn = this.dawnProgress;
        let flash = this.lightningFlash;

        // 1. Silky-Smooth Atmospheric Sky Gradient (Storm Indigo -> Lightning -> Molten Amber Dawn)
        let skyTop = lerpColor(6 + flash * 90, 12 + flash * 100, 26 + flash * 120, 26, 36, 68, dawn);
        let skyMid = lerpColor(14 + flash * 100, 26 + flash * 110, 48 + flash * 125, 138, 76, 72, dawn);
        let skyHor = lerpColor(22 + flash * 110, 44 + flash * 115, 72 + flash * 120, 245, 174, 92, dawn);
        let skySlot = this.nextSlot();
        skySlot.path.moveTo(Vector.xy(0, 0));
        skySlot.path.lineTo(Vector.xy(<f32>w, 0));
        skySlot.path.lineTo(Vector.xy(<f32>w, <f32>(horizonY + 4)));
        skySlot.path.lineTo(Vector.xy(0, <f32>(horizonY + 4)));
        skySlot.path.close();
        skySlot.paint.gradient = Gradient.linear(
            Vector.xy(0, 0),
            Vector.xy(0, <f32>horizonY),
            [
                GradientStop(0.0, skyTop),
                GradientStop(0.58, skyMid),
                GradientStop(1.0, skyHor),
            ],
        );
        renderer.drawPath(skySlot.path, skySlot.paint);

        // Veiled Storm Moon (fades out at dawn) or Rising Golden Sun (at dawn)
        if (dawn < 0.85) {
            let mAlpha = <i32>((1.0 - dawn) * 160.0);
            this.drawCircle(renderer, w * 0.78, h * 0.17, 74.0, Color.rgba(140, 180, 220, mAlpha / 5));
            this.drawCircle(renderer, w * 0.78, h * 0.17, 36.0, Color.rgba(180, 212, 240, mAlpha / 3));
            this.drawCircle(renderer, w * 0.78, h * 0.17, 17.0, Color.rgba(232, 242, 255, mAlpha));
        }
        if (dawn > 0.05) {
            let sunY = lerp(horizonY + 30.0, horizonY - 46.0, dawn);
            this.drawCircle(renderer, w * 0.5, sunY, 150.0, Color.rgba(255, 188, 92, <i32>(dawn * 65.0)));
            this.drawCircle(renderer, w * 0.5, sunY, 82.0, Color.rgba(255, 212, 128, <i32>(dawn * 115.0)));
            this.drawCircle(renderer, w * 0.5, sunY, 38.0, Color.rgba(255, 242, 198, <i32>(dawn * 235.0)));
        }

        // Layered Drifting Storm Clouds
        for (let i = 0; i < 6; i++) {
            let cx = ((<f64>i * 0.21 + this.elapsed * (0.007 + <f64>i * 0.0018)) % 1.35 - 0.18) * w;
            let cy = h * (0.11 + <f64>(i % 3) * 0.09);
            let cAlpha = <i32>clamp((1.0 - dawn * 0.65) * 68.0, 12.0, 80.0);
            this.drawCircle(renderer, cx, cy, 115.0 + <f64>(i * 14), Color.rgba(10, 18, 34, cAlpha));
            this.drawCircle(renderer, cx + 65.0, cy + 12.0, 88.0 + <f64>(i * 10), Color.rgba(12, 22, 38, cAlpha));
        }

        // Lightning bolt
        if (flash > 0.18) {
            let lxBolt = this.lightningX * w;
            let bolt = this.nextSlot();
            bolt.path.moveTo(Vector.xy(<f32>lxBolt, 0));
            bolt.path.lineTo(Vector.xy(<f32>(lxBolt - 22), <f32>(horizonY * 0.34)));
            bolt.path.lineTo(Vector.xy(<f32>(lxBolt + 16), <f32>(horizonY * 0.62)));
            bolt.path.lineTo(Vector.xy(<f32>(lxBolt - 10), <f32>horizonY));
            bolt.paint.style = PaintStyle.stroke;
            bolt.paint.thickness = 3.5;
            bolt.paint.color = Color.rgba(225, 242, 255, <i32>(flash * 245.0));
            renderer.drawPath(bolt.path, bolt.paint);
        }

        // 2. Smooth Ocean Gradient
        let seaTop = lerpColor(14, 30, 52, 138, 102, 82, dawn);
        let seaBot = lerpColor(4, 9, 18, 18, 28, 46, dawn);
        let seaSlot = this.nextSlot();
        seaSlot.path.moveTo(Vector.xy(0, <f32>horizonY));
        seaSlot.path.lineTo(Vector.xy(<f32>w, <f32>horizonY));
        seaSlot.path.lineTo(Vector.xy(<f32>w, <f32>h));
        seaSlot.path.lineTo(Vector.xy(0, <f32>h));
        seaSlot.path.close();
        seaSlot.paint.gradient = Gradient.linear(
            Vector.xy(0, <f32>horizonY),
            Vector.xy(0, <f32>h),
            [
                GradientStop(0.0, seaTop),
                GradientStop(1.0, seaBot),
            ],
        );
        renderer.drawPath(seaSlot.path, seaSlot.paint);

        // Horizon mist shimmer line
        this.drawRect(renderer, 0, horizonY - 2, w, 5, lerpColor(85, 135, 175, 255, 214, 145, dawn, 58.0));

        // 3. Sweeping Volumetric Fresnel Lighthouse Beam (Layered Gradient Cones — crisp on all renderers!)
        let lx = w * 0.5;
        let ly = h * 0.72;
        let beamLen = Math.max(w, h) * 0.96;
        let shutterBoost = this.shutterPressed ? 1.42 : (1.0 + this.shutterFlare * 0.55);
        let bxEnd = lx + Math.cos(this.beamAngle) * beamLen;
        let byEnd = ly + Math.sin(this.beamAngle) * beamLen;

        // Outer wide atmospheric gold scatter
        let spread1 = this.shutterPressed ? 0.25 : 0.21;
        let b1 = this.nextSlot();
        b1.path.moveTo(Vector.xy(<f32>lx, <f32>ly));
        b1.path.lineTo(Vector.xy(<f32>(lx + Math.cos(this.beamAngle - spread1) * beamLen), <f32>(ly + Math.sin(this.beamAngle - spread1) * beamLen)));
        b1.path.lineTo(Vector.xy(<f32>(lx + Math.cos(this.beamAngle + spread1) * beamLen), <f32>(ly + Math.sin(this.beamAngle + spread1) * beamLen)));
        b1.path.close();
        b1.paint.gradient = Gradient.linear(
            Vector.xy(<f32>lx, <f32>ly),
            Vector.xy(<f32>bxEnd, <f32>byEnd),
            [
                GradientStop(0.0, Color.rgba(255, 218, 130, <i32>clamp(115.0 * shutterBoost, 0.0, 200.0))),
                GradientStop(0.45, Color.rgba(255, 202, 108, <i32>clamp(46.0 * shutterBoost, 0.0, 110.0))),
                GradientStop(1.0, Color.rgba(255, 190, 95, 0)),
            ],
        );
        renderer.drawPath(b1.path, b1.paint);

        // Mid incandescent beam cone
        let spread2 = this.shutterPressed ? 0.115 : 0.095;
        let b2 = this.nextSlot();
        b2.path.moveTo(Vector.xy(<f32>lx, <f32>ly));
        b2.path.lineTo(Vector.xy(<f32>(lx + Math.cos(this.beamAngle - spread2) * beamLen), <f32>(ly + Math.sin(this.beamAngle - spread2) * beamLen)));
        b2.path.lineTo(Vector.xy(<f32>(lx + Math.cos(this.beamAngle + spread2) * beamLen), <f32>(ly + Math.sin(this.beamAngle + spread2) * beamLen)));
        b2.path.close();
        b2.paint.gradient = Gradient.linear(
            Vector.xy(<f32>lx, <f32>ly),
            Vector.xy(<f32>bxEnd, <f32>byEnd),
            [
                GradientStop(0.0, Color.rgba(255, 240, 185, <i32>clamp(165.0 * shutterBoost, 0.0, 235.0))),
                GradientStop(0.55, Color.rgba(255, 220, 135, <i32>clamp(72.0 * shutterBoost, 0.0, 145.0))),
                GradientStop(1.0, Color.rgba(255, 205, 115, 0)),
            ],
        );
        renderer.drawPath(b2.path, b2.paint);

        // Razor incandescent Fresnel core
        let b3 = this.nextSlot();
        b3.path.moveTo(Vector.xy(<f32>lx, <f32>ly));
        b3.path.lineTo(Vector.xy(<f32>(lx + Math.cos(this.beamAngle - 0.028) * beamLen * 0.85), <f32>(ly + Math.sin(this.beamAngle - 0.028) * beamLen * 0.85)));
        b3.path.lineTo(Vector.xy(<f32>(lx + Math.cos(this.beamAngle + 0.028) * beamLen * 0.85), <f32>(ly + Math.sin(this.beamAngle + 0.028) * beamLen * 0.85)));
        b3.path.close();
        b3.paint.gradient = Gradient.linear(
            Vector.xy(<f32>lx, <f32>ly),
            Vector.xy(<f32>bxEnd, <f32>byEnd),
            [
                GradientStop(0.0, Color.rgba(255, 252, 230, <i32>clamp(215.0 * shutterBoost, 0.0, 255.0))),
                GradientStop(0.5, Color.rgba(255, 236, 170, <i32>clamp(85.0 * shutterBoost, 0.0, 150.0))),
                GradientStop(1.0, Color.rgba(255, 225, 145, 0)),
            ],
        );
        renderer.drawPath(b3.path, b3.paint);

        // Jagged Reef Teeth Silhouettes (West & East reefs)
        let reefCol = Color.rgba(10, 15, 24, 245);
        let westReef = this.nextSlot();
        westReef.path.moveTo(Vector.xy(<f32>(w * 0.01), <f32>(h * 0.65)));
        westReef.path.lineTo(Vector.xy(<f32>(w * 0.055), <f32>(h * 0.54)));
        westReef.path.lineTo(Vector.xy(<f32>(w * 0.09), <f32>(h * 0.60)));
        westReef.path.lineTo(Vector.xy(<f32>(w * 0.13), <f32>(h * 0.55)));
        westReef.path.lineTo(Vector.xy(<f32>(w * 0.175), <f32>(h * 0.65)));
        westReef.path.close();
        westReef.paint.color = reefCol;
        renderer.drawPath(westReef.path, westReef.paint);

        let eastReef = this.nextSlot();
        eastReef.path.moveTo(Vector.xy(<f32>(w * 0.825), <f32>(h * 0.65)));
        eastReef.path.lineTo(Vector.xy(<f32>(w * 0.875), <f32>(h * 0.55)));
        eastReef.path.lineTo(Vector.xy(<f32>(w * 0.915), <f32>(h * 0.59)));
        eastReef.path.lineTo(Vector.xy(<f32>(w * 0.955), <f32>(h * 0.53)));
        eastReef.path.lineTo(Vector.xy(<f32>(w * 0.995), <f32>(h * 0.65)));
        eastReef.path.close();
        eastReef.paint.color = reefCol;
        renderer.drawPath(eastReef.path, eastReef.paint);

        // 4. Vessels (Title showcase vessel, Active chapter vessels, or Dawn fleet!)
        if (this.phase == PHASE_TITLE) {
            // Showcase vessel on title screen so the opening frame immediately tells the story!
            let tv = new Vessel();
            tv.kind = KIND_STEAMER;
            tv.x = 0.24;
            tv.y = 0.53;
            tv.illumination = 0.85;
            this.drawVesselSilhouette(renderer, tv, 0.0);
            // Subtle calling ring around title vessel
            let rp = (this.elapsed * 0.45) % 1.0;
            this.drawCircle(renderer, tv.x * w, tv.y * h, 26.0 + rp * 70.0, Color.rgba(130, 224, 255, <i32>((1.0 - rp) * 160.0)), true, 2.5);
            this.drawCircle(renderer, tv.x * w, tv.y * h, 52.0 + rp * 45.0, Color.rgba(255, 212, 128, <i32>((1.0 - rp) * 90.0)), true, 1.5);
        } else if (this.phase == PHASE_DAWN) {
            let count = Math.max(1, this.savedCount);
            for (let i = 0; i < count; i++) {
                let dv = new Vessel();
                dv.kind = i % 5;
                dv.x = ((0.15 + <f64>i * 0.18 + this.elapsed * 0.015) % 0.82) + 0.09;
                dv.y = 0.52 + <f64>(i % 2) * 0.03;
                dv.illumination = 0.9;
                dv.rescued = true;
                this.drawVesselSilhouette(renderer, dv, dawn);
            }
        } else {
            for (let i = 0; i < this.vessels.length; i++) {
                let v = this.vessels[i];
                if (v.active && !v.lost) {
                    this.drawVesselSilhouette(renderer, v, dawn);
                }
            }
        }

        // 5. Diegetic Acoustic Signal Rings
        for (let i = 0; i < this.rings.length; i++) {
            let ring = this.rings[i];
            if (!ring.active) continue;
            let p = ring.age / ring.maxAge;
            let radius = 16.0 + p * (ring.isDash ? 118.0 : 70.0);
            let alpha = <i32>((1.0 - p) * (1.0 - p) * 225.0);
            let col = ring.isWarm
                ? Color.rgba(255, 216, 120, alpha)
                : (ring.isDash ? Color.rgba(128, 226, 255, alpha) : Color.rgba(185, 240, 255, alpha));
            this.drawCircle(renderer, ring.x * w, ring.y * h, radius, col, true, ring.isDash ? 3.5 : 2.0);
        }

        // 6. Animated Foreground Ocean Waves + Subtle Foam Crest Highlights
        for (let row = 0; row < 3; row++) {
            let wy = h * (0.64 + <f64>row * 0.11);
            let waveSlot = this.nextSlot();
            waveSlot.path.moveTo(Vector.xy(0, <f32>(h + 10)));
            waveSlot.path.lineTo(Vector.xy(0, <f32>wy));
            let steps = 16;
            for (let k = 0; k <= steps; k++) {
                let wx = (<f64>k / <f64>steps) * w;
                let amp = (6.5 + <f64>row * 3.5) * (0.4 + 0.6 * this.stormIntensity);
                let dy = Math.sin(<f64>k * 0.9 + this.elapsed * (1.8 + <f64>row * 0.5) + <f64>row * 2.1) * amp;
                waveSlot.path.lineTo(Vector.xy(<f32>wx, <f32>(wy + dy)));
            }
            waveSlot.path.lineTo(Vector.xy(<f32>w, <f32>(h + 10)));
            waveSlot.path.close();
            let alpha = 165 + row * 30;
            waveSlot.paint.color = lerpColor(7, 17, 32, 24, 38, 56, dawn, <f64>alpha);
            renderer.drawPath(waveSlot.path, waveSlot.paint);

            // Foam crest stroke
            let foam = this.nextSlot();
            for (let k = 0; k <= steps; k++) {
                let wx = (<f64>k / <f64>steps) * w;
                let amp = (6.5 + <f64>row * 3.5) * (0.4 + 0.6 * this.stormIntensity);
                let dy = Math.sin(<f64>k * 0.9 + this.elapsed * (1.8 + <f64>row * 0.5) + <f64>row * 2.1) * amp;
                if (k == 0) foam.path.moveTo(Vector.xy(<f32>wx, <f32>(wy + dy)));
                else foam.path.lineTo(Vector.xy(<f32>wx, <f32>(wy + dy)));
            }
            foam.paint.style = PaintStyle.stroke;
            foam.paint.thickness = 1.6;
            foam.paint.color = lerpColor(135, 185, 220, 255, 218, 155, dawn, 52.0);
            renderer.drawPath(foam.path, foam.paint);
        }

        // 7. Victorian Sea-Stack Headland & Lighthouse Tower (Bottom Center)
        let cliff = this.nextSlot();
        cliff.path.moveTo(Vector.xy(<f32>(lx - 155), <f32>h));
        cliff.path.lineTo(Vector.xy(<f32>(lx - 96), <f32>(h * 0.89)));
        cliff.path.lineTo(Vector.xy(<f32>(lx - 42), <f32>(h * 0.855)));
        cliff.path.lineTo(Vector.xy(<f32>(lx + 44), <f32>(h * 0.855)));
        cliff.path.lineTo(Vector.xy(<f32>(lx + 104), <f32>(h * 0.90)));
        cliff.path.lineTo(Vector.xy(<f32>(lx + 165), <f32>h));
        cliff.path.close();
        cliff.paint.color = Color.rgb(11, 15, 24);
        renderer.drawPath(cliff.path, cliff.paint);

        // Lighthouse tapered masonry tower + classic subtle crimson band
        let tower = this.nextSlot();
        tower.path.moveTo(Vector.xy(<f32>(lx - 29), <f32>(h * 0.875)));
        tower.path.lineTo(Vector.xy(<f32>(lx - 17), <f32>(ly + 14)));
        tower.path.lineTo(Vector.xy(<f32>(lx + 17), <f32>(ly + 14)));
        tower.path.lineTo(Vector.xy(<f32>(lx + 29), <f32>(h * 0.875)));
        tower.path.close();
        tower.paint.color = Color.rgb(28, 35, 48);
        renderer.drawPath(tower.path, tower.paint);

        // Masonry warm highlight strip on tower
        let band = this.nextSlot();
        band.path.moveTo(Vector.xy(<f32>(lx - 24), <f32>(h * 0.825)));
        band.path.lineTo(Vector.xy(<f32>(lx - 21), <f32>(h * 0.785)));
        band.path.lineTo(Vector.xy(<f32>(lx + 21), <f32>(h * 0.785)));
        band.path.lineTo(Vector.xy(<f32>(lx + 24), <f32>(h * 0.825)));
        band.path.close();
        band.paint.color = Color.rgb(112, 42, 46);
        renderer.drawPath(band.path, band.paint);

        // Warm keeper's window slits in tower
        this.drawRect(renderer, lx - 3, h * 0.80, 6, 10, Color.rgba(255, 206, 118, 220));
        this.drawRect(renderer, lx - 3, h * 0.84, 6, 8, Color.rgba(255, 192, 102, 180));

        // Gallery Deck, Lantern Room & Cupola Dome
        this.drawRect(renderer, lx - 25, ly + 10, 50, 6, Color.rgb(42, 52, 68));
        this.drawRect(renderer, lx - 15, ly - 15, 30, 25, Color.rgba(255, 228, 152, 240));
        // Mullion bars on lantern glass
        this.drawRect(renderer, lx - 6, ly - 15, 2, 25, Color.rgb(34, 42, 56));
        this.drawRect(renderer, lx + 4, ly - 15, 2, 25, Color.rgb(34, 42, 56));

        let dome = this.nextSlot();
        dome.path.moveTo(Vector.xy(<f32>(lx - 20), <f32>(ly - 15)));
        dome.path.lineTo(Vector.xy(<f32>lx, <f32>(ly - 34)));
        dome.path.lineTo(Vector.xy(<f32>(lx + 20), <f32>(ly - 15)));
        dome.path.close();
        dome.paint.color = Color.rgb(30, 38, 52);
        renderer.drawPath(dome.path, dome.paint);

        // Layered Fresnel Lantern Halo (soft srcOver radial rings)
        this.drawCircle(renderer, lx, ly, 58.0 * shutterBoost, Color.rgba(255, 206, 108, 38));
        this.drawCircle(renderer, lx, ly, 32.0 * shutterBoost, Color.rgba(255, 224, 145, 72));
        this.drawCircle(renderer, lx, ly, 14.0, Color.rgba(255, 250, 230, 235));
        if (this.feedbackGlow > 0.05) {
            let fCol = this.feedbackGood
                ? Color.rgba(120, 250, 195, <i32>(this.feedbackGlow * 200.0))
                : Color.rgba(255, 100, 85, <i32>(this.feedbackGlow * 200.0));
            this.drawCircle(renderer, lx, ly, 28.0 + (1.0 - this.feedbackGlow) * 42.0, fCol, true, 3.0);
        }

        // 8. Slanted Storm Rain Streaks
        if (this.stormIntensity > 0.12) {
            let rainSlot = this.nextSlot();
            for (let i = 0; i < this.rain.length; i++) {
                let r = this.rain[i];
                let rx = r.x * w;
                let ry = r.y * h;
                rainSlot.path.moveTo(Vector.xy(<f32>rx, <f32>ry));
                rainSlot.path.lineTo(Vector.xy(<f32>(rx - r.len * 0.28), <f32>(ry + r.len)));
            }
            rainSlot.paint.style = PaintStyle.stroke;
            rainSlot.paint.thickness = 1.25;
            rainSlot.paint.color = Color.rgba(195, 222, 248, <i32>(this.stormIntensity * 78.0));
            renderer.drawPath(rainSlot.path, rainSlot.paint);
        }

        // 9. Diegetic Brass Shutter Lever Button (Bottom Right — touch & click friendly!)
        if (this.phase == PHASE_PLAYING || this.phase == PHASE_CHAPTER_CLEAR) {
            let bx = w * 0.88;
            let by = h * 0.84;
            let btnScale = this.shutterPressed ? 0.92 : 1.0;
            this.drawCircle(renderer, bx, by, 48.0 * btnScale, Color.rgba(14, 20, 32, 225));
            this.drawCircle(renderer, bx, by, 46.0 * btnScale, this.shutterPressed ? Color.rgba(255, 220, 128, 255) : Color.rgba(208, 166, 90, 230), true, 3.5);
            this.drawCircle(renderer, bx, by, 26.0 * btnScale, this.shutterPressed ? Color.rgba(255, 236, 175, 250) : Color.rgba(232, 180, 88, 205));
            if (this.shutterPressed) {
                let dashPct = clamp(this.shutterHoldTime / 0.24, 0.0, 1.0);
                let ringCol = dashPct >= 1.0 ? Color.rgba(130, 250, 195, 245) : Color.rgba(255, 232, 148, 235);
                this.drawCircle(renderer, bx, by, 54.0 + dashPct * 8.0, ringCol, true, 3.0);
            }
        }
    }
}
