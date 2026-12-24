"""The pet's sounds, into Web/pet-sounds (the app and the replica play the same files). Each cue sits on its animation's own
timing (PetTrick, PetGear). The voice in takes/ is MiniMax's (speech-2.8-hd, "Cute Spirit"; the roar "Passionate Warrior").
Run: uv run --with numpy --with scipy python design-system/glance/pet-sounds/make.py [name …]   (needs ffmpeg)"""
import pathlib, subprocess, sys, tempfile
import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, sosfilt, fftconvolve

SR = 44100
HERE = pathlib.Path(__file__).parent
OUT = HERE.parents[2] / "Web/pet-sounds"
rng = np.random.default_rng(7)

# ── Tools ──
def t_(s): return np.arange(int(s * SR)) / SR
def line(s, *keys):
    """Through (part 0…1, value) keys."""
    p, v = zip(*keys)
    return np.interp(np.linspace(0, 1, int(s * SR)), p, v)
def tone(freq, shape=np.sin): return shape(2 * np.pi * np.cumsum(freq) / SR)
def band(x, lo=None, hi=None, order=2):
    if lo: x = sosfilt(butter(order, lo, "high", fs=SR, output="sos"), x)
    if hi: x = sosfilt(butter(order, hi, "low", fs=SR, output="sos"), x)
    return x
def noise(s, lo=None, hi=None): x = band(rng.standard_normal(int(s * SR)), lo, hi); return x / np.abs(x).max()
def sweep(s, centers, width=0.5):
    """Noise whose colour moves: a crossfade of fixed bands."""
    f = line(s, *centers); x = rng.standard_normal(len(f)); out = np.zeros(len(f))
    grid = np.geomspace(120, 9000, 22); step = np.log(grid[1] / grid[0])
    for g in grid:
        w = np.exp(-0.5 * (np.log(f / g) / (width * 0.6 + step / 2)) ** 2)
        out += w * band(x, g * 0.8, g * 1.25)
    return out / np.abs(out).max()
