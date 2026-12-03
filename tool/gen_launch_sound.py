#!/usr/bin/env python3
"""Generate the original, soft Deeprowss startup signature.

A short, warm two-part chime with a gentle fade and light echo. It is an
original brand sound, not a copy of another streaming service's audio.
Run with the Python standard library only:
    python3 tool/gen_launch_sound.py
"""
import math
import os
import struct
import wave

SAMPLE_RATE = 44100
DURATION = 1.55
OUTPUT = os.path.join(
    os.path.dirname(__file__), "..", "assets", "sounds", "launch_sting.wav"
)


def envelope(t, start, length, attack=0.075, release=0.48):
    local = t - start
    if local < 0 or local > length:
        return 0.0
    fade_in = min(1.0, local / attack) if attack else 1.0
    fade_out = min(1.0, (length - local) / release) if release else 1.0
    # Smoothstep avoids clicks and keeps the opening gentle.
    fade_in = fade_in * fade_in * (3.0 - 2.0 * fade_in)
    fade_out = fade_out * fade_out * (3.0 - 2.0 * fade_out)
    return max(0.0, min(fade_in, fade_out))


def sample(t):
    # Two soft, rising intervals form a distinctive but understated chime.
    notes = (
        (523.25, 0.04, 0.72, 0.105),
        (783.99, 0.13, 0.88, 0.075),
        (659.25, 0.48, 0.82, 0.060),
        (987.77, 0.58, 0.88, 0.045),
    )
    value = 0.0
    for frequency, start, length, volume in notes:
        env = envelope(t, start, length)
        if env:
            phase = 2.0 * math.pi * frequency * (t - start)
            # A very quiet octave harmonic adds warmth without a sharp attack.
            value += volume * env * (
                math.sin(phase) + 0.12 * math.sin(2.0 * phase)
            )
    # Gentle room-like echo, kept very quiet.
    if t >= 0.19:
        delayed = t - 0.19
        for frequency, start, length, volume in notes:
            env = envelope(delayed, start, length, attack=0.09, release=0.55)
            if env:
                phase = 2.0 * math.pi * frequency * (delayed - start)
                value += 0.12 * volume * env * math.sin(phase)
    return max(-0.8, min(0.8, value))


os.makedirs(os.path.dirname(OUTPUT), exist_ok=True)
frames = bytearray()
for index in range(int(SAMPLE_RATE * DURATION)):
    t = index / SAMPLE_RATE
    value = sample(t) * 0.72
    frames.extend(struct.pack("<h", int(value * 32767)))

with wave.open(OUTPUT, "wb") as wav:
    wav.setnchannels(1)
    wav.setsampwidth(2)
    wav.setframerate(SAMPLE_RATE)
    wav.writeframes(frames)

print(f"Generated soft Deeprowss startup chime: {OUTPUT}")
