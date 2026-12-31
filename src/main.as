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
import { Font, Text, TextRunStyle } from "rive/text";
import { Mat2D } from "rive/mat2d";

// Game phases
const PHASE_TITLE: i32 = 0;
const PHASE_PLAYING: i32 = 1;
const PHASE_CHAPTER_CLEAR: i32 = 2;
const PHASE_DAWN: i32 = 3;

// Signal symbols: 0 = DOT, 1 = DASH
const SYM_DOT: i32 = 0;
const SYM_DASH: i32 = 1;
// Hold this long (real seconds) or more = DASH; shorter = DOT.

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

class FogBank {
    x: f64 = 0.0;
    y: f64 = 0.5;
    radiusX: f64 = 140.0;
    radiusY: f64 = 38.0;
    speed: f64 = 0.01;
}

class AcousticRing {
    active: bool = false;
    x: f64 = 0.0;
    y: f64 = 0.0;
    age: f64 = 0.0;
    maxAge: f64 = 2.0;
    isDash: bool = false;
    isWarm: bool = false;
    isDistress: bool = false;
}

class Flare {
    active: bool = false;
    x: f64 = 0.0;
    y: f64 = 0.0;
    vx: f64 = 0.0;
    vy: f64 = 0.0;
    age: f64 = 0.0;
    maxAge: f64 = 2.4;
    isRescue: bool = true;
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
    y: f64 = 0.51;
    startX: f64 = 0.2;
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

    // Acoustic pulse timing & animation states
    pulseTimer: f64 = 0.0;
    pulseIdx: i32 = 0;
    illumination: f64 = 0.0;
    sailAway: f64 = 0.0;
    sinkProgress: f64 = 0.0;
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
    lastLostName: string = "";
    dawnProgress: f64 = 0.0;
    stormIntensity: f64 = 0.72;
    titleIntroAlpha: f64 = 0.0;

    // Beam & brass shutter mechanics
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
    pointerIsDown: bool = false;
    pointerPressAims: bool = false;
    keyShutterDown: bool = false;
    keyLongDown: bool = false;
    holdSource: i32 = 0; // 1 = pointer, 2 = keyboard

    // Clarity redesign: two labelled buttons instead of tap-vs-hold timing
    font: Font? = null;
    label: Text = new Text();
    labelPaint: Paint = new Paint();
    shortFlash: f64 = 0.0;
    longFlash: f64 = 0.0;
    lastSym: i32 = 0;
    wrongTimer: f64 = 0.0;
    wrongExpected: i32 = 0;
    wrongGot: i32 = 0;
    beamOnShip: bool = false;
    lockIdx: i32 = -1;
    // Guided first ship: 0 = off, 1 = aim, 2 = read, 3 = short, 4 = long, 5 = wrap-up
    tut: i32 = 0;
    tutTimer: f64 = 0.0;
    tutDone: bool = false;
    bannerText: string = "";
    bannerGood: bool = true;
    bannerTimer: f64 = 0.0;

    // Feedback & lightning
    feedbackGlow: f64 = 0.0;
    feedbackGood: bool = true;
    lightningFlash: f64 = 0.0;
    lightningTimer: f64 = 4.2;
    lightningX: f64 = 0.35;

    // World entities
    vessels: Vessel[] = [];
    rings: AcousticRing[] = [];
    flares: Flare[] = [];
    rain: Raindrop[] = [];
    fogs: FogBank[] = [];

    // Reusable per-frame DrawSlot pool
    pool: DrawSlot[] = [];
    poolIdx: i32 = 0;

