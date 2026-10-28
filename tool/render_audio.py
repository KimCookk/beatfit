"""Render the supplied breath/beat recordings into short offline assets.

Run after replacing assets/audio/source/*.mp3. Requires ffmpeg on PATH.
Rendered WAVs are committed so app builds do not require ffmpeg.

The new set is time-independent: the Phase Clock (native) drives timing and the
audio merely follows it. We render two short one-shot breathing Cues and two
single-tick metronome sources that native repeats per second.

New rendered set: inhale.wav, exhale.wav, tick_active.wav, tick_return.wav.
"""
from array import array
from pathlib import Path
import shutil
import subprocess
import sys
import wave

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "assets/audio/source"
OUTPUT = ROOT / "assets/audio/rendered"
RATE = 44100

# Short one-shot breathing cues: (output, source, max seconds, gain).
CUES = [
    ("inhale.wav", "inhale.mp3", 0.9, 0.6),
    ("exhale.wav", "exhale.mp3", 0.9, 0.6),
]
# Single metronome ticks; native repeats one tick per second.
TICKS = [
    ("tick_active.wav", "contraction_beat.mp3", 0.2, 0.65),
    ("tick_return.wav", "release_beat.mp3", 0.2, 0.65),
]
# Fade applied to both ends to avoid clicks when trimming/padding (seconds).
FADE_SECONDS = 0.01


def decode(path):
    result = subprocess.run(
        ["ffmpeg", "-hide_banner", "-loglevel", "error", "-i", str(path),
         "-f", "s16le", "-ac", "1", "-ar", str(RATE), "pipe:1"],
        check=True, capture_output=True,
    )
    samples = array("h", result.stdout)
    if sys.byteorder != "little":
        samples.byteswap()
    if not samples:
        raise ValueError(f"Empty recording: {path.name}")
    return samples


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


def render(name, source, max_seconds, gain):
    fitted = normalize(decode(SOURCE / source), gain)
    total = min(len(fitted), round(max_seconds * RATE))
    fade = max(1, round(FADE_SECONDS * RATE))
    result = [0.0] * total
    for i in range(total):
        envelope = min(1.0, (i + 1) / fade, (total - i) / fade)
        result[i] = fitted[i] * max(0.0, envelope)
    write(name, result)


def main():
    if not shutil.which("ffmpeg"):
        raise SystemExit("Install ffmpeg to regenerate audio assets.")
    OUTPUT.mkdir(parents=True, exist_ok=True)
    for name, source, max_seconds, gain in CUES + TICKS:
        render(name, source, max_seconds, gain)
    print("Rendered 4 mono PCM assets at 44,100 Hz: "
          "inhale.wav, exhale.wav, tick_active.wav, tick_return.wav.")


if __name__ == "__main__":
    main()
