"""Direct PSOLA pitch-shift prototype for PCM16 WAV voice recordings."""

import json
import math
import sys
import time
import wave

import numpy as np


def read_pcm16(path):
    with wave.open(path, "rb") as source:
        if source.getcomptype() != "NONE" or source.getsampwidth() != 2:
            raise ValueError("PCM 16-bit WAV 파일만 지원합니다.")
        sample_rate = source.getframerate()
        channels = source.getnchannels()
        frames = source.getnframes()
        audio = np.frombuffer(source.readframes(frames), dtype="<i2")
    if frames == 0:
        raise ValueError("음성 파일이 비어 있습니다.")
    return audio.reshape(frames, channels).astype(np.float32) / 32768.0, sample_rate


def estimate_pitch(mono, sample_rate):
    """Estimate voiced-frame F0 with windowed autocorrelation."""
    hop = max(1, round(sample_rate * 0.01))
    window_size = max(64, round(sample_rate * 0.04))
    half = window_size // 2
    positions = np.arange(0, len(mono), hop, dtype=np.int32)
    frequencies = np.zeros(len(positions), dtype=np.float32)
    window = np.hanning(window_size).astype(np.float32)
    min_lag = max(2, sample_rate // 400)
    max_lag = min(window_size // 2, sample_rate // 55)
    fft_size = 1 << (2 * window_size - 1).bit_length()

    padded = np.pad(mono, (half, half))
    for frame_index, center in enumerate(positions):
        frame = padded[center : center + window_size].copy()
        frame -= frame.mean()
        frame *= window
        spectrum = np.fft.rfft(frame, n=fft_size)
        # Keep one extra lag for parabolic interpolation at the upper F0 bound.
        autocorrelation = np.fft.irfft(spectrum * spectrum.conjugate())[: max_lag + 2]
        energy = float(autocorrelation[0])
        if energy < 1e-7:
            continue

        normalized = autocorrelation[min_lag : max_lag + 1] / energy
        strongest = int(np.argmax(normalized))
        peak_value = float(normalized[strongest])
        if peak_value < 0.28:
            continue

        # Prefer the first strong periodic peak to reduce octave-down errors.
        threshold = peak_value * 0.88
        local_peaks = np.flatnonzero(
            (normalized[1:-1] >= normalized[:-2])
            & (normalized[1:-1] >= normalized[2:])
            & (normalized[1:-1] >= threshold)
        ) + 1
        candidates = local_peaks if local_peaks.size else np.asarray([strongest])
        if candidates.size:
            peak = int(candidates[0]) + min_lag
        else:
            peak = strongest + min_lag

        # Parabolic interpolation between adjacent autocorrelation samples gives
        # a fractional period and reduces pitch error at non-integer lags.
        left, center_value, right = autocorrelation[peak - 1 : peak + 2]
        curvature = float(left - 2.0 * center_value + right)
        offset = 0.5 * float(left - right) / curvature if abs(curvature) > 1e-12 else 0.0
        period = peak + float(np.clip(offset, -0.5, 0.5))
        frequencies[frame_index] = sample_rate / period

    # Median smooth only voiced estimates; unvoiced frames remain unvoiced.
    raw = frequencies.copy()
    for index, value in enumerate(raw):
        if value <= 0:
            continue
        neighborhood = raw[max(0, index - 2) : min(len(raw), index + 3)]
        valid = neighborhood[neighborhood > 0]
        if valid.size:
            frequencies[index] = np.median(valid)

    return positions, frequencies, hop


def voiced_segments(frequencies, frame_positions, min_frames=3):
    voiced = frequencies > 0
    edges = np.diff(np.pad(voiced.astype(np.int8), (1, 1)))
    starts = np.flatnonzero(edges == 1)
    ends = np.flatnonzero(edges == -1)
    return [
        (int(frame_positions[start]), int(frame_positions[end - 1]), start, end - 1)
        for start, end in zip(starts, ends)
        if end - start >= min_frames
    ]


def nearest_mark(marks, position):
    index = int(np.searchsorted(marks, position))
    if index <= 0:
        return int(marks[0])
    if index >= len(marks):
        return int(marks[-1])
    before, after = int(marks[index - 1]), int(marks[index])
    return before if position - before <= after - position else after


def process_channel(channel, positions, frequencies, segments, sample_rate, pitch_ratio):
    output = np.zeros_like(channel, dtype=np.float32)
    weights = np.zeros_like(channel, dtype=np.float32)
    hann_cache = {}

    for start, end, first_frame, last_frame in segments:
        if end <= start:
            continue
        frame_positions = positions[first_frame : last_frame + 1]
        frame_frequencies = frequencies[first_frame : last_frame + 1]

        # Place analysis marks on positive waveform peaks at the estimated F0.
        analysis_marks = []
        source_position = start
        while source_position <= end:
            current_f0 = float(np.interp(source_position, frame_positions, frame_frequencies))
            period = max(2, round(sample_rate / max(current_f0, 1.0)))
            search_radius = max(1, period // 4)
            low = max(0, source_position - search_radius)
            high = min(len(channel), source_position + search_radius + 1)
            if high <= low:
                break
            mark = low + int(np.argmax(channel[low:high]))
            if analysis_marks and mark <= analysis_marks[-1]:
                mark = analysis_marks[-1] + period
            analysis_marks.append(mark)
            source_position = mark + period

        if len(analysis_marks) < 2:
            continue
        analysis_marks_array = np.asarray(analysis_marks, dtype=np.int32)

        # Synthesis marks are closer for a thinner/higher pitch and farther for a
        # thicker/lower pitch. Source marks follow the original timeline.
        synthesis_position = analysis_marks[0]
        while synthesis_position <= end:
            current_f0 = float(np.interp(synthesis_position, frame_positions, frame_frequencies))
            period = max(2, round(sample_rate / max(current_f0, 1.0)))
            source_mark = nearest_mark(analysis_marks_array, synthesis_position)
            radius = period
            grain_length = radius * 2 + 1
            window = hann_cache.get(grain_length)
            if window is None:
                window = np.hanning(grain_length).astype(np.float32)
                hann_cache[grain_length] = window

            # Clip source and destination using one shared grain-relative range.
            # Clipping each center independently can produce mismatched array
            # lengths near the start/end of a recording.
            grain_start = max(-radius, -source_mark, -synthesis_position)
            grain_end = min(
                radius + 1,
                len(channel) - source_mark,
                len(channel) - synthesis_position,
            )
            if grain_end <= grain_start:
                synthesis_position += max(1, round(period / pitch_ratio))
                continue

            source_low = source_mark + grain_start
            source_high = source_mark + grain_end
            dest_low = synthesis_position + grain_start
            dest_high = synthesis_position + grain_end
            window_low = grain_start + radius
            window_high = grain_end + radius
            grain_window = window[window_low:window_high]
            output[dest_low:dest_high] += channel[source_low:source_high] * grain_window
            weights[dest_low:dest_high] += grain_window
            synthesis_position += max(1, round(period / pitch_ratio))

    psola = channel.copy()
    valid = weights > 1e-4
    psola[valid] = output[valid] / weights[valid]
    return psola, weights


def shift_voice(audio, sample_rate, semitones, formant_scale=1.0, tilt_db_per_octave=0.0):
    if (
        math.isclose(semitones, 0.0, abs_tol=1e-6)
        and math.isclose(formant_scale, 1.0, abs_tol=1e-6)
        and math.isclose(tilt_db_per_octave, 0.0, abs_tol=1e-6)
    ):
        return audio.copy(), 0

    mono = audio.mean(axis=1)
    positions, frequencies, _ = estimate_pitch(mono, sample_rate)
    segments = voiced_segments(frequencies, positions)
    if not segments:
        raise ValueError("유성음 구간을 찾지 못했습니다. 목소리가 또렷한 PCM WAV를 사용하세요.")

    ratio = 2.0 ** (semitones / 12.0)
    voiced_mask_frames = (frequencies > 0).astype(np.float32)
    mask = np.interp(np.arange(len(mono)), positions, voiced_mask_frames)
    smooth_width = max(3, round(sample_rate * 0.025) | 1)
    smoother = np.hanning(smooth_width).astype(np.float32)
    smoother /= max(float(smoother.sum()), 1e-8)
    mask = np.convolve(mask, smoother, mode="same")
    mask = np.clip(mask * 1.5, 0.0, 1.0)

    channels_out = []
    for channel_index in range(audio.shape[1]):
        psola, weights = process_channel(
            audio[:, channel_index], positions, frequencies, segments, sample_rate, ratio
        )
        voiced_audio = (1.0 - mask) * audio[:, channel_index] + mask * psola
        # Keep silence and unvoiced consonants from the original signal.
        voiced_audio[weights <= 1e-4] = audio[weights <= 1e-4, channel_index]
        channels_out.append(voiced_audio)

    shifted_audio = np.stack(channels_out, axis=1)
    if not math.isclose(formant_scale, 1.0) or not math.isclose(tilt_db_per_octave, 0.0):
        shifted_audio = shift_spectral_envelope(
            shifted_audio, sample_rate, formant_scale, mask, tilt_db_per_octave
        )
    voiced_samples = mask > 0.6
    if np.any(voiced_samples):
        source_level = float(np.sqrt(np.mean(audio[voiced_samples] ** 2)))
        output_level = float(np.sqrt(np.mean(shifted_audio[voiced_samples] ** 2)))
        if source_level > 1e-6 and output_level > 1e-6:
            level_gain = float(np.clip(source_level / output_level, 0.7, 1.5))
            shifted_audio *= (1.0 + (level_gain - 1.0) * mask[:, None])
    return shifted_audio, len(segments)


def shift_spectral_envelope(audio, sample_rate, scale, voiced_mask, tilt_db_per_octave=0.0):
    """Shift the cepstral spectral envelope and source tilt on voiced speech only."""
    frame_size = max(512, round(sample_rate * 0.032))
    hop = frame_size // 4
    fft_size = 1 << (frame_size - 1).bit_length()
    window = np.hanning(frame_size).astype(np.float32)
    output = np.zeros_like(audio, dtype=np.float32)
    weights = np.zeros(len(audio), dtype=np.float32)
    half = frame_size // 2
    padded = np.pad(audio, ((half, half), (0, 0)))
    freq = np.arange(fft_size // 2 + 1, dtype=np.float32)
    source_freq = freq / scale
    quefrency_cutoff = min(fft_size // 2, max(8, round(sample_rate * 0.0015)))
    envelope_lifter = np.zeros(fft_size, dtype=np.float32)
    envelope_lifter[:quefrency_cutoff + 1] = 1.0
    envelope_lifter[-quefrency_cutoff + 1:] = 1.0
    tilt_curve = np.zeros_like(freq)
    above_reference = freq > 1000.0
    tilt_curve[above_reference] = np.log2(freq[above_reference] / 1000.0)

    for center in range(0, len(audio), hop):
        frame = padded[center:center + frame_size]
        if len(frame) < frame_size:
            frame = np.pad(frame, ((0, frame_size - len(frame)), (0, 0)))
        mono_spectrum = np.fft.rfft(frame.mean(axis=1) * window, n=fft_size)
        log_magnitude = np.log(np.maximum(np.abs(mono_spectrum), 1e-7))
        cepstrum = np.fft.irfft(log_magnitude, n=fft_size)
        smooth_cepstrum = cepstrum * envelope_lifter
        log_envelope = np.fft.rfft(smooth_cepstrum, n=fft_size).real
        shifted_log_envelope = np.interp(source_freq, freq, log_envelope)
        formant_gain_db = (shifted_log_envelope - log_envelope) * (20.0 / np.log(10.0))

        mask_start = max(0, center - half)
        mask_end = min(len(voiced_mask), center + frame_size - half)
        voiced_strength = float(np.mean(voiced_mask[mask_start:mask_end])) if mask_end > mask_start else 0.0
        gain_db = (formant_gain_db + tilt_db_per_octave * tilt_curve) * voiced_strength
        gain = np.power(10.0, np.clip(gain_db, -6.0, 6.0) / 20.0)

        for channel in range(audio.shape[1]):
            spectrum = np.fft.rfft(frame[:, channel] * window, n=fft_size)
            shaped = spectrum * gain
            reconstructed = np.fft.irfft(shaped, n=fft_size)[:frame_size] * window
            low = max(0, center - half)
            high = min(len(audio), center + frame_size - half)
            source_low = low - (center - half)
            source_high = source_low + high - low
            output[low:high, channel] += reconstructed[source_low:source_high]
        low = max(0, center - half)
        high = min(len(audio), center + frame_size - half)
        source_low = low - (center - half)
        source_high = source_low + high - low
        weights[low:high] += (window[source_low:source_high] ** 2)

    valid = weights > 1e-5
    output[valid] /= weights[valid, None]
    output[~valid] = audio[~valid]
    return output


def main():
    try:
        if len(sys.argv) not in (4, 5, 6):
            raise ValueError("사용법: voice_modulation.py 입력.wav 출력.wav 반음 [포먼트 배율] [기울기 dB/옥타브]")
        input_path, output_path = sys.argv[1], sys.argv[2]
        semitones = float(sys.argv[3])
        formant_scale = float(sys.argv[4]) if len(sys.argv) >= 5 else 1.0
        tilt_db_per_octave = float(sys.argv[5]) if len(sys.argv) == 6 else 0.0
        if not -8.0 <= semitones <= 8.0:
            raise ValueError("피치 조절은 -8~+8 반음 범위만 지원합니다.")

        started = time.perf_counter()
        audio, sample_rate = read_pcm16(input_path)
        if not 0.8 <= formant_scale <= 1.25:
            raise ValueError("포먼트 포락선 배율은 0.80~1.25 범위만 지원합니다.")
        if not -1.5 <= tilt_db_per_octave <= 1.5:
            raise ValueError("스펙트럼 기울기는 -1.5~+1.5 dB/옥타브 범위만 지원합니다.")
        shifted, segment_count = shift_voice(
            audio, sample_rate, semitones, formant_scale, tilt_db_per_octave
        )
        # Reduce the whole signal only when needed instead of hard-clipping peaks.
        peak = float(np.max(np.abs(shifted)))
        if peak > 0.98:
            shifted *= 0.98 / peak
        shifted = np.clip(shifted, -1.0, 0.999969).astype(np.float32)
        pcm = (shifted * 32768.0).astype("<i2")

        with wave.open(output_path, "wb") as target:
            target.setnchannels(pcm.shape[1])
            target.setsampwidth(2)
            target.setframerate(sample_rate)
            target.writeframes(pcm.tobytes())

        print(json.dumps({
            "ok": True,
            "output": output_path,
            "duration_seconds": len(audio) / sample_rate,
            "voiced_segments": segment_count,
            "processing_seconds": time.perf_counter() - started,
        }, ensure_ascii=True))
    except Exception as error:
        print(json.dumps({"ok": False, "error": str(error)}, ensure_ascii=True))
        return 1
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    raise SystemExit(main())
