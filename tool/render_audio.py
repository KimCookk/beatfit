"""Render the supplied breath/beat recordings into exact-duration offline cues.

Run after replacing assets/audio/source/*.mp3. Requires ffmpeg on PATH.
Pitch is preserved when fitting a breath to the configured phase duration.
Rendered WAVs are committed so app builds do not require ffmpeg.
"""
from array import array
from pathlib import Path
import argparse
import math
import shutil
import subprocess
import sys
import wave

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "assets/audio/source"
OUTPUT = ROOT / "assets/audio/rendered"
RATE = 44100


def decode(path, filters=None):
    args = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-i", str(path)]
    if filters:
        args += ["-af", filters]
    result = subprocess.run(
        args + ["-f", "s16le", "-ac", "1", "-ar", str(RATE), "pipe:1"],
        check=True, capture_output=True,
    )
    samples = array("h", result.stdout)
    if sys.byteorder != "little":
        samples.byteswap()
    if not samples:
        raise ValueError(f"Empty recording: {path.name}")
    return samples


def tempo_filter(ratio):
    values = []
    while ratio > 2:
        values.append(2)
        ratio /= 2
    while ratio < 0.5:
        values.append(0.5)
        ratio /= 0.5
    values.append(ratio)
    return ",".join(f"atempo={value:.10f}" for value in values)


def normalize(samples, target):
    peak = max(abs(value) for value in samples) or 1
    return [value / peak * target for value in samples]


def write(name, samples):
    pcm = array("h", (round(max(-1, min(1, value)) * 32767) for value in samples))
    if sys.byteorder != "little":
        pcm.byteswap()
    with wave.open(str(OUTPUT / name), "wb") as output:
        output.setnchannels(1)
        output.setsampwidth(2)
        output.setframerate(RATE)
        output.writeframes(pcm.tobytes())


def phase(name, seconds, breath, beat, every_second):
    original = decode(SOURCE / breath)
    ratio = (len(original) / RATE) / seconds
    fitted = normalize(decode(SOURCE / breath, tempo_filter(ratio)), 0.16)
    result = [0.0] * (seconds * RATE)
    for i, value in enumerate(fitted[:len(result)]):
        # Fade boundaries to prevent clicks when a clip is padded or trimmed.
        fade = min(1.0, i / (RATE * 0.01), (len(result) - 1 - i) / (RATE * 0.01))
        result[i] = value * max(0, fade)
    rhythm = normalize(decode(SOURCE / beat), 0.65)
    for second in range(seconds if every_second else 1):
        offset = second * RATE
        for i, value in enumerate(rhythm[:RATE]):
            result[offset + i] += value
    assert len(result) == seconds * RATE
    assert all(math.isfinite(value) and abs(value) <= 1 for value in result)
    write(f"{name}_{seconds}.wav", result)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--phase-start-only", action="store_true")
    args = parser.parse_args()
    if not shutil.which("ffmpeg"):
        raise SystemExit("Install ffmpeg to regenerate audio assets.")
    OUTPUT.mkdir(parents=True, exist_ok=True)
    for seconds in range(1, 6):
        phase("contraction", seconds, "exhale.mp3", "contraction_beat.mp3", not args.phase_start_only)
    for seconds in range(1, 9):
        phase("release", seconds, "inhale.mp3", "release_beat.mp3", not args.phase_start_only)
    for name, source in [("preparation_tick", "contraction_beat.mp3"),
                         ("preparation_start", "release_beat.mp3")]:
        beat = normalize(decode(SOURCE / source), 0.65)
        # The final second contains only the start cue, never tick + start.
        write(f"{name}.wav", beat[:RATE] + [0.0] * max(0, RATE - len(beat)))
    write("start_gap.wav", [0.0] * RATE)
    print("Rendered 16 mono PCM cues at 44,100 Hz; each phase has an exact whole-second duration.")


if __name__ == "__main__":
    main()