def die(s, tau): return np.exp(-t_(s) / tau)
def take(name, a, b, rate=1.0, tempo=1.0):
    """Part of a take. `rate` > 1: higher and shorter; `tempo` > 1: shorter only."""
    raw = subprocess.run(["ffmpeg", "-loglevel", "error", "-i", str(HERE / f"takes/{name}.mp3"), "-af",
                          f"atrim={a}:{b},asetpts=PTS-STARTPTS,aresample={SR},asetrate={int(SR * rate)},aresample={SR},atempo={tempo}",
                          "-ac", "1", "-f", "f32le", "-"], capture_output=True, check=True).stdout
    x = np.frombuffer(raw, np.float32).astype(float)
    n = min(int(0.012 * SR), len(x) // 4); x[:n] *= np.linspace(0, 1, n); x[-n * 2:] *= np.linspace(1, 0, n * 2)
    return x / np.abs(x).max()
def room(x, tail=0.25, wet=0.18, hi=5000):
    ir = noise(tail * 2, 200, hi) * die(tail * 2, tail / 3)
    y = fftconvolve(np.pad(x, (0, len(ir))), ir)[: len(x) + len(ir)]
    return np.pad(x, (0, len(ir))) + wet * y / (np.abs(y).max() + 1e-9) * np.abs(x).max()
def mix(s, *parts):
    """(at, gain, sound) into `s` seconds."""
    out = np.zeros(int(s * SR))
    for at, gain, x in parts:
        i = int(at * SR); x = x[: max(len(out) - i, 0)].copy(); n = min(int(0.03 * SR), len(x) // 3)
        x[len(x) - n :] *= np.linspace(1, 0, n)  # no click where it's cut
        out[i : i + len(x)] += gain * x
    return out

# ── Pieces ──
def whoosh(s, lo=350, hi=2600, peak=0.5): return sweep(s, [(0, lo), (peak, hi), (1, lo * 1.3)]) * np.interp(np.linspace(0, 1, int(s * SR)), [0, peak, 1], [0, 1, 0]) ** 1.6
def boing(s=0.42, low=170, high=420):
    f = line(s, (0, low), (0.12, high), (1, low * 1.15)) * (1 + 0.16 * np.sin(2 * np.pi * 15 * t_(s)) * die(s, 0.18))
    x = tone(f) + 0.35 * tone(2 * f) + 0.12 * tone(3 * f)
    return x * die(s, 0.12) * np.minimum(t_(s) / 0.004, 1) / 1.4
def pop(f=520): s = 0.09; return tone(line(s, (0, f), (0.4, f * 2.1), (1, f * 2.2))) * die(s, 0.02) * np.minimum(t_(s) / 0.002, 1)
def bell(f, s=0.7, tau=0.16): return sum(a * np.sin(2 * np.pi * f * m * t_(s)) * die(s, tau / (1 + 0.6 * i)) for i, (m, a) in enumerate([(1, 1), (2.76, 0.28), (5.4, 0.1)])) * np.minimum(t_(s) / 0.002, 1)
def marimba(f, s=0.5): return sum(a * np.sin(2 * np.pi * f * m * t_(s)) * die(s, tau) for m, a, tau in [(1, 1, 0.14), (4, 0.3, 0.035), (9.8, 0.08, 0.012)]) * np.minimum(t_(s) / 0.002, 1)
def chirp(f, up, s=0.13):
    g = line(s, (0, f), (0.6, f * up), (1, f * up * 0.97)); x = tone(g) + 0.18 * tone(2 * g)
    return x * np.sin(np.pi * np.linspace(0, 1, len(x)) ** 0.6) ** 1.2
def thud(f=95, s=0.35): return tone(line(s, (0, f * 1.8), (0.15, f), (1, f * 0.75))) * die(s, 0.08) + 0.35 * noise(s, None, 700) * die(s, 0.025)
def crack(): s = 0.16; return np.tanh(3 * noise(s, 900, 7000) * die(s, 0.012) + 1.2 * noise(s, 200, 1400) * die(s, 0.035))
def note(n): return 440 * 2 ** ((n - 69) / 12)

# ── The sounds ──
def smile(): return room(mix(0.4, (0, 0.8, chirp(1050, 1.18)), (0.13, 1, chirp(1400, 1.22, 0.17))), 0.15, 0.12)
def laugh(): return take("giggle", 0.21, 1.89, rate=1.12)
def love(): return room(mix(1.5, (0, 1, take("purr", 0.23, 1.07, rate=1.05)), *[(0.3 + 0.13 * i, 0.16, bell(note(n), 0.8)) for i, n in enumerate([84, 88, 91, 96])]), 0.2, 0.1)
def wave(): return take("hii", 0.31, 1.11, rate=1.08)
def sulk(): return mix(0.75, (0.18, 1, take("hmph", 0.34, 0.76, rate=1.05)))
def flip(): return mix(1.45, (0.02, 0.25, tone(line(0.2, (0, 230), (1, 150))) * np.hanning(int(0.2 * SR))), (0.2, 0.9, whoosh(0.66, 400, 3000, 0.55)), (0.92, 0.85, boing()))
def spin():
    s = 1.2; speed = np.sin(np.pi * np.linspace(0, 1, int(s * SR)))  # two turns, eased: fastest halfway
    turn = 2 * np.pi * 2 * (1 - np.cos(np.pi * np.linspace(0, 1, int(s * SR)))) / 2
    whirl = sweep(s, [(0, 400), (0.5, 2400), (1, 400)]) * speed ** 1.3 * (0.55 + 0.45 * np.cos(2 * turn))
    return mix(1.35, (0, 0.6, whirl), (0.12, 0.85, take("whee", 0.31, 1.15, rate=1.1)))
def dance():
    beat = 3.6 / 8  # it lands on each
    tune = [(0, 72), (0.5, 76), (1, 79), (1.5, 76), (2, 77), (3, 74), (3.5, 77), (4, 76), (4.5, 79), (5, 84), (5.5, 79), (6, 81), (6.5, 83), (7, 84)]
    bass = [(0, 48), (1, 55), (2, 53), (3, 55), (4, 48), (5, 52), (6, 55), (7, 48)]
    shake = [(i * beat / 2, 0.05 if i % 2 else 0.09, noise(0.05, 5000) * die(0.05, 0.012)) for i in range(15)]
    return room(mix(3.6, *[(b * beat, 0.6, marimba(note(n))) for b, n in tune], *[(b * beat, 0.5, marimba(note(n), 0.6)) for b, n in bass], *shake), 0.15, 0.1)
def peekaboo():
    tip = [(0.5 + 0.32 * i, 0.22 + 0.04 * i, marimba(note(n), 0.25)) for i, n in enumerate([72, 73, 74])]
    return mix(2.75, (0.26, 0.3, pop(300)), *tip, (1.57, 0.55, pop(480)), (1.6, 1, take("boo", 0.31, 0.94, rate=1.1, tempo=1.35)), (2.02, 0.7, take("giggle", 0.79, 1.54, rate=1.12)))
def dead():
    s = 0.6; f = line(s, (0, 1500), (0.15, 1650), (1, 480)); fall = (tone(f * (1 + 0.012 * np.sin(2 * np.pi * 7 * t_(s)))) + 0.1 * noise(s, 1000, 4000)) * np.sin(np.pi * np.linspace(0, 1, len(f)) ** 0.7) ** 0.7
    return mix(3.1, (0.15, 0.35, fall), (0.77, 1, thud()), (1.08, 0.3, thud(120, 0.2)), (2.5, 0.6, take("giggle", 0.21, 0.66, rate=1.12)))
def dizzy():
    s = 2.4; t = t_(s); lap = 2 * np.pi * t * 3 / 2.6; k = np.minimum(t / 0.1, 1) * line(s, (0, 1), (0.65, 1), (1, 0))
    f = 520 * 2 ** (3.5 * np.sin(lap) / 12) * line(s, (0, 1), (0.65, 1), (1, 0.7))
    wob = (tone(f) + 0.7 * tone(f * 1.012) + 0.2 * tone(2 * f)) * (0.7 + 0.3 * np.sin(2 * np.pi * 6 * t)) * k / 1.9
    birds = [(0.2 + 0.29 * i, 0.16 * (1 - i / 9), np.concatenate([chirp(2700 + 260 * (i % 3), 1.25, 0.06), chirp(3100, 0.85, 0.06)])) for i in range(7)]
    return mix(s, (0, 0.5, wob), *birds)
def bounce(): return boing(0.32, 200, 520)
def call(): return whoosh(0.6, 300, 3400, 0.6)
def gearUp():
    # As PetGear has it: it cracks 0.02-0.19, the dragon grows out of it to 0.53, its wings snap open at 0.683, it breathes in from 0.742 and out from 0.82.
    s = 7.9; t = t_(s); at = lambda p: p * 7.2
    swell = np.interp(t, [0, 0.3, at(0.19), at(0.3), at(0.5), at(0.683), at(0.76), s], [0, 0.35, 0.9, 0.5, 0.45, 0.9, 0.3, 0])
    rumble = np.tanh(2.2 * (noise(s, 28, 130) + 0.5 * np.sin(2 * np.pi * np.cumsum(np.interp(t, [0, at(0.19), at(0.4), at(0.683), s], [38, 58, 42, 62, 40])) / SR))) * swell
    riser = lambda d: (sweep(d, [(0, 300), (1, 5200)], 0.4) + 0.25 * tone(line(d, (0, 140), (1, 620)))) * np.linspace(0, 1, int(d * SR)) ** 2.4
    cracks = [(at(0.018 + 0.021 * i) + 0.03 * rng.random(), 0.32 + 0.05 * i, crack()) for i in range(8)]
    zap = [(z, 0.2, noise(0.1, 2500) * die(0.1, 0.02) * (rng.random(int(0.1 * SR)) > 0.6)) for z in (0.5, 0.86, 1.2, 1.32)]
    n = 1.5; boom = np.tanh(1.8 * tone(line(n, (0, 120), (0.12, 52), (1, 30))) * die(n, 0.42)) + 0.5 * noise(n, 60, 2400) * die(n, 0.12)
    shine = sum(bell(note(m), 1.6, 0.4) for m in (74, 81, 86, 93)) / 4
    flap = lambda d: whoosh(d, 140, 900, 0.35) + 0.5 * noise(d, 60, 260) * np.hanning(int(d * SR))
    return room(mix(s, (0, 0.55, rumble), (at(0.19) - 1.2, 0.4, riser(1.2)), *cracks, *zap, (at(0.19), 0.45, boom), (at(0.2), 0.12, shine), (at(0.24), 0.35, whoosh(1.6, 180, 1200, 0.5)),
                    (at(0.44), 0.4, flap(0.6)), (at(0.57), 0.55, flap(0.5)), (at(0.683) - 0.9, 0.25, riser(0.9)), (at(0.683), 1, boom), (at(0.69), 0.14, shine), (at(0.683), 0.75, flap(0.46)),
                    (at(0.742), 0.4, whoosh(at(0.09), 500, 2600, 0.75)), (at(0.82), 1.15, roar()), (at(0.825), 0.4, fire(1.5))), 0.5, 0.2, 3500)
def roar():
    """The shout an octave and more down, twice, over a growl that shakes about 30 times a second."""
    a, b = take("roar", 0.31, 1.49, rate=0.6, tempo=1.45), take("roar", 0.31, 1.49, rate=0.42, tempo=2.0)
    n = min(len(a), len(b)); s = n / SR; t = np.arange(n) / SR
    env = np.interp(t / s, [0, 0.12, 0.6, 1], [0, 1, 0.85, 0]); shake = 0.6 + 0.4 * np.sign(np.sin(2 * np.pi * np.cumsum(np.interp(t / s, [0, 0.3, 1], [24, 34, 20])) / SR))
    breath = sum(g * noise(n / SR + 0.01, lo, hi)[:n] for lo, hi, g in [(90, 350, 0.9), (450, 1100, 0.6), (1500, 3200, 0.22)])
    x = np.tanh(2.6 * (0.8 * a[:n] + 0.9 * b[:n] + 0.5 * breath * band(shake, None, 220)) * env)
    return band(x, 45, 6500)
def fire(s):
    x = noise(s, 200, 1600) * 0.35
    for _ in range(int(s * 14)): i = rng.integers(0, len(x) - 900); x[i : i + 900] += rng.uniform(0.2, 1) * noise(900 / SR + 1e-4, 1200)[:900] * die(900 / SR + 1e-4, 0.004)[:900]
    return x * np.interp(np.arange(len(x)) / SR, [0, 0.4, s - 0.7, s], [0, 1, 1, 0])
def gearDown():
    fall = [(0.12 * i, 0.4 - 0.02 * i, bell(note(n), 0.6, 0.15)) for i, n in enumerate([98, 95, 93, 90, 86, 83, 81, 78, 74])]
    return room(mix(2.1, *fall, (0, 0.5, sweep(1.6, [(0, 3600), (1, 350)]) * line(1.6, (0, 0.2), (0.3, 1), (1, 0))), (1.62, 0.7, pop(380))), 0.25, 0.15)

# How loud each is next to the others (its loudest 0.2 s).
LOUD = dict(smile=-24, laugh=-20, love=-22, wave=-20, sulk=-20, flip=-20, spin=-20, dance=-22, peekaboo=-20, dead=-20, dizzy=-24, bounce=-20, call=-22, gearUp=-13, gearDown=-21)

def save(name):
    x = band(globals()[name](), 30); w = int(0.2 * SR)
    level = np.sqrt(np.convolve(x ** 2, np.ones(w) / w, "same").max()); x = x * 10 ** (LOUD[name] / 20) / level
    x = np.where(np.abs(x) > 0.7, np.sign(x) * (0.7 + 0.28 * np.tanh((np.abs(x) - 0.7) / 0.28)), x)
    n = int(0.02 * SR); x[-n:] *= np.linspace(1, 0, n)
    with tempfile.NamedTemporaryFile(suffix=".wav") as f:
        wavfile.write(f.name, SR, (x * 32767).astype(np.int16))
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", f.name, "-c:a", "aac", "-b:a", "96k", str(OUT / f"{name}.m4a")], check=True)
    print(f"{name:9} {len(x) / SR:.2f}s  peak {np.abs(x).max():.2f}")

OUT.mkdir(parents=True, exist_ok=True)
for name in sys.argv[1:] or LOUD: save(name)
