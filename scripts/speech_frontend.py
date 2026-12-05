"""Small in-house speech front end: framing, energy VAD, and pitch diagnostics.

This module does not recognize words. It prepares and describes audio before an
ASR adapter; it contains no copied ASR implementation or pretrained weights.
"""

from __future__ import annotations

import numpy as np


def resample_audio(audio: np.ndarray, source_rate: int, target_rate: int) -> np.ndarray:
    """Resample mono audio with an in-house windowed-sinc anti-alias filter."""
    samples = np.asarray(audio, dtype=np.float32).reshape(-1)
    if source_rate <= 0 or target_rate <= 0:
        raise ValueError("샘플레이트는 양수여야 합니다.")
    if samples.size == 0 or source_rate == target_rate:
        return samples.copy()

    ratio = source_rate / target_rate
    output_size = max(1, round(samples.size / ratio))
    cutoff = 0.5 * min(1.0, target_rate / source_rate)
    half_width = max(12, int(np.ceil(12.0 * max(1.0, ratio))))
    offsets = np.arange(-half_width, half_width + 1, dtype=np.int64)
    output = np.empty(output_size, dtype=np.float32)
    kaiser_beta = 8.6
    kaiser_norm = np.i0(kaiser_beta)

    for start in range(0, output_size, 4096):
        end = min(output_size, start + 4096)
        positions = np.arange(start, end, dtype=np.float64) * ratio
        centers = np.floor(positions).astype(np.int64)
        source_indices = centers[:, None] + offsets[None, :]
        distance = positions[:, None] - source_indices
        normalized_distance = distance / half_width
        window = np.i0(
            kaiser_beta * np.sqrt(np.maximum(0.0, 1.0 - normalized_distance ** 2))
        ) / kaiser_norm
        window[np.abs(normalized_distance) > 1.0] = 0.0
        kernel = 2.0 * cutoff * np.sinc(2.0 * cutoff * distance) * window

        valid = (source_indices >= 0) & (source_indices < samples.size)
        kernel *= valid
        safe_indices = np.clip(source_indices, 0, samples.size - 1)
        weight_sum = np.sum(kernel, axis=1)
        weighted_samples = np.sum(samples[safe_indices] * kernel, axis=1)
        output[start:end] = (weighted_samples / np.maximum(weight_sum, 1e-12)).astype(np.float32)

    return output


def frame_signal(audio: np.ndarray, sample_rate: int, frame_ms: float = 25.0,
                 hop_ms: float = 10.0) -> tuple[np.ndarray, int]:
    """Return overlapping, Hann-windowed frames and their hop in samples."""
    mono = np.asarray(audio, dtype=np.float32).reshape(-1)
    frame_size = max(1, round(sample_rate * frame_ms / 1000.0))
    hop = max(1, round(sample_rate * hop_ms / 1000.0))
    if mono.size < frame_size:
        mono = np.pad(mono, (0, frame_size - mono.size))
    count = 1 + (mono.size - frame_size) // hop
    starts = np.arange(count, dtype=np.int64) * hop
    frames = np.stack([mono[start:start + frame_size] for start in starts])
    frames -= frames.mean(axis=1, keepdims=True)
    frames *= np.hanning(frame_size).astype(np.float32)[None, :]
    return frames, hop


