import { AudioProcessor } from "rive/audio";
import { Snapshot } from "rive/shared";

export class AudioParams {
    masterGain: f64 = 0.0;
    stormIntensity: f64 = 0.7;
    dawnLevel: f64 = 0.0;
    lampHold: f64 = 0.0;
    shutterEvent: f64 = 0.0;
    chimeEvent: f64 = 0.0;
    chimeFreq: f64 = 523.25;
    foghornEvent: f64 = 0.0;
    foghornFreq: f64 = 110.0;
    thunderEvent: f64 = 0.0;
    rescueEvent: f64 = 0.0;
}

export class StormAudioProcessor extends AudioProcessor<Snapshot<AudioParams>> {
    snap: Snapshot<AudioParams>? = null;
    params: AudioParams = new AudioParams();
    sampleRate: f64 = 48000.0;
    channels: i32 = 2;

    // Noise PRNG & filters
    rng: u32 = 0x13579BDF;
    surfLp1: f64 = 0.0;
    surfLp2: f64 = 0.0;
    windLp: f64 = 0.0;
    surfLfoPhase: f64 = 0.0;

    // Event tracking
    lastShutter: f64 = 0.0;
    lastChime: f64 = 0.0;
    lastFoghorn: f64 = 0.0;
    lastThunder: f64 = 0.0;
    lastRescue: f64 = 0.0;

    // Envelopes & oscillators
    shutterEnv: f64 = 0.0;
    shutterPhase: f64 = 0.0;

    chimeEnv: f64 = 0.0;
    chimePhase1: f64 = 0.0;
    chimePhase2: f64 = 0.0;
    activeChimeFreq: f64 = 523.25;

    fogEnv: f64 = 0.0;
    fogPhase1: f64 = 0.0;
    fogPhase2: f64 = 0.0;
    fogPhase3: f64 = 0.0;
    activeFogFreq: f64 = 110.0;

    thunderEnv: f64 = 0.0;
    thunderLp: f64 = 0.0;

    rescueEnv: f64 = 0.0;
    rescueTimer: f64 = 0.0;
    rescuePhase1: f64 = 0.0;
    rescuePhase2: f64 = 0.0;
    rescuePhase3: f64 = 0.0;

    humPhase: f64 = 0.0;
    dawnPhase1: f64 = 0.0;
    dawnPhase2: f64 = 0.0;
    dawnPhase3: f64 = 0.0;
    smoothMaster: f64 = 0.0;

    override init(sampleRate: f64, maxFrames: i32, channels: i32, arg: Snapshot<AudioParams>): void {
        this.snap = arg;
        this.sampleRate = sampleRate > 8000.0 ? sampleRate : 48000.0;
        this.channels = channels > 0 ? channels : 2;
    }

    nextNoise(): f64 {
        let x = this.rng;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        this.rng = x;
        return (<f64>(x & 0xFFFF) / 32768.0) - 1.0;
    }

