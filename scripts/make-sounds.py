#!/usr/bin/env python3
"""Synthesises Pause's own sounds (no samples, standard library only).

    python3 scripts/make-sounds.py Resources/Sounds

break-start.wav  two soft wooden taps, rising
break-end.wav    three soft wooden taps, rising
reminder.wav     one soft marimba-like tap
"""
import math
import os
import struct
import sys
import wave

RATE = 44100


def bell(freq, start, length, gain, partials, attack=0.006):
    """One struck note. partials: (ratio, amplitude, decay per second)."""
    out = []
    for i in range(int(length * RATE)):
        t = i / RATE
        env_attack = min(1.0, t / attack)
        v = 0.0
        for ratio, amp, decay in partials:
            v += amp * math.exp(-decay * t) * math.sin(2 * math.pi * freq * ratio * t)
        out.append(gain * env_attack * v)
    return start, out


def mix(notes, total):
    buf = [0.0] * int(total * RATE)
    for start, samples in notes:
        offset = int(start * RATE)
        for i, s in enumerate(samples):
            if offset + i < len(buf):
                buf[offset + i] += s
    return buf


def room(buf, wet=0.22):
    """A little air: a few soft early reflections plus a short decaying tail."""
    taps = [(0.031, 0.5), (0.047, 0.4), (0.067, 0.32), (0.089, 0.25), (0.113, 0.18)]
    out = list(buf)
    for delay, g in taps:
        d = int(delay * RATE)
        for i in range(d, len(buf)):
            out[i] += wet * g * buf[i - d]
    # gentle low-pass to soften the top end
    smoothed, prev = [], 0.0
    for s in out:
        prev = prev + 0.55 * (s - prev)
        smoothed.append(prev)
    return smoothed


def fade_tail(buf, seconds=0.25):
    n = int(seconds * RATE)
    for i in range(n):
        buf[len(buf) - n + i] *= 1 - i / n
    return buf


def write(path, buf, peak=0.5):
    top = max(abs(s) for s in buf) or 1.0
    scale = peak / top
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s * scale)) * 32767)) for s in buf))


MARIMBA = [(1.0, 1.0, 9.0), (4.0, 0.25, 30.0), (10.0, 0.05, 60.0)]
# Same wooden tone, a little longer and with fewer highs, for the break sounds.
SOFT_MARIMBA = [(1.0, 1.0, 6.5), (4.0, 0.14, 26.0)]


def main(folder):
    os.makedirs(folder, exist_ok=True)

    # Break starts: two soft taps, D5 then A5.
    start = mix([bell(587.33, 0.00, 0.9, 1.0, SOFT_MARIMBA, attack=0.012),
                 bell(880.00, 0.16, 0.9, 0.9, SOFT_MARIMBA, attack=0.012)], 1.2)
    write(os.path.join(folder, "break-start.wav"), fade_tail(room(start, wet=0.15), 0.2), peak=0.32)

    # Break ends: three soft taps, D5 F#5 A5.
    notes = [(587.33, 0.00), (739.99, 0.13), (880.00, 0.26)]
    end = mix([bell(f, t, 0.9, 0.95, SOFT_MARIMBA, attack=0.012) for f, t in notes], 1.3)
    write(os.path.join(folder, "break-end.wav"), fade_tail(room(end, wet=0.15), 0.2), peak=0.32)

    # Reminder: one soft wooden tap on A5.
    tap = mix([bell(880.0, 0.0, 0.6, 1.0, MARIMBA)], 0.7)
    write(os.path.join(folder, "reminder.wav"), fade_tail(room(tap, wet=0.15), 0.15), peak=0.35)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "Resources/Sounds")
