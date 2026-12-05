"""First-party single-phrase recognizer trained from local user recordings.

The model stores MFCC-like feature templates and uses dynamic time warping;
it does not contain pretrained weights or transcribed third-party recordings.
"""

from __future__ import annotations

import json
import os
import wave

import numpy as np

from speech_frontend import prepare_speech, resample_audio


TARGET_PHRASE = "안녕하세요"
SAMPLE_RATE = 16000
FRAME_SIZE = 400
FRAME_HOP = 160
FFT_SIZE = 512
MEL_BANDS = 26
COEFFICIENTS = 12


def load_user_wav(path: str) -> np.ndarray:
    """Load a local PCM16 WAV and return mono 16 kHz float audio."""
    with wave.open(path, "rb") as source:
        if source.getcomptype() != "NONE" or source.getsampwidth() != 2:
            raise ValueError(f"PCM16 WAV가 아닙니다: {os.path.basename(path)}")
        rate = source.getframerate()
        channels = source.getnchannels()
        frames = source.getnframes()
        samples = np.frombuffer(source.readframes(frames), dtype="<i2").astype(np.float32) / 32768.0
    if not samples.size:
        raise ValueError(f"빈 녹음입니다: {os.path.basename(path)}")
    if channels > 1:
        samples = samples.reshape(-1, channels).mean(axis=1)
    if rate != SAMPLE_RATE:
        samples = resample_audio(samples, rate, SAMPLE_RATE)
    return samples


