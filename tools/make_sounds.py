"""make_sounds.py: the sounds of the passengers in the cabin (plan 011), made here from code (no recordings, no third-party
sounds: the game's own FMOD banks have no crowd, no validator, no cough and no phone; see docs/new/011_*).

    python -I -X utf8 tools/make_sounds.py        writes mod/art/sound/earthBusRoutes/*.wav (16-bit mono)

  murmur_1..3   6 s of people talking quietly, far off (a babble of made-up voices: a pulse train through two moving vowel
                formants, in syllables and pauses, muffled), faded in and out so the mod can chain them with a short overlap
  beep          the ticket validator's beep (one per passenger who boards)
  cough_1, 2    a cough (filtered noise bursts)
  phone_1       a phone ringing (a short marimba-like tune, twice), phone_2 a phone buzzing on silent
The numbers are seeded: running it again writes the same files.
"""
import math
import os
import wave

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "mod", "art", "sound", "earthBusRoutes")
RATE = 16000


def write(name, x, peak=0.7):
    x = np.asarray(x, dtype=np.float64)
    m = float(np.max(np.abs(x))) or 1.0
    pcm = np.clip(x / m * peak * 32767, -32767, 32767).astype("<i2")
    path = os.path.join(OUT, name + ".wav")
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(pcm.tobytes())
    print(f"{name}.wav  {len(pcm) / RATE:.2f} s  {os.path.getsize(path)} bytes")


def resonator(x, freq, bw):
    """A two-pole resonance (a formant) at freq Hz, bandwidth bw Hz; freq may change per sample."""
    freq = np.broadcast_to(np.asarray(freq, dtype=np.float64), x.shape)
    r = math.exp(-math.pi * bw / RATE)
    a2 = r * r
    y = np.zeros_like(x)
    y1 = y2 = 0.0
    g = 1 - r
    for i in range(len(x)):
        a1 = -2 * r * math.cos(2 * math.pi * freq[i] / RATE)
        v = g * x[i] - a1 * y1 - a2 * y2
        y[i] = v
        y2, y1 = y1, v
    return y


def lowpass(x, cutoff):
    a = math.exp(-2 * math.pi * cutoff / RATE)
    y = np.zeros_like(x)
    prev = 0.0
    for i in range(len(x)):
        prev = (1 - a) * x[i] + a * prev
        y[i] = prev
    return y


def fade(x, s_in, s_out):
    n_in, n_out = int(s_in * RATE), int(s_out * RATE)
    x = x.copy()
    if n_in:
        x[:n_in] *= np.linspace(0, 1, n_in) ** 2
    if n_out:
        x[-n_out:] *= np.linspace(1, 0, n_out) ** 2
    return x


VOWELS = [(730, 1090), (530, 1840), (270, 2290), (570, 840), (300, 870), (440, 1020), (660, 1720), (490, 1350)]


def voice(rng, seconds, f0):
    """One person talking: syllables of 0.12-0.3 s with a moving vowel, phrases of 1-3 s, pauses between."""
    n = int(seconds * RATE)
    t = np.arange(n) / RATE
    env = np.zeros(n)
    f1 = np.full(n, 500.0)
    f2 = np.full(n, 1500.0)
    pos = int(rng.uniform(0, 0.8) * RATE)
    while pos < n:
        phrase_end = pos + int(rng.uniform(1.0, 3.0) * RATE)
        while pos < min(phrase_end, n):
            ln = int(rng.uniform(0.12, 0.3) * RATE)
            a, b = VOWELS[rng.integers(len(VOWELS))], VOWELS[rng.integers(len(VOWELS))]
            seg = slice(pos, min(n, pos + ln))
            k = np.linspace(0, 1, seg.stop - seg.start)
            env[seg] = np.sin(np.pi * k) ** 0.7 * rng.uniform(0.5, 1.0)
            f1[seg] = a[0] + (b[0] - a[0]) * k
            f2[seg] = a[1] + (b[1] - a[1]) * k
            pos += ln + int(rng.uniform(0.0, 0.06) * RATE)
        pos += int(rng.uniform(0.4, 1.6) * RATE)
    # the pitch wanders like an intonation; a pulse train with a soft spectrum
    pitch = f0 * (1 + 0.12 * np.sin(2 * np.pi * rng.uniform(0.2, 0.6) * t + rng.uniform(0, 6)))
    phase = np.cumsum(pitch / RATE)
    src = (phase % 1.0) ** 6 - 1 / 7 + 0.05 * rng.standard_normal(n)
    y = resonator(src, f1, 90) * 1.0 + resonator(src, f2, 120) * 0.5
    return y * env


