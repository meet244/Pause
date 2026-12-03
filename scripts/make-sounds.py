#!/usr/bin/env python3
"""Synthesises Pause's own sounds (no samples, standard library only).

    python3 scripts/make-sounds.py Resources/Sounds

break-start.wav  warm two-note rising bell
break-end.wav    bright four-note rising chime
reminder.wav     one soft marimba-like tap
"""
import math
import os
import struct
import sys
import wave

RATE = 44100


def bell(freq, start, length, gain, partials):
    """One struck note. partials: (ratio, amplitude, decay per second)."""
    out = []
    attack = 0.006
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


# Bell-like spectrum: soft fundamental, a few inharmonic partials that fade faster.
WARM_BELL = [(1.0, 1.0, 2.2), (2.0, 0.35, 3.5), (2.76, 0.18, 5.0), (5.4, 0.06, 9.0)]
BRIGHT_BELL = [(1.0, 1.0, 2.8), (2.0, 0.4, 4.0), (3.0, 0.15, 6.0), (4.2, 0.08, 10.0)]
MARIMBA = [(1.0, 1.0, 9.0), (4.0, 0.25, 30.0), (10.0, 0.05, 60.0)]


def main(folder):
    os.makedirs(folder, exist_ok=True)

    # Break starts: G5 then C6, unhurried.
    start = mix([bell(783.99, 0.0, 2.0, 0.9, WARM_BELL),
                 bell(1046.50, 0.18, 2.0, 0.75, WARM_BELL)], 2.3)
    write(os.path.join(folder, "break-start.wav"), fade_tail(room(start)), peak=0.45)

    # Break ends: C5 E5 G5 C6 rising arpeggio.
    notes = [(523.25, 0.00), (659.25, 0.10), (783.99, 0.20), (1046.50, 0.30)]
    end = mix([bell(f, t, 1.8, 0.7, BRIGHT_BELL) for f, t in notes], 2.2)
    write(os.path.join(folder, "break-end.wav"), fade_tail(room(end)), peak=0.45)

    # Reminder: one soft wooden tap on A5.
    tap = mix([bell(880.0, 0.0, 0.6, 1.0, MARIMBA)], 0.7)
    write(os.path.join(folder, "reminder.wav"), fade_tail(room(tap, wet=0.15), 0.15), peak=0.35)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "Resources/Sounds")