def energy_vad(audio: np.ndarray, sample_rate: int) -> dict:
    """Detect coarse speech boundaries from adaptive frame energy and ZCR."""
    mono = np.asarray(audio, dtype=np.float32).reshape(-1)
    if mono.size == 0:
        return {"has_speech": False, "speech_start": 0, "speech_end": 0,
                "speech_seconds": 0.0, "rms_db": -120.0, "pitch_hz": 0.0}

    raw_frames, hop = frame_signal(mono, sample_rate)
    rms = np.sqrt(np.mean(raw_frames * raw_frames, axis=1) + 1e-12)
    crossings = np.mean((raw_frames[:, 1:] * raw_frames[:, :-1]) < 0, axis=1)
    rms_db = 20.0 * np.log10(np.maximum(rms, 1e-6))

    # Estimate room/device noise from the quiet lower-energy portion, then use
    # hysteresis and short-gap filling to avoid flicker at syllable boundaries.
    noise_db = float(np.percentile(rms_db, 20))
    typical_db = float(np.percentile(rms_db, 75))
    if typical_db < -55.0:
        return {"has_speech": False, "speech_start": 0, "speech_end": 0,
                "speech_seconds": 0.0, "rms_db": float(np.max(rms_db)),
                "pitch_hz": 0.0}
    threshold_db = max(-52.0, noise_db + 9.0)
    # If nearly every frame contains speech, the lower percentile is speech,
    # not room noise. Cap the threshold below the typical active level.
    threshold_db = min(threshold_db, typical_db - 4.0)
    active = (rms_db >= threshold_db) & (crossings < 0.48)
    active = _fill_short_gaps(active, max(1, round(0.15 * sample_rate / hop)))
    active = _remove_short_runs(active, max(2, round(0.08 * sample_rate / hop)))
    indices = np.flatnonzero(active)
    if indices.size == 0:
        return {"has_speech": False, "speech_start": 0, "speech_end": 0,
                "speech_seconds": 0.0, "rms_db": float(np.max(rms_db)),
                "pitch_hz": 0.0}

    first = int(indices[0])
    last = int(indices[-1])
    frame_size = raw_frames.shape[1]
    start_sample = first * hop
    end_sample = min(mono.size, last * hop + frame_size)
    pitch = _median_pitch(raw_frames[indices], sample_rate)
    return {
        "has_speech": True,
        "speech_start": start_sample,
        "speech_end": end_sample,
        "speech_seconds": (end_sample - start_sample) / sample_rate,
        "rms_db": float(np.max(rms_db[indices])),
        "pitch_hz": pitch,
    }


def _fill_short_gaps(mask: np.ndarray, max_gap: int) -> np.ndarray:
    result = mask.copy()
    starts = np.flatnonzero(np.diff(np.pad(result.astype(np.int8), (1, 0))) == 1)
    ends = np.flatnonzero(np.diff(np.pad(result.astype(np.int8), (0, 1))) == -1)
    for left, right in zip(ends[:-1], starts[1:]):
        if right - left <= max_gap:
            result[left:right] = True
    return result


def _remove_short_runs(mask: np.ndarray, min_run: int) -> np.ndarray:
    result = mask.copy()
    edges = np.diff(np.pad(result.astype(np.int8), (1, 1)))
    starts = np.flatnonzero(edges == 1)
    ends = np.flatnonzero(edges == -1)
    for start, end in zip(starts, ends):
        if end - start < min_run:
            result[start:end] = False
    return result


def _median_pitch(frames: np.ndarray, sample_rate: int) -> float:
    """Coarse autocorrelation F0 estimate for diagnostics, not voice identity."""
    min_lag = max(2, sample_rate // 400)
    max_lag = min(frames.shape[1] // 2, sample_rate // 65)
    estimates = []
    for frame in frames[::max(1, len(frames) // 30)]:
        energy = float(np.dot(frame, frame))
        if energy < 1e-5:
            continue
        correlation = np.correlate(frame, frame, mode="full")[len(frame) - 1:]
        region = correlation[min_lag:max_lag + 1]
        if not region.size:
            continue
        lag = min_lag + int(np.argmax(region))
        if correlation[lag] / energy < 0.3:
            continue
        estimates.append(sample_rate / lag)
    return float(np.median(estimates)) if estimates else 0.0


def prepare_speech(audio: np.ndarray, sample_rate: int) -> tuple[np.ndarray, dict]:
    """Trim leading/trailing non-speech and return analysis metadata."""
    info = energy_vad(audio, sample_rate)
    if not info["has_speech"]:
        return np.asarray(audio, dtype=np.float32).reshape(-1), info
    return np.asarray(audio, dtype=np.float32).reshape(-1)[
        info["speech_start"]:info["speech_end"]
    ], info
