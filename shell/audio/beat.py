#!/usr/bin/env python3
"""Emit one strength value per detected kick onset from the default sink monitor.

Diffuse for Windows uses WASAPI loopback + BPM detection; the closest honest
equivalent on PipeWire/PulseAudio is an energy-onset detector on the monitor
source. Prints one value in [0.25, 1.0] per detected beat, then keeps
streaming until the parent process closes the pipe.

Requires: parec (pulseaudio-utils, also shipped by pipewire-pulse) and numpy.
"""
import shutil
import subprocess
import sys
import time
from collections import deque

try:
    import numpy as np
except ImportError:
    print("diffuse: beat detection needs numpy (e.g. pacman -S python-numpy)",
          file=sys.stderr)
    sys.exit(2)

RATE = 44100
BLOCK = 1024
HISTORY = 48          # ~1.1 s of context
REFRACTORY = 0.22     # seconds between beats


def open_monitor():
    if shutil.which("parec") is None:
        print("diffuse: beat detection needs parec (e.g. pacman -S pulseaudio-utils)",
              file=sys.stderr)
        return None
    return subprocess.Popen(
        ["parec", "--format=float32le", f"--rate={RATE}", "--channels=2",
         "--latency-msec=20", "--device=@DEFAULT_MONITOR@"],
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, bufsize=0)


def read_block(stream, frames):
    need = frames * 2 * 4
    data = bytearray()
    while len(data) < need:
        chunk = stream.read(need - len(data))
        if not chunk:
            return None
        data.extend(chunk)
    return np.frombuffer(data, dtype="<f4").reshape(-1, 2).mean(axis=1)


def main():
    window = np.hanning(BLOCK)
    history = deque([0.0] * HISTORY, maxlen=HISTORY)
    last_beat = 0.0

    while True:
        stream = open_monitor()
        if stream is None:
            return
        try:
            while True:
                mono = read_block(stream.stdout, BLOCK)
                if mono is None:
                    break
                spectrum = np.abs(np.fft.rfft(mono * window))
                low = float(np.sum(spectrum[1:6] ** 2))
                average = float(np.mean(history)) + 1e-9
                ratio = low / average
                now = time.monotonic()
                if ratio > 1.45 and low > 1e-6 and now - last_beat > REFRACTORY:
                    last_beat = now
                    strength = min(1.0, 0.25 + (ratio - 1.45) / 2.5)
                    print(f"{strength:.3f}", flush=True)
                history.append(low)
        except (BrokenPipeError, KeyboardInterrupt):
            return
        finally:
            stream.terminate()
            try:
                stream.wait(timeout=1)
            except subprocess.TimeoutExpired:
                stream.kill()
        time.sleep(2.0)


if __name__ == "__main__":
    main()
