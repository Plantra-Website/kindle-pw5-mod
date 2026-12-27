#!/usr/bin/env python3
"""Generate stereo channel-isolation test tones for the Bluetooth audio check.

Creates two 60 s, 44.1 kHz, 16-bit stereo WAV files at 440 Hz:
  test_left_channel.wav  - signal only in the left channel
  test_right_channel.wav - signal only in the right channel
Copy them to /mnt/us/music/testing/ on the Kindle and play through KinAMP.
"""
import argparse
import math
import os
import struct
import wave


def make_side(path: str, left: bool, seconds: int = 60, rate: int = 44100,
              freq: float = 440.0, amp: float = 0.5) -> None:
    n = seconds * rate
    peak = int(32767 * amp)
    with wave.open(path, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(rate)
        frames = bytearray(4 * n)
        step = 2.0 * math.pi * freq / rate
        for i in range(n):
            v = int(peak * math.sin(step * i))
            l, r = (v, 0) if left else (0, v)
            struct.pack_into("<hh", frames, 4 * i, l, r)
        w.writeframes(frames)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--outdir", default=".")
    args = ap.parse_args()
    os.makedirs(args.outdir, exist_ok=True)
    make_side(os.path.join(args.outdir, "test_left_channel.wav"), True)
    make_side(os.path.join(args.outdir, "test_right_channel.wav"), False)
    print("wrote test_left_channel.wav and test_right_channel.wav in", args.outdir)


if __name__ == "__main__":
    main()