    override init(context: Context): bool {
        this.context = context;
        this.font = context.font("SansSemiBold");

        this.vessels = [new Vessel(), new Vessel()];

        this.rings = [];
        for (let i = 0; i < 28; i++) {
            this.rings.push(new AcousticRing());
        }

        this.flares = [];
        for (let i = 0; i < 12; i++) {
            this.flares.push(new Flare());
        }

        this.fogs = [];
        for (let i = 0; i < 7; i++) {
            let f = new FogBank();
            f.x = (<f64>i / 7.0) * 1.2 - 0.1;
            f.y = 0.48 + <f64>(i % 3) * 0.055;
            f.radiusX = 115.0 + <f64>((i * 37) % 75);
            f.radiusY = 26.0 + <f64>((i * 19) % 22);
            f.speed = 0.008 + <f64>(i % 4) * 0.003;
            this.fogs.push(f);
        }

        this.rain = [];
        let seed: u32 = 0x9E3779B9;
        for (let i = 0; i < 110; i++) {
            seed ^= seed << 13;
            seed ^= seed >> 17;
            seed ^= seed << 5;
            let r = new Raindrop();
            r.x = <f64>(seed & 0xFFFF) / 65536.0;
            seed ^= seed << 13;
            seed ^= seed >> 17;
            seed ^= seed << 5;
            r.y = <f64>(seed & 0xFFFF) / 65536.0;
            r.speed = 0.65 + (<f64>((seed >> 16) & 0xFF) / 255.0) * 0.90;
            r.len = 15.0 + (<f64>((seed >> 8) & 0xFF) / 255.0) * 19.0;
            this.rain.push(r);
        }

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

    spawnRing(nx: f64, ny: f64, isDash: bool, isWarm: bool, isDistress: bool = false): void {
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
                r.isDistress = isDistress;
                return;
            }
        }
    }

    spawnFlare(nx: f64, ny: f64, isRescue: bool): void {
        for (let i = 0; i < this.flares.length; i++) {
            let f = this.flares[i];
            if (!f.active) {
                f.active = true;
                f.x = nx;
                f.y = ny;
                f.vx = isRescue ? (nx < 0.5 ? -0.025 : 0.025) : 0.0;
                f.vy = -0.14;
                f.age = 0.0;
                f.maxAge = 2.4;
                f.isRescue = isRescue;
                return;
            }
        }
    }

    startNewGame(): void {
        this.ensureAudioStarted();
        this.savedCount = 0;
        this.lostCount = 0;
        this.lastLostName = "";
        this.dawnProgress = 0.0;
        this.stormIntensity = 0.65;
        this.chapter = 1;
        this.phase = PHASE_PLAYING;
        this.phaseTimer = 0.0;
        this.shutterFlare = 1.0;
        this.triggerShutterAudio();
        this.tutDone = false;
        this.tut = 1;
        this.tutTimer = 0.0;
        this.wrongTimer = 0.0;
        this.bannerTimer = 0.0;
        this.loadChapter(1);
    }

    tutorialActive(): bool {
        return this.tut >= 1 && this.tut <= 4;
    }

    showBanner(text: string, good: bool, seconds: f64): void {
        this.bannerText = text;
        this.bannerGood = good;
        this.bannerTimer = seconds;
    }

    loadChapter(ch: i32): void {
        this.chapter = ch;
        this.phase = PHASE_PLAYING;
        this.phaseTimer = 0.0;
        this.lastLostName = "";

        let v0 = this.vessels[0];
        let v1 = this.vessels[1];
        v0.active = false;
        v0.rescued = false;
        v0.lost = false;
        v0.matched = 0;
        v0.dangerTimer = 0.0;
        v0.pulseTimer = 0.45;
        v0.pulseIdx = 0;
        v0.sailAway = 0.0;
        v0.sinkProgress = 0.0;

        v1.active = false;
        v1.rescued = false;
        v1.lost = false;
        v1.matched = 0;
        v1.dangerTimer = 0.0;
        v1.pulseTimer = 1.1;
        v1.pulseIdx = 0;
        v1.sailAway = 0.0;
        v1.sinkProgress = 0.0;

        if (ch == 1) {
            this.stormIntensity = 0.58;
            v0.active = true;
            v0.kind = KIND_STEAMER;
            v0.name = "SS ALDERNEY";
            v0.callLine = "SS ALDERNEY: 'Boiler failing in the fog... where is the reef?'";
            v0.savedLine = "SS ALDERNEY clears the West Teeth! Her whistle echoes gratefully into the night.";
            v0.x = 0.21;
            v0.startX = 0.21;
            v0.y = 0.53;
            v0.maxDanger = 80.0;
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
            v0.callLine = "THE SINGING POD: A mother whale and calf drift toward the East Shoals.";
            v0.savedLine = "The pod dives beneath the golden beam, turning safely for the deep channel.";
            v0.x = 0.77;
            v0.startX = 0.77;
            v0.y = 0.55;
            v0.maxDanger = 76.0;
            v0.fogFreq = 146.8;
            v0.patLen = 3;
            v0.pat0 = SYM_DOT;
            v0.pat1 = SYM_DOT;
            v0.pat2 = SYM_DASH;
            this.triggerFoghornAudio(146.8);
        } else if (ch == 3) {
            this.stormIntensity = 0.84;
            v0.active = true;
            v0.kind = KIND_SKIFF;
            v0.name = "BLACK GULL";
            v0.callLine = "BLACK GULL: Smuggler's skiff running dark in the squall. Flash her course.";
            v0.savedLine = "A single red lantern blinks back from the stern - 'Obliged, Keeper.'";
            v0.x = 0.28;
            v0.startX = 0.28;
            v0.y = 0.51;
            v0.maxDanger = 72.0;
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
            v0.callLine = "THE SPLIT HORIZON: Two vessels cry out on opposite reefs in the hurricane!";
            v0.savedLine = "Both ships find the channel! The hurricane breaks above the headland.";
            v0.x = 0.17;
            v0.startX = 0.17;
            v0.y = 0.52;
            v0.maxDanger = 76.0;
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
            v1.x = 0.83;
            v1.startX = 0.83;
            v1.y = 0.51;
            v1.maxDanger = 76.0;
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
            this.stormIntensity = 0.14;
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

    // Which signal button is under a point: 0 = SHORT, 1 = LONG, -1 = none.
    // Buttons are big, and their hit areas extend to the screen edges.
    buttonAt(px: f64, py: f64): i32 {
        if (py < this.height - 150.0) return -1;
        if (px <= 330.0) return SYM_DOT;
        if (px >= this.width - 330.0) return SYM_DASH;
        return -1;
    }

    buttonCenterX(sym: i32): f64 {
        return sym == SYM_DOT ? 172.0 : this.width - 172.0;
    }

    buttonCenterY(): f64 {
        return this.height - 76.0;
    }

    // Pick the vessel a signal is meant for: the one under the beam, with a
    // forgiving cone; if only one vessel is still calling, it is the target
    // even when the beam is well off it.
    findSignalTarget(): Vessel? {
        let best: Vessel? = null;
        let bestIllum: f64 = -1.0;
        let activeCount: i32 = 0;
        let only: Vessel? = null;
        let lx = this.width * 0.5;
        let ly = this.height * 0.72;
        for (let i = 0; i < this.vessels.length; i++) {
            let v = this.vessels[i];
            if (!(v.active && !v.rescued && !v.lost)) continue;
            activeCount += 1;
            only = v;
            let va = Math.atan2(v.y * this.height - ly, v.x * this.width - lx);
            let adiff = Math.abs(va - this.beamAngle);
            // within ~0.42 rad (~24 deg) of the beam centre counts
            let score = 1.0 - adiff / 0.42;
            if (score > 0.0 && score > bestIllum) {
                bestIllum = score;
                best = v;
            }
        }
        if (best == null && activeCount == 1) return only;
        return best;
    }

    sendSignal(sym: i32): void {
        if (this.phase == PHASE_TITLE) {
            this.startNewGame();
            return;
        }
        if (this.phase == PHASE_DAWN) {
            if (this.phaseTimer > 1.8) this.startNewGame();
            return;
        }
        this.ensureAudioStarted();
        this.shutterFlare = 1.0;
        this.lastSym = sym;
        if (sym == SYM_DOT) this.shortFlash = 1.0;
        else this.longFlash = 1.0;
        this.triggerShutterAudio();
        this.triggerChimeAudio(sym == SYM_DASH ? 392.0 : 587.33);

        if (this.phase != PHASE_PLAYING) return;
        // Guided first ship: signals do nothing until the player has aimed and read.
        if (this.tut == 1 || this.tut == 2) return;

        let bestVessel = this.findSignalTarget();
        if (bestVessel == null) return;
        let v = bestVessel;
        let expected = this.getVesselPatternAt(v, v.matched);
        this.spawnRing(v.x, v.y, sym == SYM_DASH, true, false);
        if (sym == expected) {
            v.matched += 1;
            this.feedbackGood = true;
            this.feedbackGlow = 1.0;
            this.wrongTimer = 0.0;
            if (v.matched >= v.patLen) {
                v.rescued = true;
                this.savedCount += 1;
                this.spawnFlare(v.x, v.y - 0.05, true);
                this.triggerRescueAudio();
                this.triggerFoghornAudio(v.fogFreq * 1.25);
                if (this.tut == 4) {
                    this.tut = 5;
                    this.tutTimer = 0.0;
                    this.tutDone = true;
                }
                this.showBanner("SHIP SAVED!", true, 2.6);
                this.checkChapterDone();
            } else {
                this.triggerChimeAudio(sym == SYM_DASH ? 440.0 : 659.25);
                if (this.tut == 3) {
                    this.tut = 4;
                    this.tutTimer = 0.0;
                }
            }
        } else {
            // Forgiving: a wrong symbol does not wipe earlier progress.
            this.feedbackGood = false;
            this.feedbackGlow = 1.0;
            this.wrongTimer = 3.2;
            this.wrongExpected = expected;
            this.wrongGot = sym;
            this.triggerChimeAudio(220.0);
        }
        this.syncViewModel();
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
        let status = "SHIPS SAVED: " + this.savedCount.toString() + " OF 5";

        if (this.phase == PHASE_TITLE) {
            chTitle = "CAPE WRATH LIGHTHOUSE - 02:14 GMT";
            caption = "";
        } else if (this.phase == PHASE_PLAYING) {
            let v0 = this.vessels[0];
            let v1 = this.vessels[1];
            if (this.chapter == 1) chTitle = "CHAPTER I  |  SS ALDERNEY";
            else if (this.chapter == 2) chTitle = "CHAPTER II  |  THE SINGING POD";
            else if (this.chapter == 3) chTitle = "CHAPTER III  |  BLACK GULL";
            else chTitle = "CHAPTER IV  |  THE SPLIT HORIZON";

            if (this.chapter == 4 && v0.rescued && !v1.rescued && !v1.lost) {
                caption = "MV ST. JUDE IS CLEAR! SWEEP EAST FOR THE RNLI CUTTER!";
            } else if (this.chapter == 4 && v1.rescued && !v0.rescued && !v0.lost) {
                caption = "RNLI CUTTER IS CLEAR! SWEEP WEST FOR MV ST. JUDE!";
            } else {
                caption = v0.callLine;
            }
        } else if (this.phase == PHASE_CHAPTER_CLEAR) {
            let v0 = this.vessels[0];
            let v1 = this.vessels[1];
            let anyLost = v0.lost || v1.lost;
            let allRescued = (!v0.active || v0.rescued) && (!v1.active || v1.rescued);
            if (allRescued) {
                chTitle = "SIGNAL RECEIVED";
                caption = v0.savedLine;
            } else if (anyLost && (v0.rescued || v1.rescued)) {
                chTitle = "ONE SAVED, ONE LOST TO THE REEF";
                caption = this.lastLostName + " struck the teeth in the dark... hold the beam steady.";
            } else {
                chTitle = "VESSEL LOST ON THE REEF";
                caption = "The jagged reef claimed " + this.lastLostName + "... keep the lamp burning.";
            }
        } else {
            chTitle = "CHAPTER V  |  FIRST LIGHT";
            caption = "The gale breaks into molten gold. Tap to keep watch again.";
        }

        let endTitle = "";
        let endBody = "";
        if (this.phase == PHASE_DAWN) {
            if (this.savedCount >= 5) {
                endTitle = "ENDING I - THE BEACON UNBROKEN";
                endBody = "All 5 vessels cleared the reef. At dawn, five foghorns answer across the calm sea.";
            } else if (this.savedCount >= 3) {
                endTitle = "ENDING II - THE QUIET CROSSING";
                endBody = this.savedCount.toString() + " of 5 vessels reached deep water. The survivors dip their flags to the tower.";
            } else {
                endTitle = "ENDING III - THE GHOST WATCH";
                let vWord = this.savedCount == 1 ? " vessel" : " vessels";
                endBody = "The storm was merciless tonight. Only " + this.savedCount.toString() + vWord + " saw the lantern through the fog.";
            }
        }

        if (this.vmChapterTitle != null) this.vmChapterTitle!.value = chTitle;
        if (this.vmStoryCaption != null) this.vmStoryCaption!.value = caption;
        if (this.vmVesselStatus != null) this.vmVesselStatus!.value = status;
        if (this.vmControlHint != null) this.vmControlHint!.value = "";
        if (this.vmTitleHeadline != null) this.vmTitleHeadline!.value = "THE LAST SIGNALMAN";
        if (this.vmTitleSub != null) this.vmTitleSub!.value = "";
        if (this.vmEndingTitle != null) this.vmEndingTitle!.value = endTitle;
        if (this.vmEndingBody != null) this.vmEndingBody!.value = endBody;
        if (this.vmTitleOpacity != null) this.vmTitleOpacity!.value = this.phase == PHASE_TITLE ? this.titleIntroAlpha : 0.0;
        // The small RML HUD text is replaced by large script-drawn text.
        if (this.vmHudOpacity != null) this.vmHudOpacity!.value = 0.0;
        if (this.vmEndingOpacity != null) this.vmEndingOpacity!.value = this.phase == PHASE_DAWN ? clamp(this.dawnProgress * 1.4, 0.0, 1.0) : 0.0;
    }

    override resize(width: f64, height: f64, scale: f64): void {
        if (width > 0.0) this.width = width;
        if (height > 0.0) this.height = height;
    }

    aimAtPoint(px: f64, py: f64): void {
        let lx = this.width * 0.5;
        let ly = this.height * 0.72;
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
        return (dx * dx + dy * dy) <= (78.0 * 78.0);
    }

    // Only the sea/sky area aims the beam. The bottom strip (lighthouse base,
    // brass shutter button) never re-aims, so reaching for the button keeps
    // the beam on the ship.
    canAimFrom(px: f64, py: f64): bool {
        if (this.isInShutterButton(px, py)) return false;
        if (py > this.height * 0.70) return false;
        return true;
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
        if (this.phase == PHASE_DAWN) {
            if (this.phaseTimer > 1.8) this.startNewGame();
            event.hit();
            return;
        }

        this.ensureAudioStarted();
        this.pointerIsDown = true;
        let b = this.phase == PHASE_PLAYING ? this.buttonAt(px, py) : -1;
        if (b >= 0) {
            // A signal button: send SHORT or LONG straight away. Never re-aims.
            this.isDraggingShutterBtn = true;
            this.pointerPressAims = false;
            this.sendSignal(b);
        } else {
            // Anywhere else only aims the light. Dragging never sends a signal.
            this.isDraggingShutterBtn = false;
            this.pointerPressAims = this.canAimFrom(px, py);
            if (this.pointerPressAims) this.aimAtPoint(px, py);
        }
        event.hit();
    }

    override pointerMove(event: PointerEvent): void {
        let px = <f64>event.position.x;
        let py = <f64>event.position.y;
        let dx = px - <f64>this.pointerDownPos.x;
        let dy = py - <f64>this.pointerDownPos.y;
        this.pointerMovedDist = Math.sqrt(dx * dx + dy * dy);

        if (this.phase != PHASE_TITLE && this.phase != PHASE_DAWN) {
            if (!this.isDraggingShutterBtn) {
                if (this.pointerIsDown) {
                    if (this.pointerPressAims && py <= this.height * 0.80) this.aimAtPoint(px, py);
                } else if (this.canAimFrom(px, py)) {
                    this.aimAtPoint(px, py);
                }
            }
        }
        event.hit();
    }

    override pointerUp(event: PointerEvent): void {
        this.pointerIsDown = false;
        this.isDraggingShutterBtn = false;
        this.pointerPressAims = false;
        event.hit();
    }

    override pointerExit(event: PointerEvent): void {
        event.hit();
    }

    override keyboardEvent(event: KeyboardEvent): bool {
        let down = event.phase == "down";
        let up = event.phase == "up";
        let k = <i32>event.key;

        // Space / Z / Enter-on-title = SHORT. X / Enter = LONG.
        let isShort = k == 32 || k == 90 || k == 122;
        let isLong = k == 88 || k == 120 || k == 13 || k == 257;
        if (isShort || isLong) {
            if (down) {
                if (this.phase == PHASE_TITLE || this.phase == PHASE_DAWN) {
                    this.sendSignal(SYM_DOT);
                } else if (isShort) {
                    if (!this.keyShutterDown) {
                        this.keyShutterDown = true;
                        this.sendSignal(SYM_DOT);
                    }
                } else {
                    if (!this.keyLongDown) {
                        this.keyLongDown = true;
                        this.sendSignal(SYM_DASH);
                    }
                }
            } else if (up) {
                if (isShort) this.keyShutterDown = false;
                if (isLong) this.keyLongDown = false;
            }
            return true;
        }

        if (k == 263 || k == 37 || k == 65 || k == 97) {
            if (down) this.keyLeft = true;
            if (up) this.keyLeft = false;
            return true;
        }
        if (k == 262 || k == 39 || k == 68 || k == 100) {
            if (down) this.keyRight = true;
            if (up) this.keyRight = false;
            return true;
        }
        return false;
    }

    override advance(seconds: f64): bool {
        // Real elapsed seconds (frame-rate independent). Only guard absurd stalls.
        let dt = clamp(seconds, 0.0, 1.0);
        this.elapsed += dt;
        this.phaseTimer += dt;

        // Smooth title-card intro fade
        if (this.phase == PHASE_TITLE) {
            this.titleIntroAlpha = clamp(this.elapsed * 1.35, 0.0, 1.0);
            if (this.vmTitleOpacity != null) this.vmTitleOpacity!.value = this.titleIntroAlpha;
            this.targetBeamAngle = -1.5707963 + Math.sin(this.elapsed * 0.55) * 0.92;
        } else {
            if (this.keyLeft) this.targetBeamAngle = clamp(this.targetBeamAngle - dt * 1.9, -2.85, -0.29);
            if (this.keyRight) this.targetBeamAngle = clamp(this.targetBeamAngle + dt * 1.9, -2.85, -0.29);
        }

        // Snappy, frame-rate independent exponential smoothing (~0.12s settle)
        let smooth = 1.0 - Math.exp(-22.0 * dt);
        this.beamAngle += (this.targetBeamAngle - this.beamAngle) * smooth;

        // Auto-help: when the light is close to a calling ship, ease it onto the ship.
        this.beamOnShip = false;
        this.lockIdx = -1;
        if (this.phase == PHASE_PLAYING) {
            let alx = this.width * 0.5;
            let aly = this.height * 0.72;
            let bestDiff = 99.0;
            for (let i = 0; i < this.vessels.length; i++) {
                let v = this.vessels[i];
                if (!(v.active && !v.rescued && !v.lost)) continue;
                let va = Math.atan2(v.y * this.height - aly, v.x * this.width - alx);
                let d = va - this.beamAngle;
                if (Math.abs(d) < Math.abs(bestDiff)) {
                    bestDiff = d;
                    this.lockIdx = i;
                }
            }
            if (this.lockIdx >= 0) {
                let ad = Math.abs(bestDiff);
                if (ad < 0.20) {
                    let pull = 1.0 - Math.exp(-7.0 * dt);
                    this.beamAngle += bestDiff * pull;
                    this.targetBeamAngle += (this.beamAngle - this.targetBeamAngle) * pull;
                }
                if (ad < 0.11) this.beamOnShip = true;
            }
        }

        if (this.shutterPressed) {
            this.shutterHoldTime += dt;
        }
        this.shutterFlare = Math.max(0.0, this.shutterFlare - dt * 2.4);
        this.shortFlash = Math.max(0.0, this.shortFlash - dt * 3.0);
        this.longFlash = Math.max(0.0, this.longFlash - dt * 3.0);
        this.wrongTimer = Math.max(0.0, this.wrongTimer - dt);
        this.bannerTimer = Math.max(0.0, this.bannerTimer - dt);
        this.tutTimer += dt;

        // Guided first ship: AIM -> READ once the light rests on SS Alderney.
        if (this.tut == 1 && this.phase == PHASE_PLAYING && this.beamOnShip) {
            this.tut = 2;
            this.tutTimer = 0.0;
            this.showBanner("GOT IT!", true, 1.6);
            this.triggerChimeAudio(659.25);
        } else if (this.tut == 2 && this.tutTimer > 3.4) {
            this.tut = 3;
            this.tutTimer = 0.0;
        } else if (this.tut == 5 && this.tutTimer > 4.6) {
            this.tut = 0;
        }
        this.feedbackGlow = Math.max(0.0, this.feedbackGlow - dt * 2.2);

        // Lightning & thunder sync
        this.lightningFlash = Math.max(0.0, this.lightningFlash - dt * 2.8);
        if (this.phase != PHASE_DAWN) {
            this.lightningTimer -= dt;
            if (this.lightningTimer <= 0.0) {
                this.lightningTimer = this.stormIntensity > 0.85 ? 4.8 : 9.5;
                this.lightningFlash = 0.95;
                this.lightningX = 0.18 + ((Math.sin(this.elapsed * 7.3) * 0.5 + 0.5) * 0.64);
                if (this.audioStarted) this.triggerThunderAudio();
            }
        }

        // Drift fog banks
        for (let i = 0; i < this.fogs.length; i++) {
            let f = this.fogs[i];
            f.x += f.speed * dt;
            if (f.x > 1.25) f.x = -0.25;
        }

        // Update rain
        let windX = 0.18 * this.stormIntensity;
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

        // Update signal flares
        for (let i = 0; i < this.flares.length; i++) {
            let fl = this.flares[i];
            if (fl.active) {
                fl.age += dt;
                fl.x += fl.vx * dt;
                fl.y += fl.vy * dt;
                fl.vy += 0.085 * dt;
                if (fl.age >= fl.maxAge) fl.active = false;
            }
        }

        // Update vessels & beam illumination
        let lx = this.width * 0.5;
        let ly = this.height * 0.72;
        let beamHalfAngle = 0.22;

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
                // No timer pressure while the first ship is being taught.
                if (!this.tutorialActive()) v.dangerTimer += dt;
                let driftDir = v.startX < 0.5 ? 1.0 : -1.0;
                v.x = clamp(v.startX + driftDir * (v.dangerTimer / v.maxDanger) * 0.07, 0.11, 0.89);

                v.pulseTimer -= dt;
                if (v.pulseTimer <= 0.0) {
                    let sym = this.getVesselPatternAt(v, v.pulseIdx);
                    let urgent = (v.dangerTimer / v.maxDanger) > 0.72;
                    this.spawnRing(v.x, v.y, sym == SYM_DASH, false, urgent);
                    if (v.pulseIdx == 0 && this.audioStarted) {
                        this.triggerFoghornAudio(v.fogFreq);
                    }
                    v.pulseIdx += 1;
                    if (v.pulseIdx >= v.patLen) {
                        v.pulseIdx = 0;
                        v.pulseTimer = 2.2;
                    } else {
                        v.pulseTimer = sym == SYM_DASH ? 0.82 : 0.52;
                    }
                }

                if (v.dangerTimer >= v.maxDanger) {
                    v.lost = true;
                    this.lostCount += 1;
                    this.lastLostName = v.name;
                    this.spawnFlare(v.x, v.y - 0.04, false);
                    this.spawnRing(v.x, v.y, true, false, true);
                    this.lightningFlash = 0.75;
                    this.lightningX = v.x;
                    this.showBanner("LOST ON THE REEF", false, 2.6);
                    if (this.audioStarted) this.triggerThunderAudio();
                    this.checkChapterDone();
                }
            } else if (v.rescued) {
                v.sailAway += dt;
                let dir = v.startX < 0.5 ? -1.0 : 1.0;
                v.x += dir * dt * 0.05;
            } else if (v.lost) {
                v.sinkProgress = clamp(v.sinkProgress + dt * 0.48, 0.0, 1.0);
            }
        }

        // Chapter clear transition
        let clearWait = (this.tut == 5) ? 5.0 : 3.0;
        if (this.phase == PHASE_CHAPTER_CLEAR && this.phaseTimer >= clearWait) {
            this.loadChapter(this.chapter + 1);
        }

        // Dawn transition
        if (this.phase == PHASE_DAWN) {
            this.dawnProgress = clamp(this.dawnProgress + dt * 0.28, 0.0, 1.0);
            this.stormIntensity = lerp(0.50, 0.08, this.dawnProgress);
            this.targetBeamAngle = -1.5707963 + Math.sin(this.elapsed * 0.35) * 0.48;
            if (this.vmEndingOpacity != null) {
                this.vmEndingOpacity!.value = clamp(this.dawnProgress * 1.4, 0.0, 1.0);
            }
        }

        if (this.vmLensRotation != null) {
            this.vmLensRotation!.value = this.beamAngle + 1.5707963;
        }
        if (this.vmShutterGlow != null) {
            this.vmShutterGlow!.value = this.shutterPressed ? 1.0 : (0.35 + this.shutterFlare * 0.65);
        }

        if (this.audioStarted) {
            this.publishAudio();
        }
        let ctx = this.context;
        if (ctx != null) ctx.markNeedsUpdate();
        return true;
    }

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
        let oldG = s.paint.gradient;
        if (oldG != null) {
            s.paint.gradient = null;
            oldG.release();
        }
        return s;
    }

    drawRect(renderer: Renderer, x: f64, y: f64, w: f64, h: f64, color: Color): void {
        let s = this.nextSlot();
        s.path.moveTo(Vector.xy(<f32>x, <f32>y));
        s.path.lineTo(Vector.xy(<f32>(x + w), <f32>y));
        s.path.lineTo(Vector.xy(<f32>(x + w), <f32>(y + h)));
        s.path.lineTo(Vector.xy(<f32>x, <f32>(y + h)));
        s.path.close();
        s.paint.color = color;
        renderer.drawPath(s.path, s.paint);
    }

    drawEllipse(renderer: Renderer, cx: f64, cy: f64, rx: f64, ry: f64, color: Color, stroke: bool = false, thick: f32 = 2.0): void {
        let s = this.nextSlot();
        let segs = 24;
        for (let i = 0; i < segs; i++) {
            let a = (6.283185307179586 * <f64>i) / <f64>segs;
            let px = <f32>(cx + Math.cos(a) * rx);
            let py = <f32>(cy + Math.sin(a) * ry);
            if (i == 0) s.path.moveTo(Vector.xy(px, py));
            else s.path.lineTo(Vector.xy(px, py));
        }
        s.path.close();
        s.paint.color = color;
        s.paint.style = stroke ? PaintStyle.stroke : PaintStyle.fill;
        s.paint.thickness = thick;
        renderer.drawPath(s.path, s.paint);
    }

    drawCircle(renderer: Renderer, cx: f64, cy: f64, r: f64, color: Color, stroke: bool = false, thick: f32 = 2.0): void {
        this.drawEllipse(renderer, cx, cy, r, r, color, stroke, thick);
    }

    drawVesselSilhouette(renderer: Renderer, v: Vessel, dawn: f64): void {
        let w = this.width;
        let h = this.height;
        let vx = v.x * w;
        let bob = Math.sin(this.elapsed * 2.4 + v.startX * 12.0) * 4.2;
        let sinkOffset = v.lost ? v.sinkProgress * 36.0 : 0.0;
        let vy = v.y * h + bob + sinkOffset;
        let vis = clamp(0.16 + v.illumination * 0.84 + this.lightningFlash * 0.65 + dawn * 0.85, 0.0, 1.0);
        let alphaScale = v.lost ? clamp(1.0 - v.sinkProgress * 0.85, 0.15, 1.0) : 1.0;

        let hullCol = lerpColor(12, 20, 32, 30, 40, 56, vis, 245.0 * alphaScale);
        let rimCol = v.lost
            ? Color.rgba(255, 92, 76, <i32>(220.0 * alphaScale))
            : lerpColor(90, 125, 155, 255, 218, 134, v.illumination, (v.illumination * 230.0 + dawn * 130.0));

        // Wake foam behind rescued or dawn vessel
        if (v.rescued || dawn > 0.2) {
            let wakeDir = v.startX < 0.5 ? 1.0 : -1.0;
            this.drawEllipse(renderer, vx + wakeDir * 44.0, vy + 14.0, 36.0, 4.5, Color.rgba(190, 232, 248, <i32>(95.0 * alphaScale)));
        }
        // Crashing foam plume when vessel sinks on reef
        if (v.lost && v.sinkProgress < 0.95) {
            let foamR = 14.0 + v.sinkProgress * 34.0;
            let fAlpha = <i32>((1.0 - v.sinkProgress) * 185.0);
            this.drawEllipse(renderer, vx, v.y * h + 10.0, foamR * 1.4, foamR * 0.55, Color.rgba(220, 238, 255, fAlpha));
        }

        if (v.kind == KIND_WHALE) {
            let s = this.nextSlot();
            s.path.moveTo(Vector.xy(<f32>(vx - 48), <f32>(vy + 8)));
            s.path.cubicTo(
                Vector.xy(<f32>(vx - 26), <f32>(vy - 20)),
                Vector.xy(<f32>(vx + 14), <f32>(vy - 18)),
                Vector.xy(<f32>(vx + 38), <f32>(vy + 4)),
            );
            s.path.lineTo(Vector.xy(<f32>(vx + 56), <f32>(vy - 12)));
            s.path.lineTo(Vector.xy(<f32>(vx + 48), <f32>(vy + 10)));
            s.path.close();
            s.paint.color = hullCol;
            renderer.drawPath(s.path, s.paint);

            let c = this.nextSlot();
            c.path.moveTo(Vector.xy(<f32>(vx - 76), <f32>(vy + 14)));
            c.path.cubicTo(
                Vector.xy(<f32>(vx - 64), <f32>(vy + 0)),
                Vector.xy(<f32>(vx - 44), <f32>(vy + 1)),
                Vector.xy(<f32>(vx - 34), <f32>(vy + 14)),
            );
            c.path.close();
            c.paint.color = hullCol;
            renderer.drawPath(c.path, c.paint);

            if (Math.sin(this.elapsed * 2.2) > 0.15) {
                this.drawCircle(renderer, vx - 12, vy - 28, 10.0, Color.rgba(195, 235, 255, <i32>(120.0 * vis)));
                this.drawCircle(renderer, vx - 16, vy - 40, 6.0, Color.rgba(210, 240, 255, <i32>(80.0 * vis)));
            }
        } else {
            let hullW = v.kind == KIND_STEAMER ? 60.0 : (v.kind == KIND_SKIFF ? 40.0 : 50.0);
            let tilt = v.lost ? v.sinkProgress * 18.0 : 0.0;
            let s = this.nextSlot();
            s.path.moveTo(Vector.xy(<f32>(vx - hullW), <f32>(vy - 2 - tilt * 0.5)));
            s.path.lineTo(Vector.xy(<f32>(vx + hullW), <f32>(vy - 5 + tilt)));
            s.path.lineTo(Vector.xy(<f32>(vx + hullW * 0.78), <f32>(vy + 15 + tilt)));
            s.path.lineTo(Vector.xy(<f32>(vx - hullW * 0.82), <f32>(vy + 15 - tilt * 0.5)));
            s.path.close();
            s.paint.color = hullCol;
            renderer.drawPath(s.path, s.paint);

            if (v.illumination > 0.1 || dawn > 0.2 || v.lost) {
                let rim = this.nextSlot();
                rim.path.moveTo(Vector.xy(<f32>(vx - hullW), <f32>(vy - 2 - tilt * 0.5)));
                rim.path.lineTo(Vector.xy(<f32>(vx + hullW), <f32>(vy - 5 + tilt)));
                rim.paint.style = PaintStyle.stroke;
                rim.paint.thickness = 2.6;
                rim.paint.color = rimCol;
                renderer.drawPath(rim.path, rim.paint);
            }

            this.drawRect(renderer, vx - 18, vy - 18, 36, 15, hullCol);
            if (v.kind == KIND_STEAMER || v.kind == KIND_TRAWLER || v.kind == KIND_CUTTER) {
                this.drawRect(renderer, vx - 6, vy - 38, 10, 22, hullCol);
                if (v.kind == KIND_STEAMER) {
                    this.drawRect(renderer, vx + 10, vy - 34, 9, 18, hullCol);
                }
            } else {
                let m = this.nextSlot();
                m.path.moveTo(Vector.xy(<f32>vx, <f32>(vy - 5)));
                m.path.lineTo(Vector.xy(<f32>vx, <f32>(vy - 50)));
                m.path.lineTo(Vector.xy(<f32>(vx + 24), <f32>(vy - 12)));
                m.path.close();
                m.paint.color = hullCol;
                renderer.drawPath(m.path, m.paint);
            }

            let lampAlpha = <i32>clamp((140.0 + vis * 115.0) * alphaScale, 0.0, 255.0);
            this.drawCircle(renderer, vx - 8, vy - 10, 2.8, Color.rgba(255, 208, 114, lampAlpha));
            this.drawCircle(renderer, vx + 4, vy - 10, 2.8, Color.rgba(255, 208, 114, lampAlpha));
            let mastCol = v.lost
                ? Color.rgba(255, 80, 72, lampAlpha)
                : (v.rescued ? Color.rgba(115, 250, 195, 245) : Color.rgba(255, 175, 92, lampAlpha));
            this.drawCircle(renderer, vx, vy - 42, 4.0, mastCol);
        }

    }


    // ---------- Clarity UI ----------

    // Draw text with its top-left at (x, y). align: 0 left, 1 centre, 2 right (x is the anchor).
    drawLabel(renderer: Renderer, text: string, x: f64, y: f64, size: f64, color: Color, align: i32 = 0): f64 {
        let f = this.font;
        if (f == null || text.length == 0) return 0.0;
        let style = new TextRunStyle(f);
        style.size = <f32>size;
        this.labelPaint.color = color;
        this.labelPaint.style = PaintStyle.fill;
        style.paint = this.labelPaint;
        this.label.clear();
        this.label.append(text, style);
        let b = this.label.bounds();
        let tw = <f64>(b.v1.x - b.v0.x);
        let dx = x;
        if (align == 1) dx = x - tw * 0.5;
        if (align == 2) dx = x - tw;
        renderer.save();
        renderer.transform(Mat2D.withTranslation(<f32>(dx - <f64>b.v0.x), <f32>y));
        this.label.draw(renderer);
        renderer.restore();
        return tw;
    }

    labelWidth(text: string, size: f64): f64 {
        let f = this.font;
        if (f == null) return 0.0;
        let style = new TextRunStyle(f);
        style.size = <f32>size;
        this.label.clear();
        this.label.append(text, style);
        let b = this.label.bounds();
        return <f64>(b.v1.x - b.v0.x);
    }

    drawRoundRect(renderer: Renderer, x: f64, y: f64, w: f64, h: f64, r: f64, color: Color, stroke: bool = false, thick: f32 = 3.0): void {
        let sl = this.nextSlot();
        let rr = Math.min(r, Math.min(w, h) * 0.5);
        let k = 0.5523 * rr;
        sl.path.moveTo(Vector.xy(<f32>(x + rr), <f32>y));
        sl.path.lineTo(Vector.xy(<f32>(x + w - rr), <f32>y));
        sl.path.cubicTo(Vector.xy(<f32>(x + w - rr + k), <f32>y), Vector.xy(<f32>(x + w), <f32>(y + rr - k)), Vector.xy(<f32>(x + w), <f32>(y + rr)));
        sl.path.lineTo(Vector.xy(<f32>(x + w), <f32>(y + h - rr)));
        sl.path.cubicTo(Vector.xy(<f32>(x + w), <f32>(y + h - rr + k)), Vector.xy(<f32>(x + w - rr + k), <f32>(y + h)), Vector.xy(<f32>(x + w - rr), <f32>(y + h)));
        sl.path.lineTo(Vector.xy(<f32>(x + rr), <f32>(y + h)));
        sl.path.cubicTo(Vector.xy(<f32>(x + rr - k), <f32>(y + h)), Vector.xy(<f32>x, <f32>(y + h - rr + k)), Vector.xy(<f32>x, <f32>(y + h - rr)));
        sl.path.lineTo(Vector.xy(<f32>x, <f32>(y + rr)));
        sl.path.cubicTo(Vector.xy(<f32>x, <f32>(y + rr - k)), Vector.xy(<f32>(x + rr - k), <f32>y), Vector.xy(<f32>(x + rr), <f32>y));
        sl.path.close();
        sl.paint.color = color;
        sl.paint.style = stroke ? PaintStyle.stroke : PaintStyle.fill;
        sl.paint.thickness = thick;
        renderer.drawPath(sl.path, sl.paint);
    }

    // A SHORT symbol (filled circle) or LONG symbol (rounded bar), centred at (cx, cy).
    drawSymbol(renderer: Renderer, sym: i32, cx: f64, cy: f64, size: f64, color: Color): void {
        if (sym == SYM_DOT) {
            this.drawCircle(renderer, cx, cy, size * 0.5, color);
        } else {
            this.drawRoundRect(renderer, cx - size * 1.15, cy - size * 0.36, size * 2.3, size * 0.72, size * 0.36, color);
        }
    }

    drawTick(renderer: Renderer, cx: f64, cy: f64, size: f64, color: Color): void {
        let sl = this.nextSlot();
        sl.path.moveTo(Vector.xy(<f32>(cx - size * 0.5), <f32>cy));
        sl.path.lineTo(Vector.xy(<f32>(cx - size * 0.12), <f32>(cy + size * 0.38)));
        sl.path.lineTo(Vector.xy(<f32>(cx + size * 0.55), <f32>(cy - size * 0.42)));
        sl.paint.color = color;
        sl.paint.style = PaintStyle.stroke;
        sl.paint.thickness = <f32>(size * 0.22);
        renderer.drawPath(sl.path, sl.paint);
    }

    // Arrow with its tip at (tx, ty), pointing in direction angle.
    drawArrow(renderer: Renderer, tx: f64, ty: f64, angle: f64, len: f64, color: Color): void {
        let cx = Math.cos(angle);
        let cy = Math.sin(angle);
        let bx = tx - cx * len;
        let by = ty - cy * len;
        let head = len * 0.42;
        let sl = this.nextSlot();
        sl.path.moveTo(Vector.xy(<f32>bx, <f32>by));
        sl.path.lineTo(Vector.xy(<f32>(tx - cx * head * 0.8), <f32>(ty - cy * head * 0.8)));
        sl.paint.color = Color.rgba(4, 8, 16, 220);
        sl.paint.style = PaintStyle.stroke;
        sl.paint.thickness = <f32>(len * 0.26);
        renderer.drawPath(sl.path, sl.paint);
        let s2 = this.nextSlot();
        s2.path.moveTo(Vector.xy(<f32>bx, <f32>by));
        s2.path.lineTo(Vector.xy(<f32>(tx - cx * head * 0.8), <f32>(ty - cy * head * 0.8)));
        s2.paint.color = color;
        s2.paint.style = PaintStyle.stroke;
        s2.paint.thickness = <f32>(len * 0.15);
        renderer.drawPath(s2.path, s2.paint);
        let s3 = this.nextSlot();
        s3.path.moveTo(Vector.xy(<f32>tx, <f32>ty));
        s3.path.lineTo(Vector.xy(<f32>(tx - cx * head - cy * head * 0.62), <f32>(ty - cy * head + cx * head * 0.62)));
        s3.path.lineTo(Vector.xy(<f32>(tx - cx * head + cy * head * 0.62), <f32>(ty - cy * head - cx * head * 0.62)));
        s3.path.close();
        s3.paint.color = color;
        renderer.drawPath(s3.path, s3.paint);
    }

    symWord(sym: i32): string {
        return sym == SYM_DOT ? "DOT" : "DASH";
    }

    // The ship the player is working on: the one under the light, else the nearest calling one.
    focusVessel(): Vessel? {
        let t = this.findSignalTarget();
        if (t != null) return t;
        if (this.lockIdx >= 0 && this.lockIdx < this.vessels.length) {
            let v = this.vessels[this.lockIdx];
            if (v.active && !v.rescued && !v.lost) return v;
        }
        for (let i = 0; i < this.vessels.length; i++) {
            let v = this.vessels[i];
            if (v.active && !v.rescued && !v.lost) return v;
        }
        return null;
    }

    patternWords(v: Vessel): string {
        let out = "";
        for (let i = 0; i < v.patLen; i++) {
            if (i > 0) out += (i == v.patLen - 1) ? " then " : ", ";
            out += this.symWord(this.getVesselPatternAt(v, i));
        }
        return out;
    }

    remainingWords(v: Vessel): string {
        let out = "";
        for (let i = v.matched; i < v.patLen; i++) {
            if (i > v.matched) out += ", ";
            out += this.symWord(this.getVesselPatternAt(v, i));
        }
        return out;
    }

    formatClock(secs: f64): string {
        let t = <i32>Math.ceil(Math.max(0.0, secs));
        let m = t / 60;
        let r = t % 60;
        return m.toString() + ":" + (r < 10 ? "0" : "") + r.toString();
    }

    drawClarityUi(renderer: Renderer): void {
        let w = this.width;
        let h = this.height;
        let pulse = 0.5 + 0.5 * Math.sin(this.elapsed * 4.2);

        if (this.phase == PHASE_TITLE) {
            // Big plain-language start prompt under the title card.
            let msg = "TAP ANYWHERE TO START";
            let tw = this.labelWidth(msg, 40.0);
            this.drawRoundRect(renderer, w * 0.5 - tw * 0.5 - 34.0, 372.0, tw + 68.0, 70.0, 18.0, Color.rgba(4, 8, 16, <i32>(190.0 + 50.0 * pulse)));
            this.drawLabel(renderer, msg, w * 0.5, 384.0, 40.0, Color.rgba(255, 236, 180, 255), 1);
            let sub = "Guide ships safely past the reef with your lighthouse";
            let sw = this.labelWidth(sub, 30.0);
            this.drawRoundRect(renderer, w * 0.5 - sw * 0.5 - 22.0, 456.0, sw + 44.0, 50.0, 14.0, Color.rgba(4, 8, 16, 200));
            this.drawLabel(renderer, sub, w * 0.5, 464.0, 30.0, Color.rgba(235, 242, 252, 255), 1);
            this.drawLabel(renderer, "Sound on", w - 28.0, 20.0, 24.0, Color.rgba(244, 208, 132, 230), 2);
            return;
        }

        // ---- Top band: chapter + ships saved, the goal, and the current prompt ----
        let band = this.nextSlot();
        band.path.moveTo(Vector.xy(0, 0));
        band.path.lineTo(Vector.xy(<f32>w, 0));
        band.path.lineTo(Vector.xy(<f32>w, 150.0));
        band.path.lineTo(Vector.xy(0, 150.0));
        band.path.close();
        band.paint.gradient = Gradient.linear(
            Vector.xy(0, 0),
            Vector.xy(0, 150.0),
            [
                GradientStop(0.0, Color.rgba(3, 6, 12, 246)),
                GradientStop(0.86, Color.rgba(3, 6, 12, 236)),
                GradientStop(1.0, Color.rgba(3, 6, 12, 0)),
            ],
        );
        renderer.drawPath(band.path, band.paint);

        let chName = "";
        if (this.phase == PHASE_DAWN) chName = "CHAPTER V  -  DAWN";
        else if (this.chapter == 1) chName = this.tutorialActive() ? "CHAPTER I  -  FIRST SHIP" : "CHAPTER I  -  SS ALDERNEY";
        else if (this.chapter == 2) chName = "CHAPTER II  -  THE SINGING POD";
        else if (this.chapter == 3) chName = "CHAPTER III  -  BLACK GULL";
        else chName = "CHAPTER IV  -  THE SPLIT HORIZON";
        this.drawLabel(renderer, chName, 28.0, 8.0, 24.0, Color.rgba(214, 196, 150, 255));
        this.drawLabel(renderer, "SHIPS SAVED: " + this.savedCount.toString() + " OF 5", w - 28.0, 8.0, 24.0, Color.rgba(244, 208, 132, 255), 2);

        let goal = "GOAL: Point your light at a ship, then copy its DOT and DASH signal";
        if (this.phase == PHASE_DAWN) goal = "The storm is over. See how many ships you saved.";
        this.drawLabel(renderer, goal, w * 0.5, 38.0, 32.0, Color.rgba(255, 244, 214, 255), 1);

        let fv = this.focusVessel();
        let prompt = "";
        let promptCol = Color.rgba(255, 255, 255, 255);
        if (this.phase == PHASE_PLAYING) {
            if (this.tut == 1) {
                prompt = "STEP 1: Drag your finger across the sea to point the light at the ship";
                promptCol = Color.rgba(255, 226, 140, 255);
            } else if (this.tut == 2) {
                prompt = fv != null ? ("Ships talk in Morse code. This ship calls: " + this.patternWords(fv) + ". Copy it.") : "STEP 2";
                promptCol = Color.rgba(255, 226, 140, 255);
            } else if (this.wrongTimer > 0.0) {
                prompt = "That was " + this.symWord(this.wrongGot) + " - the ship needs " + this.symWord(this.wrongExpected) + ". Try again.";
                promptCol = Color.rgba(255, 128, 112, 255);
            } else if (this.tut == 3) {
                prompt = "STEP 3: Press the DOT button";
                promptCol = Color.rgba(255, 226, 140, 255);
            } else if (this.tut == 4) {
                prompt = "STEP 4: Now press the DASH button";
                promptCol = Color.rgba(255, 226, 140, 255);
            } else if (fv != null && !this.beamOnShip) {
                prompt = this.chapter == 4 ? "Find a ship - drag the light across the sea" : "Find the ship - drag the light across the sea";
                promptCol = Color.rgba(190, 226, 255, 255);
            } else if (fv != null) {
                prompt = "Now copy: " + this.remainingWords(fv);
                promptCol = Color.rgba(160, 255, 205, 255);
            }
        } else if (this.phase == PHASE_CHAPTER_CLEAR) {
            if (this.tut == 5) {
                prompt = "Save as many ships as you can before they hit the reef. 5 ships, 3 endings.";
                promptCol = Color.rgba(255, 226, 140, 255);
            } else {
                let anyLost = false;
                for (let i = 0; i < this.vessels.length; i++) {
                    if (this.vessels[i].active && this.vessels[i].lost) anyLost = true;
                }
                prompt = anyLost ? "Next chapter coming up..." : "Well done! Next chapter coming up...";
            }
        } else if (this.phase == PHASE_DAWN) {
            prompt = this.phaseTimer > 1.8 ? "Tap anywhere to play again" : "";
        }
        let pSize = 36.0;
        let pW = this.labelWidth(prompt, pSize);
        if (pW > w - 48.0) pSize = pSize * (w - 48.0) / pW;
        this.drawLabel(renderer, prompt, w * 0.5, 86.0, pSize, promptCol, 1);

        // ---- Per-ship: code plate, danger bar, help arrow ----
        if (this.phase == PHASE_PLAYING || this.phase == PHASE_CHAPTER_CLEAR) {
            for (let i = 0; i < this.vessels.length; i++) {
                let v = this.vessels[i];
                if (!v.active) continue;
                let vx = v.x * w;
                let bob = Math.sin(this.elapsed * 2.4 + v.startX * 12.0) * 4.2;
                let vy = v.y * h + bob;
                if (v.rescued) {
                    if (v.sailAway < 3.0) this.drawLabel(renderer, "SAVED!", vx, vy - 120.0, 34.0, Color.rgba(140, 255, 200, 255), 1);
                    continue;
                }
                if (v.lost) {
                    this.drawLabel(renderer, "LOST", vx, vy - 110.0, 32.0, Color.rgba(255, 110, 96, 255), 1);
                    continue;
                }
                if (this.phase != PHASE_PLAYING) continue;

                // Code plate above the ship
                let gap = 50.0;
                let totalW = (<f64>v.patLen - 1.0) * gap;
                let plateW = Math.max(totalW + 64.0, 150.0);
                let plateTop = vy - 150.0;
                let plateH = 50.0;
                let highlight = this.tut == 2;
                if (highlight) {
                    this.drawRoundRect(renderer, vx - plateW * 0.5 - 7.0 - 4.0 * pulse, plateTop - 7.0 - 4.0 * pulse, plateW + 14.0 + 8.0 * pulse, plateH + 14.0 + 8.0 * pulse, 16.0, Color.rgba(255, 214, 110, <i32>(120.0 + 120.0 * pulse)), true, 5.0);
                }
                this.drawRoundRect(renderer, vx - plateW * 0.5, plateTop, plateW, plateH, 12.0, Color.rgba(3, 6, 12, 240));
                this.drawRoundRect(renderer, vx - plateW * 0.5, plateTop, plateW, plateH, 12.0, Color.rgba(236, 206, 140, 235), true, 3.0);
                let cy = plateTop + plateH * 0.5;
                for (let k = 0; k < v.patLen; k++) {
                    let sym = this.getVesselPatternAt(v, k);
                    let px = vx - totalW * 0.5 + <f64>k * gap;
                    if (k < v.matched) {
                        this.drawSymbol(renderer, sym, px, cy, 24.0, Color.rgba(110, 240, 180, 255));
                        this.drawTick(renderer, px + 16.0, plateTop + 10.0, 16.0, Color.rgba(110, 240, 180, 255));
                    } else if (k == v.matched) {
                        this.drawCircle(renderer, px, cy, 22.0 + 3.0 * pulse, Color.rgba(255, 214, 110, <i32>(90.0 + 90.0 * pulse)));
                        this.drawSymbol(renderer, sym, px, cy, 30.0, Color.rgba(255, 236, 170, 255));
                    } else {
                        this.drawSymbol(renderer, sym, px, cy, 24.0, Color.rgba(190, 214, 240, 235));
                    }
                }

                // Danger bar: "Reef in 0:42"
                let barTop = plateTop + plateH + 8.0;
                let barW = Math.max(plateW, 190.0);
                this.drawRoundRect(renderer, vx - barW * 0.5, barTop, barW, 34.0, 9.0, Color.rgba(3, 6, 12, 232));
                if (this.tutorialActive()) {
                    this.drawLabel(renderer, "Practice - no time limit", vx, barTop + 3.0, 22.0, Color.rgba(190, 226, 255, 255), 1);
                } else {
                    let left = Math.max(0.0, v.maxDanger - v.dangerTimer);
                    let frac = clamp(left / v.maxDanger, 0.0, 1.0);
                    let col = frac < 0.3 ? Color.rgba(255, 96, 84, 255) : Color.rgba(248, 202, 110, 255);
                    this.drawRoundRect(renderer, vx - barW * 0.5 + 4.0, barTop + 26.0, (barW - 8.0) * frac, 5.0, 2.5, col);
                    this.drawLabel(renderer, "Reef in " + this.formatClock(left), vx, barTop + 1.0, 22.0, col, 1);
                }

                // Help arrow when this ship is not lit
                let isFocus = this.lockIdx == i;
                if (isFocus && !this.beamOnShip && v.illumination < 0.5 && this.tut != 1) {
                    let lx = w * 0.5;
                    let ly = h * 0.72;
                    let toShip = Math.atan2(vy - ly, vx - lx);
                    let side = toShip < this.beamAngle ? -1.0 : 1.0; // -1 ship is left of beam
                    let bobA = Math.sin(this.elapsed * 5.0) * 10.0;
                    let ax = vx - side * (plateW * 0.5 + 70.0 + bobA);
                    let ay = cy;
                    // arrow points toward the ship (opposite of side)
                    let ang = side < 0.0 ? 3.14159265 : 0.0;
                    this.drawArrow(renderer, ax - side * 0.0, ay, ang, 64.0, Color.rgba(255, 226, 140, 255));
                    let word = "SHIP";
                    this.drawLabel(renderer, word, ax + side * 40.0, ay - 52.0, 24.0, Color.rgba(255, 236, 180, 255), 1);
                }
            }
        }

        // ---- Bottom: SHORT button, code strip, LONG button ----
        if (this.phase == PHASE_PLAYING || this.phase == PHASE_CHAPTER_CLEAR) {
            let by = this.buttonCenterY();
            for (let b = 0; b < 2; b++) {
                let cx = this.buttonCenterX(b);
                let flash = b == SYM_DOT ? this.shortFlash : this.longFlash;
                let want = false;
                if (this.phase == PHASE_PLAYING && fv != null && this.beamOnShip) {
                    want = this.getVesselPatternAt(fv, fv.matched) == b;
                }
                if (this.tut == 1 || this.tut == 2) want = false;
                if (this.tut == 3) want = b == SYM_DOT;
                if (this.tut == 4) want = b == SYM_DASH;
                let bw = 290.0;
                let bh = 124.0;
                let x0 = cx - bw * 0.5;
                let y0 = by - bh * 0.5;
                if (want) {
                    let g = 6.0 + 8.0 * pulse;
                    this.drawRoundRect(renderer, x0 - g, y0 - g, bw + 2.0 * g, bh + 2.0 * g, 26.0, Color.rgba(255, 214, 110, <i32>(110.0 + 130.0 * pulse)), true, 6.0);
                }
                let fill = flash > 0.05 ? Color.rgba(255, 226, 140, 255) : Color.rgba(16, 24, 40, 246);
                this.drawRoundRect(renderer, x0, y0, bw, bh, 22.0, fill);
                this.drawRoundRect(renderer, x0, y0, bw, bh, 22.0, Color.rgba(226, 184, 104, 255), true, 4.0);
                let ink = flash > 0.05 ? Color.rgba(20, 24, 34, 255) : Color.rgba(255, 240, 205, 255);
                this.drawSymbol(renderer, b, cx, by - 22.0, 40.0, ink);
                this.drawLabel(renderer, b == SYM_DOT ? "DOT" : "DASH", cx, by + 8.0, 40.0, ink, 1);
            }

            // Code strip in the bottom centre
            let sx = w * 0.5;
            let sy = h - 78.0;
            let stripW = 470.0;
            let stripH = 128.0;
            this.drawRoundRect(renderer, sx - stripW * 0.5, sy - stripH * 0.5, stripW, stripH, 18.0, Color.rgba(3, 6, 12, 238));
            this.drawRoundRect(renderer, sx - stripW * 0.5, sy - stripH * 0.5, stripW, stripH, 18.0, Color.rgba(150, 130, 90, 220), true, 2.5);
            if (this.phase == PHASE_PLAYING && fv != null) {
                let head = this.beamOnShip ? (fv.name + " IS CALLING:") : "POINT YOUR LIGHT AT A SHIP";
                this.drawLabel(renderer, head, sx, sy - stripH * 0.5 + 8.0, 24.0, Color.rgba(214, 226, 244, 255), 1);
                let gap = 92.0;
                let totalW = (<f64>fv.patLen - 1.0) * gap;
                let rowY = sy + 16.0;
                for (let k = 0; k < fv.patLen; k++) {
                    let sym = this.getVesselPatternAt(fv, k);
                    let px = sx - totalW * 0.5 + <f64>k * gap;
                    if (k < fv.matched) {
                        this.drawSymbol(renderer, sym, px, rowY - 8.0, 34.0, Color.rgba(110, 240, 180, 255));
                        this.drawTick(renderer, px, rowY + 30.0, 22.0, Color.rgba(110, 240, 180, 255));
                    } else if (k == fv.matched) {
                        this.drawRoundRect(renderer, px - 42.0, rowY - 36.0, 84.0, 58.0, 12.0, Color.rgba(255, 214, 110, <i32>(50.0 + 60.0 * pulse)));
                        this.drawRoundRect(renderer, px - 42.0, rowY - 36.0, 84.0, 58.0, 12.0, Color.rgba(255, 224, 140, 255), true, 3.5);
                        this.drawSymbol(renderer, sym, px, rowY - 8.0, 40.0, Color.rgba(255, 240, 190, 255));
                        this.drawLabel(renderer, this.symWord(sym), px, rowY + 22.0, 20.0, Color.rgba(255, 230, 160, 255), 1);
                    } else {
                        this.drawSymbol(renderer, sym, px, rowY - 8.0, 34.0, Color.rgba(186, 208, 234, 240));
                        this.drawLabel(renderer, this.symWord(sym), px, rowY + 22.0, 20.0, Color.rgba(186, 208, 234, 220), 1);
                    }
                }
            } else {
                this.drawLabel(renderer, "DOT = a short flash", sx, sy - 40.0, 24.0, Color.rgba(214, 226, 244, 255), 1);
                this.drawLabel(renderer, "DASH = a long flash", sx, sy - 4.0, 24.0, Color.rgba(214, 226, 244, 255), 1);
            }
        }

        // ---- Tutorial AIM: big pulsing arrow toward the ship ----
        if (this.tut == 1 && this.phase == PHASE_PLAYING) {
            let v = this.vessels[0];
            let vx = v.x * w;
            let vy = v.y * h;
            let bobA = Math.sin(this.elapsed * 5.0) * 12.0;
            this.drawArrow(renderer, vx + 120.0 + bobA, vy + 70.0, 3.14159265, 110.0, Color.rgba(255, 226, 140, 255));
            let msg = "Drag to point the light at the ship";
            let tw = this.labelWidth(msg, 38.0);
            let mx = vx + 250.0 + tw * 0.5;
            this.drawRoundRect(renderer, mx - tw * 0.5 - 20.0, vy + 44.0, tw + 40.0, 58.0, 14.0, Color.rgba(3, 6, 12, 230));
            this.drawLabel(renderer, msg, mx, vy + 52.0, 38.0, Color.rgba(255, 236, 180, 255), 1);
        }

        // ---- Banners ----
        if (this.bannerTimer > 0.0 && this.phase != PHASE_TITLE) {
            let txt = this.bannerText;
            let size = 64.0;
            let tw = this.labelWidth(txt, size);
            let a = <i32>(clamp(this.bannerTimer * 2.0, 0.0, 1.0) * 255.0);
            let cyb = 250.0;
            this.drawRoundRect(renderer, w * 0.5 - tw * 0.5 - 44.0, cyb - 52.0, tw + 88.0, 104.0, 20.0, Color.rgba(3, 6, 12, <i32>(<f64>a * 0.9)));
            let col = this.bannerGood ? Color.rgba(140, 255, 200, a) : Color.rgba(255, 110, 96, a);
            this.drawRoundRect(renderer, w * 0.5 - tw * 0.5 - 44.0, cyb - 52.0, tw + 88.0, 104.0, 20.0, col, true, 4.0);
            this.drawLabel(renderer, txt, w * 0.5, cyb - 40.0, size, col, 1);
        }
    }

    override draw(renderer: Renderer): void {
        this.poolIdx = 0;
        let w = this.width;
        let h = this.height;
        let horizonY = h * 0.54;
        let dawn = this.dawnProgress;
        let flash = this.lightningFlash;

        // 1. Silky-Smooth Atmospheric Sky Gradient
        let skyTop = lerpColor(6 + flash * 90, 12 + flash * 100, 26 + flash * 120, 26, 36, 68, dawn);
        let skyMid = lerpColor(14 + flash * 100, 26 + flash * 110, 48 + flash * 125, 146, 78, 72, dawn);
        let skyHor = lerpColor(22 + flash * 110, 44 + flash * 115, 72 + flash * 120, 248, 178, 94, dawn);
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

        // Veiled Storm Moon or Rising Golden Dawn Sun
        if (dawn < 0.85) {
            let mAlpha = <i32>((1.0 - dawn) * 165.0);
            this.drawCircle(renderer, w * 0.78, h * 0.17, 78.0, Color.rgba(140, 180, 220, mAlpha / 5));
            this.drawCircle(renderer, w * 0.78, h * 0.17, 38.0, Color.rgba(180, 212, 240, mAlpha / 3));
            this.drawCircle(renderer, w * 0.78, h * 0.17, 17.0, Color.rgba(232, 242, 255, mAlpha));
        }
        if (dawn > 0.05) {
            let sunY = lerp(horizonY + 32.0, horizonY - 48.0, dawn);
            this.drawCircle(renderer, w * 0.5, sunY, 165.0, Color.rgba(255, 188, 92, <i32>(dawn * 68.0)));
            this.drawCircle(renderer, w * 0.5, sunY, 88.0, Color.rgba(255, 214, 130, <i32>(dawn * 120.0)));
            this.drawCircle(renderer, w * 0.5, sunY, 40.0, Color.rgba(255, 244, 202, <i32>(dawn * 240.0)));
        }

        // Soft drifting storm clouds: wide flat ellipses in faint layers, no hard discs
        for (let i = 0; i < 6; i++) {
            let cx = ((<f64>i * 0.21 + this.elapsed * (0.007 + <f64>i * 0.0018)) % 1.35 - 0.18) * w;
            let cy = h * (0.10 + <f64>(i % 3) * 0.085);
            let base = clamp((1.0 - dawn * 0.65), 0.0, 1.0);
            let rx = 190.0 + <f64>(i * 16);
            let ry = 34.0 + <f64>(i % 3) * 6.0;
            this.drawEllipse(renderer, cx, cy, rx * 1.25, ry * 1.6, Color.rgba(10, 18, 34, <i32>(16.0 * base)));
            this.drawEllipse(renderer, cx + 30.0, cy + 4.0, rx, ry * 1.2, Color.rgba(11, 20, 36, <i32>(20.0 * base)));
            this.drawEllipse(renderer, cx + 60.0, cy + 8.0, rx * 0.7, ry * 0.8, Color.rgba(12, 22, 38, <i32>(22.0 * base)));
        }

        // Forked Lightning Bolt + Branch
        if (flash > 0.15) {
            let lxBolt = this.lightningX * w;
            let bolt = this.nextSlot();
            bolt.path.moveTo(Vector.xy(<f32>lxBolt, <f32>(h * 0.18)));
            bolt.path.lineTo(Vector.xy(<f32>(lxBolt - 24), <f32>(h * 0.28)));
            bolt.path.lineTo(Vector.xy(<f32>(lxBolt + 16), <f32>(h * 0.39)));
            bolt.path.lineTo(Vector.xy(<f32>(lxBolt - 12), <f32>horizonY));
            bolt.paint.style = PaintStyle.stroke;
            bolt.paint.thickness = 3.6;
            bolt.paint.color = Color.rgba(225, 244, 255, <i32>(flash * 245.0));
            renderer.drawPath(bolt.path, bolt.paint);

            let branch = this.nextSlot();
            branch.path.moveTo(Vector.xy(<f32>(lxBolt - 24), <f32>(h * 0.28)));
            branch.path.lineTo(Vector.xy(<f32>(lxBolt - 54), <f32>(h * 0.40)));
            branch.paint.style = PaintStyle.stroke;
            branch.paint.thickness = 2.0;
            branch.paint.color = Color.rgba(205, 232, 255, <i32>(flash * 190.0));
            renderer.drawPath(branch.path, branch.paint);
        }

        // 2. Smooth Ocean Gradient + Dawn Golden Sun Reflection Path
        let seaTop = lerpColor(14, 30, 52, 142, 104, 84, dawn);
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

        if (dawn > 0.1) {
            for (let k = 0; k < 5; k++) {
                let ry = horizonY + 12.0 + <f64>k * 24.0;
                let rw = 95.0 - <f64>k * 12.0 + Math.sin(this.elapsed * 2.5 + <f64>k) * 14.0;
                this.drawEllipse(renderer, w * 0.5, ry, rw, 3.2, Color.rgba(255, 224, 148, <i32>(dawn * 110.0)));
            }
        }

        this.drawRect(renderer, 0, horizonY - 2, w, 5, lerpColor(85, 135, 175, 255, 218, 150, dawn, 60.0));

        // 3. Sweeping Volumetric Fresnel Lighthouse Beam
        let lx = w * 0.5;
        let ly = h * 0.72;
        let beamLen = Math.max(w, h) * 0.96;
        let oilFlicker = this.chapter == 4 ? (0.94 + Math.sin(this.elapsed * 22.0) * 0.06) : 1.0;
        let shutterBoost = (this.shutterPressed ? 1.44 : (1.0 + this.shutterFlare * 0.58)) * oilFlicker;
        let bxEnd = lx + Math.cos(this.beamAngle) * beamLen;
        let byEnd = ly + Math.sin(this.beamAngle) * beamLen;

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
                GradientStop(0.0, Color.rgba(255, 218, 130, <i32>clamp(118.0 * shutterBoost, 0.0, 205.0))),
                GradientStop(0.45, Color.rgba(255, 202, 108, <i32>clamp(48.0 * shutterBoost, 0.0, 115.0))),
                GradientStop(1.0, Color.rgba(255, 190, 95, 0)),
            ],
        );
        renderer.drawPath(b1.path, b1.paint);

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
                GradientStop(0.0, Color.rgba(255, 240, 185, <i32>clamp(168.0 * shutterBoost, 0.0, 238.0))),
                GradientStop(0.55, Color.rgba(255, 220, 135, <i32>clamp(74.0 * shutterBoost, 0.0, 148.0))),
                GradientStop(1.0, Color.rgba(255, 205, 115, 0)),
            ],
        );
        renderer.drawPath(b2.path, b2.paint);

        let b3 = this.nextSlot();
        b3.path.moveTo(Vector.xy(<f32>lx, <f32>ly));
        b3.path.lineTo(Vector.xy(<f32>(lx + Math.cos(this.beamAngle - 0.028) * beamLen * 0.85), <f32>(ly + Math.sin(this.beamAngle - 0.028) * beamLen * 0.85)));
        b3.path.lineTo(Vector.xy(<f32>(lx + Math.cos(this.beamAngle + 0.028) * beamLen * 0.85), <f32>(ly + Math.sin(this.beamAngle + 0.028) * beamLen * 0.85)));
        b3.path.close();
        b3.paint.gradient = Gradient.linear(
            Vector.xy(<f32>lx, <f32>ly),
            Vector.xy(<f32>bxEnd, <f32>byEnd),
            [
                GradientStop(0.0, Color.rgba(255, 252, 230, <i32>clamp(220.0 * shutterBoost, 0.0, 255.0))),
                GradientStop(0.5, Color.rgba(255, 236, 170, <i32>clamp(88.0 * shutterBoost, 0.0, 155.0))),
                GradientStop(1.0, Color.rgba(255, 225, 145, 0)),
            ],
        );
        renderer.drawPath(b3.path, b3.paint);

        // 4. Drifting Fog Banks that Warm & Glow When Struck by the Fresnel Beam!
        for (let i = 0; i < this.fogs.length; i++) {
            let f = this.fogs[i];
            let fx = f.x * w;
            let fy = f.y * h;
            let fa = Math.atan2(fy - ly, fx - lx);
            let fIllum = clamp(1.0 - Math.abs(fa - this.beamAngle) / 0.28, 0.0, 1.0);
            let fogAlpha = (1.0 - dawn * 0.72) * (24.0 + fIllum * 38.0);
            let fogCol = lerpColor(95, 128, 162, 255, 218, 142, fIllum * 0.85, fogAlpha);
            this.drawEllipse(renderer, fx, fy, f.radiusX, f.radiusY, fogCol);
        }

        // Jagged Reef Teeth Silhouettes (West & East reefs)
        let reefCol = Color.rgba(10, 15, 24, 248);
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

        // 5. Vessels
        if (this.phase == PHASE_TITLE) {
            let tv = new Vessel();
            tv.kind = KIND_STEAMER;
            tv.x = 0.24;
            tv.y = 0.53;
            tv.illumination = 0.85;
            this.drawVesselSilhouette(renderer, tv, 0.0);
            let rp = (this.elapsed * 0.45) % 1.0;
            this.drawCircle(renderer, tv.x * w, tv.y * h, 26.0 + rp * 72.0, Color.rgba(130, 224, 255, <i32>((1.0 - rp) * 165.0)), true, 2.5);
            this.drawCircle(renderer, tv.x * w, tv.y * h, 52.0 + rp * 48.0, Color.rgba(255, 212, 128, <i32>((1.0 - rp) * 95.0)), true, 1.5);
        } else if (this.phase == PHASE_DAWN) {
            let count = this.savedCount;
            for (let i = 0; i < count; i++) {
                let dv = new Vessel();
                dv.kind = i % 5;
                dv.x = ((0.14 + <f64>i * 0.17 + this.elapsed * 0.014) % 0.82) + 0.09;
                dv.y = 0.52 + <f64>(i % 2) * 0.03;
                dv.illumination = 0.92;
                dv.rescued = true;
                this.drawVesselSilhouette(renderer, dv, dawn);
            }
        } else {
            for (let i = 0; i < this.vessels.length; i++) {
                let v = this.vessels[i];
                if (v.active && (!v.lost || v.sinkProgress < 0.98)) {
                    this.drawVesselSilhouette(renderer, v, dawn);
                }
            }
        }

        // 6. Signal Flares (Emerald-Gold on Rescue, Crimson on Reef Loss)
        for (let i = 0; i < this.flares.length; i++) {
            let fl = this.flares[i];
            if (!fl.active) continue;
            let p = fl.age / fl.maxAge;
            let alpha = <i32>((1.0 - p) * 245.0);
            let fx = fl.x * w;
            let fy = fl.y * h;
            let haloCol = fl.isRescue ? Color.rgba(120, 250, 195, alpha / 3) : Color.rgba(255, 85, 75, alpha / 3);
            let coreCol = fl.isRescue ? Color.rgba(215, 255, 232, alpha) : Color.rgba(255, 165, 145, alpha);
            this.drawCircle(renderer, fx, fy, 18.0 * (1.0 - p * 0.4), haloCol);
            this.drawCircle(renderer, fx, fy, 5.5 * (1.0 - p * 0.3), coreCol);
        }

        // 7. Diegetic Acoustic Signal Rings
        for (let i = 0; i < this.rings.length; i++) {
            let ring = this.rings[i];
            if (!ring.active) continue;
            let p = ring.age / ring.maxAge;
            let radius = 16.0 + p * (ring.isDash ? 118.0 : 70.0);
            let alpha = <i32>((1.0 - p) * (1.0 - p) * 230.0);
            let col = ring.isDistress
                ? Color.rgba(255, 102, 88, alpha)
                : (ring.isWarm
                    ? Color.rgba(255, 218, 122, alpha)
                    : (ring.isDash ? Color.rgba(128, 226, 255, alpha) : Color.rgba(185, 240, 255, alpha)));
            this.drawCircle(renderer, ring.x * w, ring.y * h, radius, col, true, ring.isDash ? 3.5 : 2.0);
        }

        // 8. Animated Layered Foreground Ocean Waves + Foam Crests
        for (let row = 0; row < 3; row++) {
            let wy = h * (0.64 + <f64>row * 0.11);
            let waveSlot = this.nextSlot();
            waveSlot.path.moveTo(Vector.xy(0, <f32>(h + 10)));
            waveSlot.path.lineTo(Vector.xy(0, <f32>wy));
            let steps = 18;
            for (let k = 0; k <= steps; k++) {
                let wx = (<f64>k / <f64>steps) * w;
                let amp = (7.0 + <f64>row * 3.8) * (0.4 + 0.6 * this.stormIntensity);
                let dy = Math.sin(<f64>k * 0.85 + this.elapsed * (1.9 + <f64>row * 0.55) + <f64>row * 2.1) * amp;
                waveSlot.path.lineTo(Vector.xy(<f32>wx, <f32>(wy + dy)));
            }
            waveSlot.path.lineTo(Vector.xy(<f32>w, <f32>(h + 10)));
            waveSlot.path.close();
            let alpha = 165 + row * 30;
            waveSlot.paint.color = lerpColor(7, 17, 32, 24, 38, 56, dawn, <f64>alpha);
            renderer.drawPath(waveSlot.path, waveSlot.paint);

            let foam = this.nextSlot();
            for (let k = 0; k <= steps; k++) {
                let wx = (<f64>k / <f64>steps) * w;
                let amp = (7.0 + <f64>row * 3.8) * (0.4 + 0.6 * this.stormIntensity);
                let dy = Math.sin(<f64>k * 0.85 + this.elapsed * (1.9 + <f64>row * 0.55) + <f64>row * 2.1) * amp;
                if (k == 0) foam.path.moveTo(Vector.xy(<f32>wx, <f32>(wy + dy)));
                else foam.path.lineTo(Vector.xy(<f32>wx, <f32>(wy + dy)));
            }
            foam.paint.style = PaintStyle.stroke;
            foam.paint.thickness = 1.7;
            foam.paint.color = lerpColor(138, 190, 224, 255, 222, 160, dawn, 56.0);
            renderer.drawPath(foam.path, foam.paint);
        }

        // 9. Victorian Sea-Stack Headland, Crashing Sea Spray & Detailed Lighthouse Tower
        let cliff = this.nextSlot();
        cliff.path.moveTo(Vector.xy(<f32>(lx - 158), <f32>h));
        cliff.path.lineTo(Vector.xy(<f32>(lx - 98), <f32>(h * 0.89)));
        cliff.path.lineTo(Vector.xy(<f32>(lx - 44), <f32>(h * 0.855)));
        cliff.path.lineTo(Vector.xy(<f32>(lx + 46), <f32>(h * 0.855)));
        cliff.path.lineTo(Vector.xy(<f32>(lx + 106), <f32>(h * 0.90)));
        cliff.path.lineTo(Vector.xy(<f32>(lx + 168), <f32>h));
        cliff.path.close();
        cliff.paint.color = Color.rgb(11, 15, 24);
        renderer.drawPath(cliff.path, cliff.paint);

        // Animated crashing sea-spray plumes at base of cliff
        let spray1 = 0.5 + 0.5 * Math.sin(this.elapsed * 2.8);
        let spray2 = 0.5 + 0.5 * Math.sin(this.elapsed * 2.3 + 1.8);
        this.drawEllipse(renderer, lx - 108, h * 0.91 - spray1 * 8.0, 26.0 + spray1 * 12.0, 8.0 + spray1 * 6.0, Color.rgba(190, 222, 245, <i32>(48.0 * this.stormIntensity)));
        this.drawEllipse(renderer, lx + 114, h * 0.92 - spray2 * 7.0, 24.0 + spray2 * 10.0, 7.0 + spray2 * 5.0, Color.rgba(190, 222, 245, <i32>(44.0 * this.stormIntensity)));

        // Tapered stone tower
        let tower = this.nextSlot();
        tower.path.moveTo(Vector.xy(<f32>(lx - 30), <f32>(h * 0.875)));
        tower.path.lineTo(Vector.xy(<f32>(lx - 17), <f32>(ly + 14)));
        tower.path.lineTo(Vector.xy(<f32>(lx + 17), <f32>(ly + 14)));
        tower.path.lineTo(Vector.xy(<f32>(lx + 30), <f32>(h * 0.875)));
        tower.path.close();
        tower.paint.color = Color.rgb(30, 38, 52);
        renderer.drawPath(tower.path, tower.paint);

        // Classic crimson masonry band + subtle stone highlight
        let band = this.nextSlot();
        band.path.moveTo(Vector.xy(<f32>(lx - 24), <f32>(h * 0.825)));
        band.path.lineTo(Vector.xy(<f32>(lx - 21), <f32>(h * 0.785)));
        band.path.lineTo(Vector.xy(<f32>(lx + 21), <f32>(h * 0.785)));
        band.path.lineTo(Vector.xy(<f32>(lx + 24), <f32>(h * 0.825)));
        band.path.close();
        band.paint.color = Color.rgb(122, 44, 48);
        renderer.drawPath(band.path, band.paint);

        // Keeper's warm window slits
        this.drawRect(renderer, lx - 3, h * 0.80, 6, 10, Color.rgba(255, 208, 120, 230));
        this.drawRect(renderer, lx - 3, h * 0.84, 6, 8, Color.rgba(255, 194, 104, 185));

        // Gallery Deck, Iron Railing Posts, Lantern Room & Dome
        this.drawRect(renderer, lx - 27, ly + 10, 54, 6, Color.rgb(44, 54, 72));
        this.drawRect(renderer, lx - 25, ly + 3, 2, 7, Color.rgb(58, 70, 90));
        this.drawRect(renderer, lx + 23, ly + 3, 2, 7, Color.rgb(58, 70, 90));
        this.drawRect(renderer, lx - 25, ly + 3, 50, 2, Color.rgb(58, 70, 90));

        this.drawRect(renderer, lx - 15, ly - 15, 30, 25, Color.rgba(255, 230, 154, 242));
        this.drawRect(renderer, lx - 6, ly - 15, 2, 25, Color.rgb(34, 42, 56));
        this.drawRect(renderer, lx + 4, ly - 15, 2, 25, Color.rgb(34, 42, 56));

        let dome = this.nextSlot();
        dome.path.moveTo(Vector.xy(<f32>(lx - 20), <f32>(ly - 15)));
        dome.path.lineTo(Vector.xy(<f32>lx, <f32>(ly - 35)));
        dome.path.lineTo(Vector.xy(<f32>(lx + 20), <f32>(ly - 15)));
        dome.path.close();
        dome.paint.color = Color.rgb(30, 38, 52);
        renderer.drawPath(dome.path, dome.paint);
        // Lightning rod spire
        this.drawRect(renderer, lx - 1, ly - 44, 2, 10, Color.rgb(150, 168, 192));

        // Layered Fresnel Lantern Halo
        let pulse = 1.0 + Math.sin(this.elapsed * 3.0) * 0.04;
        this.drawCircle(renderer, lx, ly, 60.0 * shutterBoost * pulse, Color.rgba(255, 206, 108, 40));
        this.drawCircle(renderer, lx, ly, 33.0 * shutterBoost * pulse, Color.rgba(255, 224, 145, 76));
        this.drawCircle(renderer, lx, ly, 14.0, Color.rgba(255, 250, 230, 240));
        if (this.feedbackGlow > 0.05) {
            let fCol = this.feedbackGood
                ? Color.rgba(120, 250, 195, <i32>(this.feedbackGlow * 205.0))
                : Color.rgba(255, 100, 85, <i32>(this.feedbackGlow * 205.0));
            this.drawCircle(renderer, lx, ly, 28.0 + (1.0 - this.feedbackGlow) * 44.0, fCol, true, 3.2);
        }

        // 10. Slanted Storm Rain Streaks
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
            rainSlot.paint.thickness = 1.3;
            rainSlot.paint.color = Color.rgba(195, 222, 248, <i32>(this.stormIntensity * 80.0));
            renderer.drawPath(rainSlot.path, rainSlot.paint);
        }

        // 12. Clarity UI: big text, goal, prompts, code strip, two signal buttons
        this.drawClarityUi(renderer);
    }

}
