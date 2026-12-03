#!/usr/bin/env python3
"""Tempo tracker for Diffuse's Live Beats.

Ports Diffuse for Windows' BpmDetector: four-band spectral flux on the default
sink monitor, resampled autocorrelation over a 6 s window with a 120 BPM
perceptual prior and parabolic sub-sample lag refinement. Prints one JSON
object per estimate on stdout:

    {"bpm": 124.3, "confidence": 0.62}

The QML controller advances a phase at that tempo and shapes the pulse.

Requires: parec (pulseaudio-utils, also shipped by pipewire-pulse) and numpy.
"""
import json
import math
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
FFT_SIZE = 1024
GRID_RATE = 40.0
WINDOW_SECONDS = 6.0
MIN_SPAN_SECONDS = 2.5
ESTIMATE_INTERVAL = 0.25
SILENCE_TIMEOUT = 1.5
MIN_BPM = 60.0
MAX_BPM = 180.0
MAX_SAMPLES = 512
GRID_SIZE = int(WINDOW_SECONDS * GRID_RATE)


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


class BpmDetector:
    def __init__(self):
        self.hann = 0.5 * (1.0 - np.cos(2.0 * np.pi * np.arange(FFT_SIZE) / (FFT_SIZE - 1)))
        self.bin_hz = RATE / FFT_SIZE
        self.reset()

    def reset(self):
        self.times = deque(maxlen=MAX_SAMPLES)
        self.onsets = deque(maxlen=MAX_SAMPLES)
        self.prev_bands = [0.0, 0.0, 0.0, 0.0]
        self.avg_flux = 0.0
        self.last_active = 0.0
        self.last_estimate = 0.0
        self.last_sample = 0.0
        self.bpm = 0.0
        self.confidence = 0.0

    def band(self, magnitudes, low_hz, high_hz):
        lo = max(1, min(int(low_hz / self.bin_hz), len(magnitudes) - 1))
        hi = max(lo, min(int(high_hz / self.bin_hz), len(magnitudes) - 1))
        seg = magnitudes[lo:hi + 1]
        if len(seg) == 0:
            return 0.0
        mean = float(np.mean(seg))
        return min(4.0, mean * mean * 16.0)

    def update(self, samples, now):
        """samples: FFT_SIZE mono floats. Returns nothing; read .bpm/.confidence."""
        magnitudes = np.abs(np.fft.rfft(samples * self.hann)) / (FFT_SIZE * 0.25)
        bands = [self.band(magnitudes, 60.0, 250.0),
                 self.band(magnitudes, 250.0, 500.0),
                 self.band(magnitudes, 500.0, 2000.0),
                 self.band(magnitudes, 2000.0, 16000.0)]

        dt = 0.02 if self.last_sample <= 0.0 else max(0.0, min(0.25, now - self.last_sample))
        self.last_sample = now

        total = sum(bands)
        flux = (max(0.0, bands[0] - self.prev_bands[0]) * 1.4 +
                max(0.0, bands[1] - self.prev_bands[1]) * 0.9 +
                max(0.0, bands[2] - self.prev_bands[2]) * 0.35)
        self.prev_bands = bands

        if total > 1e-4:
            self.last_active = now
        elif self.last_active > 0.0 and now - self.last_active > SILENCE_TIMEOUT:
            self.confidence = max(0.0, self.confidence - dt * 0.8)
            if self.confidence < 0.05:
                self.bpm = 0.0
                self.confidence = 0.0
            return

        self.avg_flux += 0.08 * (flux - self.avg_flux)
        onset = max(0.0, flux - self.avg_flux * 1.12)
        self.times.append(now)
        self.onsets.append(onset)

        if now - self.last_estimate >= ESTIMATE_INTERVAL:
            self.last_estimate = now
            self._estimate(now)

    def _estimate(self, now):
        if len(self.times) < 32:
            return
        span = now - self.times[0]
        if span < MIN_SPAN_SECONDS:
            return

        window = min(WINDOW_SECONDS, span)
        n = min(GRID_SIZE, int(round(window * GRID_RATE)))
        if n < 80:
            return

        start = now - (n - 1) / GRID_RATE
        grid_t = start + np.arange(n) / GRID_RATE
        grid = np.interp(grid_t, np.asarray(self.times), np.asarray(self.onsets))
        mean = float(np.mean(grid))
        grid = grid - mean
        variance = float(np.dot(grid, grid))
        if variance < 1e-6:
            self.confidence = max(0.0, self.confidence - 0.1)
            if self.confidence < 0.05:
                self.bpm = 0.0
            return

        lag_min = max(1, int(math.floor(GRID_RATE * 60.0 / MAX_BPM)))
        lag_max = min(n // 2 - 1, int(math.ceil(GRID_RATE * 60.0 / MIN_BPM)))
        if lag_max <= lag_min + 2:
            return

        corr = {}
        best_lag = lag_min
        best_score = -1e30
        for lag in range(max(1, lag_min - 1), min(n // 2, lag_max + 2)):
            a = grid[:n - lag]
            b = grid[lag:]
            denom = math.sqrt(float(np.dot(a, a)) * float(np.dot(b, b)))
            r = float(np.dot(a, b)) / denom if denom > 1e-9 else 0.0
            corr[lag] = r
            if lag_min <= lag <= lag_max:
                bpm = 60.0 * GRID_RATE / lag
                octv = math.log(bpm / 120.0, 2.0)
                prior = math.exp(-0.5 * (octv / 0.55) ** 2)
                score = r * (0.75 + 0.25 * prior)
                if score > best_score:
                    best_score = score
                    best_lag = lag

        refined = float(best_lag)
        if lag_min < best_lag < lag_max and best_lag - 1 in corr and best_lag + 1 in corr:
            y0, y1, y2 = corr[best_lag - 1], corr[best_lag], corr[best_lag + 1]
            denom = y0 - 2.0 * y1 + y2
            if abs(denom) > 1e-6:
                refined += max(-0.5, min(0.5, 0.5 * (y0 - y2) / denom))

        cand_bpm = 60.0 * GRID_RATE / refined
        cand_conf = max(0.0, min(1.0, (corr[best_lag] - 0.12) / 0.38))

        if self.bpm <= 0.0:
            if cand_conf >= 0.30:
                self.bpm = cand_bpm
        elif cand_conf >= 0.22:
            rel = abs(cand_bpm - self.bpm) / self.bpm
            if rel < 0.16:
                self.bpm += 0.22 * (cand_bpm - self.bpm)
            elif cand_conf >= 0.52:
                self.bpm += 0.35 * (cand_bpm - self.bpm)

        self.confidence += 0.25 * (cand_conf - self.confidence)
        if self.confidence < 0.08:
            self.bpm = 0.0


def main():
    detector = BpmDetector()
    last_emit = 0.0
    last_bpm = -1.0
    last_conf = -1.0

    while True:
        stream = open_monitor()
        if stream is None:
            return
        try:
            while True:
                mono = read_block(stream.stdout, FFT_SIZE)
                if mono is None:
                    break
                now = time.monotonic()
                detector.update(mono, now)

                if now - last_emit >= 0.25:
                    last_emit = now
                    bpm = round(detector.bpm, 1)
                    conf = round(detector.confidence, 3)
                    if bpm != last_bpm or abs(conf - last_conf) >= 0.02:
                        last_bpm, last_conf = bpm, conf
                        print(json.dumps({"bpm": bpm, "confidence": conf}), flush=True)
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
