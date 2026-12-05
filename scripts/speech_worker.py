"""Persistent offline worker for Korean transcription and the experimental keyword model."""

import json
import os
import sys
import time
from glob import glob

from faster_whisper import WhisperModel
import av
import numpy as np
from keyword_model import train_model


ASR_MODEL = None
ASR_MODEL_NAME = ""


def write_json(path, value):
    temporary = path + ".tmp"
    with open(temporary, "w", encoding="utf-8") as target:
        json.dump(value, target, ensure_ascii=True)
    os.replace(temporary, path)


def load_cached_model():
    """Open the highest-quality supported Whisper model already cached locally."""
    cache_root = os.path.join(os.path.expanduser("~"), ".cache", "huggingface", "hub")
    required = ("config.json", "model.bin", "tokenizer.json", "vocabulary.txt")
    for model_name in ("large-v3", "medium", "small", "base"):
        snapshots = glob(os.path.join(
            cache_root,
            f"models--Systran--faster-whisper-{model_name}",
            "snapshots",
            "*",
        ))
        for snapshot in sorted(snapshots, reverse=True):
            if all(os.path.isfile(os.path.join(snapshot, name)) for name in required):
                model = WhisperModel(snapshot, device="cpu", compute_type="int8", cpu_threads=4)
                return model, model_name
    raise RuntimeError("로컬 캐시에서 faster-whisper 모델을 찾지 못했습니다. 네트워크 다운로드는 하지 않습니다.")


def decode_speech_wav(audio_path):
    """Read mono 16 kHz samples with the PyAV version installed on this PC."""
    resampler = av.AudioResampler(format="s16", layout="mono", rate=16000)
    chunks = []
    with av.open(audio_path, mode="r") as container:
        for frame in container.decode(audio=0):
            chunks.extend(out.to_ndarray().reshape(-1) for out in resampler.resample(frame))
        chunks.extend(out.to_ndarray().reshape(-1) for out in resampler.resample(None))
    if not chunks:
        raise ValueError("음성 데이터가 없는 파일입니다.")
    return np.concatenate(chunks).astype(np.float32) / 32768.0


def transcribe_file(audio_path, is_live=False, hotwords=""):
    """Decode audio once and favor low latency for provisional captions."""
    audio = decode_speech_wav(audio_path)
    hints = ' '.join(part.strip() for part in hotwords[:160].split(',') if part.strip())
    segments, info = ASR_MODEL.transcribe(
        audio,
        language="ko",
        beam_size=1 if is_live else 5,
        temperature=0.0 if is_live else (0.0, 0.2, 0.4, 0.6, 0.8, 1.0),
        vad_filter=True,
        vad_parameters={
            "min_silence_duration_ms": 250 if is_live else 500,
            "speech_pad_ms": 180 if is_live else 400,
        },
        hotwords=hints or None,
        condition_on_previous_text=not is_live,
    )
    text_segments = [segment.text.strip() for segment in segments if segment.text.strip()]
    return {
        "text": " ".join(text_segments).strip(),
        "segments": text_segments,
        "language": info.language,
    }


def main():
    if len(sys.argv) != 4:
        return 2
    mailbox, samples_directory, model_path = sys.argv[1:]
    os.makedirs(mailbox, exist_ok=True)
    os.makedirs(samples_directory, exist_ok=True)
    status_path = os.path.join(mailbox, "status.json")
    request_path = os.path.join(mailbox, "request.json")
    response_path = os.path.join(mailbox, "response.json")
    model_exists = os.path.isfile(model_path)
    try:
        global ASR_MODEL, ASR_MODEL_NAME
        ASR_MODEL, ASR_MODEL_NAME = load_cached_model()
        write_json(status_path, {
            "state": "ready",
            "asr_ready": True,
            "model_name": ASR_MODEL_NAME,
            "model_trained": model_exists,
        })
    except Exception as error:
        write_json(status_path, {"state": "error", "error": str(error)})
        return 1

    while True:
        if os.path.exists(os.path.join(mailbox, "stop")):
            return 0
        if not os.path.exists(request_path):
            time.sleep(0.06)
            continue
        request = {}
        try:
            with open(request_path, "r", encoding="utf-8") as source:
                request = json.load(source)
            os.remove(request_path)
            kind = request.get("kind", "file")
            if kind == "train":
                result = train_model(samples_directory, model_path)
                write_json(status_path, {
                    "state": "ready",
                    "asr_ready": True,
                    "model_name": ASR_MODEL_NAME,
                    "model_trained": True,
                })
                response = {"ok": True, "kind": kind, **result}
            else:
                result = transcribe_file(request["path"], is_live=(kind == "live"), hotwords=request.get("hotwords", ""))
                result["matched"] = bool(result["text"])
                response = {"ok": True, "kind": kind, **result}
            response["id"] = request.get("id", "")
            write_json(response_path, response)
        except Exception as error:
            write_json(response_path, {
                "id": request.get("id", ""),
                "kind": request.get("kind", "file"),
                "ok": False,
                "error": str(error),
            })


if __name__ == "__main__":
    raise SystemExit(main())