    override process(out: StaticArray<f32>, frames: i32, startFrame: f64): void {
        let snap = this.snap;
        if (snap != null) {
            snap.latestInto(this.params);
        }

        let p = this.params;
        if (p.shutterEvent > this.lastShutter) {
            this.lastShutter = p.shutterEvent;
            this.shutterEnv = 1.0;
            this.shutterPhase = 0.0;
        }
        if (p.chimeEvent > this.lastChime) {
            this.lastChime = p.chimeEvent;
            this.chimeEnv = 1.0;
            this.activeChimeFreq = p.chimeFreq;
        }
        if (p.foghornEvent > this.lastFoghorn) {
            this.lastFoghorn = p.foghornEvent;
            this.fogEnv = 1.0;
            this.activeFogFreq = p.foghornFreq;
        }
        if (p.thunderEvent > this.lastThunder) {
            this.lastThunder = p.thunderEvent;
            this.thunderEnv = 1.0;
        }
        if (p.rescueEvent > this.lastRescue) {
            this.lastRescue = p.rescueEvent;
            this.rescueEnv = 1.0;
            this.rescueTimer = 0.0;
        }

        let sr = this.sampleRate;
        let invSr = 1.0 / sr;
        let twoPi = 6.283185307179586;
        let ch = this.channels;

        let storm = p.stormIntensity;
        let dawn = p.dawnLevel;
        let hold = p.lampHold;
        let targetMaster = p.masterGain;

        for (let i = 0; i < frames; i++) {
            this.smoothMaster += (targetMaster - this.smoothMaster) * 0.002;
            if (this.smoothMaster < 0.0001) {
                for (let c = 0; c < ch; c++) {
                    out[i * ch + c] = 0.0;
                }
                continue;
            }

            let n = this.nextNoise();

            // 1. Ocean surf & storm rain bed
            this.surfLfoPhase += twoPi * 0.14 * invSr;
            if (this.surfLfoPhase > twoPi) this.surfLfoPhase -= twoPi;
            let swell = 0.55 + 0.45 * Math.sin(this.surfLfoPhase);
            this.surfLp1 += (n - this.surfLp1) * (0.018 + 0.025 * storm);
            this.surfLp2 += (this.surfLp1 - this.surfLp2) * 0.035;
            this.windLp += (n - this.windLp) * 0.12;
            let rain = (n - this.windLp) * 0.045 * storm;
            let ocean = this.surfLp2 * (0.28 + 0.24 * storm) * swell + rain;

            // 2. Mechanical brass shutter clack
            let shutterSig: f64 = 0.0;
            if (this.shutterEnv > 0.001) {
                this.shutterPhase += twoPi * 680.0 * invSr;
                shutterSig = (Math.sin(this.shutterPhase) * 0.5 + n * 0.5) * this.shutterEnv * 0.22;
                this.shutterEnv *= 0.9965;
            }

            // 3. Warm Fresnel lantern chime (DOT / DASH)
            let chimeSig: f64 = 0.0;
            if (this.chimeEnv > 0.0008) {
                this.chimePhase1 += twoPi * this.activeChimeFreq * invSr;
                this.chimePhase2 += twoPi * (this.activeChimeFreq * 2.0) * invSr;
                if (this.chimePhase1 > twoPi) this.chimePhase1 -= twoPi;
                if (this.chimePhase2 > twoPi) this.chimePhase2 -= twoPi;
                chimeSig = (Math.sin(this.chimePhase1) * 0.72 + Math.sin(this.chimePhase2) * 0.28) * this.chimeEnv * 0.20;
                this.chimeEnv *= 0.99982;
            }

            // 4. Deep brassy foghorn (detuned fundamental + fifth + octave)
            let fogSig: f64 = 0.0;
            if (this.fogEnv > 0.0005) {
                let f = this.activeFogFreq;
                this.fogPhase1 += twoPi * f * invSr;
                this.fogPhase2 += twoPi * (f * 1.006) * invSr;
                this.fogPhase3 += twoPi * (f * 1.498) * invSr;
                if (this.fogPhase1 > twoPi) this.fogPhase1 -= twoPi;
                if (this.fogPhase2 > twoPi) this.fogPhase2 -= twoPi;
                if (this.fogPhase3 > twoPi) this.fogPhase3 -= twoPi;
                let raw = Math.sin(this.fogPhase1) * 0.55 + Math.sin(this.fogPhase2) * 0.35 + Math.sin(this.fogPhase3) * 0.22;
                let shaped = Math.tanh(raw * 1.8) * 0.26;
                fogSig = shaped * this.fogEnv;
                this.fogEnv *= 0.99993;
            }

            // 5. Rolling thunder rumble
            let thunderSig: f64 = 0.0;
            if (this.thunderEnv > 0.0008) {
                this.thunderLp += (n - this.thunderLp) * 0.009;
                thunderSig = Math.tanh(this.thunderLp * 5.0) * this.thunderEnv * 0.38;
                this.thunderEnv *= 0.99991;
            }

            // 6. Rescue harmonic triad swell
            let rescueSig: f64 = 0.0;
            if (this.rescueEnv > 0.0008) {
                this.rescueTimer += invSr;
                this.rescuePhase1 += twoPi * 293.66 * invSr; // D4
                this.rescuePhase2 += twoPi * 369.99 * invSr; // F#4
                this.rescuePhase3 += twoPi * 440.00 * invSr; // A4
                if (this.rescuePhase1 > twoPi) this.rescuePhase1 -= twoPi;
                if (this.rescuePhase2 > twoPi) this.rescuePhase2 -= twoPi;
                if (this.rescuePhase3 > twoPi) this.rescuePhase3 -= twoPi;
                let a2 = this.rescueTimer > 0.14 ? 1.0 : 0.0;
                let a3 = this.rescueTimer > 0.28 ? 1.0 : 0.0;
                rescueSig = (Math.sin(this.rescuePhase1) * 0.4 + Math.sin(this.rescuePhase2) * 0.35 * a2 + Math.sin(this.rescuePhase3) * 0.35 * a3) * this.rescueEnv * 0.22;
                this.rescueEnv *= 0.999935;
            }

            // 7. Lamp shutter hold warm hum
            let humSig: f64 = 0.0;
            if (hold > 0.01) {
                this.humPhase += twoPi * 196.0 * invSr;
                if (this.humPhase > twoPi) this.humPhase -= twoPi;
                humSig = Math.sin(this.humPhase) * hold * 0.06;
            }

            // 8. Dawn warm golden harmonic pad
            let dawnSig: f64 = 0.0;
            if (dawn > 0.01) {
                this.dawnPhase1 += twoPi * 146.83 * invSr; // D3
                this.dawnPhase2 += twoPi * 220.00 * invSr; // A3
                this.dawnPhase3 += twoPi * 293.66 * invSr; // D4
                if (this.dawnPhase1 > twoPi) this.dawnPhase1 -= twoPi;
                if (this.dawnPhase2 > twoPi) this.dawnPhase2 -= twoPi;
                if (this.dawnPhase3 > twoPi) this.dawnPhase3 -= twoPi;
                dawnSig = (Math.sin(this.dawnPhase1) * 0.4 + Math.sin(this.dawnPhase2) * 0.32 + Math.sin(this.dawnPhase3) * 0.25) * dawn * 0.16;
            }

            let mix = (ocean + shutterSig + chimeSig + fogSig + thunderSig + rescueSig + humSig + dawnSig) * this.smoothMaster;
            let clipped = <f32>Math.tanh(mix);

            for (let c = 0; c < ch; c++) {
                out[i * ch + c] = clipped;
            }
        }
    }
}