def murmur(seed, seconds=6.0, people=7):
    rng = np.random.default_rng(seed)
    mix = np.zeros(int(seconds * RATE))
    for _ in range(people):
        f0 = rng.uniform(95, 135) if rng.random() < 0.5 else rng.uniform(175, 240)
        mix += voice(rng, seconds, f0) * rng.uniform(0.35, 1.0)
    mix = lowpass(lowpass(mix, 1400), 2200)            # far off and through the seats: the words do not come through
    mix += 0.004 * lowpass(rng.standard_normal(len(mix)), 600) * np.max(np.abs(mix))
    return fade(mix, 0.35, 0.35)


def beep():
    n = int(0.16 * RATE)
    t = np.arange(n) / RATE
    tone = np.sin(2 * np.pi * 2100 * t) + 0.25 * np.sin(2 * np.pi * 4200 * t)
    env = np.minimum(1, t / 0.004) * np.minimum(1, (t[-1] - t) / 0.012)
    return np.concatenate([tone * env, np.zeros(int(0.04 * RATE))])


def cough(seed, bursts):
    rng = np.random.default_rng(seed)
    out = [np.zeros(int(0.05 * RATE))]
    for k in range(bursts):
        n = int(rng.uniform(0.18, 0.28) * RATE)
        t = np.arange(n) / RATE
        noise = rng.standard_normal(n)
        body = resonator(noise, rng.uniform(380, 520), 260) + 0.6 * resonator(noise, rng.uniform(1100, 1500), 400)
        env = np.minimum(1, t / 0.008) * np.exp(-t / rng.uniform(0.05, 0.08))
        out.append(body * env * (1.0 if k == 0 else rng.uniform(0.55, 0.8)))
        out.append(np.zeros(int(rng.uniform(0.12, 0.22) * RATE)))
    return lowpass(np.concatenate(out), 3000)


def note(freq, seconds):
    n = int(seconds * RATE)
    t = np.arange(n) / RATE
    tone = np.sin(2 * np.pi * freq * t) + 0.3 * np.sin(2 * np.pi * 4 * freq * t) * np.exp(-t / 0.03)
    return tone * np.minimum(1, t / 0.003) * np.exp(-t / 0.18)


def phone_ring():
    tune = [(1318.5, 0.13), (1568.0, 0.13), (2093.0, 0.13), (1568.0, 0.13), (1760.0, 0.26)]
    one = np.concatenate([note(f, d) for f, d in tune])
    gap = np.zeros(int(0.5 * RATE))
    return np.concatenate([one, gap, one, np.zeros(int(0.2 * RATE))])


def phone_buzz():
    def buzz(s):
        n = int(s * RATE)
        t = np.arange(n) / RATE
        rattle = np.sign(np.sin(2 * np.pi * 160 * t)) * (0.6 + 0.4 * np.sin(2 * np.pi * 23 * t))
        return lowpass(rattle, 900) * np.minimum(1, t / 0.02) * np.minimum(1, (s - t) / 0.02)
    gap = np.zeros(int(0.35 * RATE))
    return np.concatenate([buzz(0.45), gap, buzz(0.45), np.zeros(int(0.2 * RATE))])


def main():
    os.makedirs(OUT, exist_ok=True)
    for k in (1, 2, 3):
        write(f"murmur_{k}", murmur(1000 + k), peak=0.55)
    write("beep", beep(), peak=0.45)
    write("cough_1", cough(7, 2), peak=0.6)
    write("cough_2", cough(11, 3), peak=0.6)
    write("phone_1", phone_ring(), peak=0.45)
    write("phone_2", phone_buzz(), peak=0.4)


if __name__ == "__main__":
    main()