def extract_features(audio: np.ndarray) -> np.ndarray:
    """Compute normalized 24-D cepstral and delta features from one utterance."""
    trimmed, info = prepare_speech(audio, SAMPLE_RATE)
    if not info["has_speech"]:
        raise ValueError("발화 구간을 찾지 못했습니다. 마이크 가까이서 다시 녹음하세요.")
    if len(trimmed) < int(SAMPLE_RATE * 0.18):
        raise ValueError("녹음이 너무 짧습니다.")

    emphasized = np.empty_like(trimmed)
    emphasized[0] = trimmed[0]
    emphasized[1:] = trimmed[1:] - 0.97 * trimmed[:-1]
    padded = np.pad(emphasized, (FRAME_SIZE // 2, FRAME_SIZE // 2))
    starts = np.arange(0, max(1, len(emphasized)), FRAME_HOP)
    frames = np.stack([padded[start:start + FRAME_SIZE] for start in starts])
    frames *= np.hamming(FRAME_SIZE).astype(np.float32)[None, :]
    power = np.abs(np.fft.rfft(frames, n=FFT_SIZE, axis=1)) ** 2
    filters = _mel_filterbank()
    log_mel = np.log(np.maximum(power @ filters.T, 1e-8))

    band_index = np.arange(MEL_BANDS, dtype=np.float32) + 0.5
    coefficient_index = np.arange(1, COEFFICIENTS + 1, dtype=np.float32)[:, None]
    dct = np.cos(np.pi / MEL_BANDS * coefficient_index * band_index[None, :])
    cepstra = (2.0 / MEL_BANDS) ** 0.5 * (log_mel @ dct.T)
    delta = np.zeros_like(cepstra)
    delta[1:-1] = (cepstra[2:] - cepstra[:-2]) * 0.5
    features = np.concatenate((cepstra, delta), axis=1)

    mean = features.mean(axis=0, keepdims=True)
    deviation = features.std(axis=0, keepdims=True)
    features = (features - mean) / np.maximum(deviation, 0.08)
    return np.clip(features, -5.0, 5.0).astype(np.float32)


def _mel_filterbank() -> np.ndarray:
    low_mel = _hz_to_mel(80.0)
    high_mel = _hz_to_mel(7600.0)
    mel_points = np.linspace(low_mel, high_mel, MEL_BANDS + 2)
    hz_points = _mel_to_hz(mel_points)
    bins = np.floor((FFT_SIZE + 1) * hz_points / SAMPLE_RATE).astype(int)
    bank = np.zeros((MEL_BANDS, FFT_SIZE // 2 + 1), dtype=np.float32)
    for band in range(MEL_BANDS):
        left, center, right = bins[band:band + 3]
        center = max(center, left + 1)
        right = max(right, center + 1)
        for index in range(left, min(center, bank.shape[1])):
            bank[band, index] = (index - left) / (center - left)
        for index in range(center, min(right, bank.shape[1])):
            bank[band, index] = (right - index) / (right - center)
    return bank


def _hz_to_mel(value: float | np.ndarray) -> float | np.ndarray:
    return 2595.0 * np.log10(1.0 + np.asarray(value) / 700.0)


def _mel_to_hz(value: float | np.ndarray) -> float | np.ndarray:
    return 700.0 * (10.0 ** (np.asarray(value) / 2595.0) - 1.0)


def _load_features(folder: str) -> list[np.ndarray]:
    if not os.path.isdir(folder):
        return []
    utterances = []
    for name in sorted(os.listdir(folder)):
        if name.lower().endswith(".wav"):
            utterances.append(extract_features(load_user_wav(os.path.join(folder, name))))
    return utterances


def _dtw_distance(left: np.ndarray, right: np.ndarray) -> float:
    """Return mean cosine distance along the lowest-cost monotonic alignment."""
    left = left / np.maximum(np.linalg.norm(left, axis=1, keepdims=True), 1e-6)
    right = right / np.maximum(np.linalg.norm(right, axis=1, keepdims=True), 1e-6)
    local = np.clip(1.0 - left @ right.T, 0.0, 2.0)
    rows, columns = local.shape
    radius = max(12, abs(rows - columns) + 4)
    cost = np.full((rows + 1, columns + 1), np.inf, dtype=np.float32)
    length = np.zeros((rows + 1, columns + 1), dtype=np.int32)
    cost[0, 0] = 0.0
    for row in range(1, rows + 1):
        start = max(1, row - radius)
        end = min(columns, row + radius)
        for column in range(start, end + 1):
            choices = (cost[row - 1, column - 1], cost[row - 1, column], cost[row, column - 1])
            step = int(np.argmin(choices))
            if np.isfinite(choices[step]):
                previous_row = row - 1 if step < 2 else row
                previous_column = column - 1 if step != 1 else column
                cost[row, column] = choices[step] + local[row - 1, column - 1]
                length[row, column] = length[previous_row, previous_column] + 1
    if not np.isfinite(cost[rows, columns]) or length[rows, columns] == 0:
        return 2.0
    return float(cost[rows, columns] / length[rows, columns])


def train_model(samples_directory: str, model_path: str) -> dict:
    """Build a personal template model from target and non-target recordings."""
    target = _load_features(os.path.join(samples_directory, "target"))
    other = _load_features(os.path.join(samples_directory, "other"))
    if len(target) < 3:
        raise ValueError("'안녕하세요' 샘플을 최소 3개 녹음하세요. 권장 개수는 5개입니다.")
    if len(other) < 3:
        raise ValueError("다른 문장 샘플을 최소 3개 녹음하세요. 권장 개수는 5개입니다.")

    positive_distances = []
    for index, sample in enumerate(target):
        references = target[:index] + target[index + 1:]
        positive_distances.append(min(_dtw_distance(sample, ref) for ref in references))
    threshold = float(np.clip(np.percentile(positive_distances, 90) * 1.6 + 0.04, 0.16, 0.85))

    model = {
        "version": 1,
        "phrase": TARGET_PHRASE,
        "feature": "mfcc12+delta12-cmvn-v1",
        "distance": "cosine-dtw-v1",
        "positive_threshold": threshold,
        "negative_margin": 0.06,
        "target_templates": [sample.tolist() for sample in target],
        "other_templates": [sample.tolist() for sample in other],
    }
    os.makedirs(os.path.dirname(os.path.abspath(model_path)), exist_ok=True)
    temporary = model_path + ".tmp"
    with open(temporary, "w", encoding="utf-8") as destination:
        json.dump(model, destination, ensure_ascii=False, separators=(",", ":"))
    os.replace(temporary, model_path)
    return {
        "target_samples": len(target),
        "other_samples": len(other),
        "positive_threshold": threshold,
        "positive_calibration": positive_distances,
    }


def recognize_file(audio_path: str, model_path: str) -> dict:
    """Match one utterance to the enrolled phrase or reject it."""
    if not os.path.isfile(model_path):
        raise ValueError("자체 모델이 없습니다. 음성 샘플을 녹음하고 모델 학습을 누르세요.")
    with open(model_path, "r", encoding="utf-8") as source:
        model = json.load(source)
    features = extract_features(load_user_wav(audio_path))
    target = [np.asarray(item, dtype=np.float32) for item in model["target_templates"]]
    other = [np.asarray(item, dtype=np.float32) for item in model["other_templates"]]
    target_score = min(_dtw_distance(features, item) for item in target)
    other_score = min(_dtw_distance(features, item) for item in other)
    matched = (
        target_score <= float(model["positive_threshold"])
        and target_score + float(model["negative_margin"]) < other_score
    )
    return {
        "matched": matched,
        "text": str(model["phrase"]) if matched else "",
        "target_score": target_score,
        "other_score": other_score,
        "threshold": float(model["positive_threshold"]),
    }
