#!/usr/bin/env python3
"""Persistent on-demand local TTS worker for VisiPet (Apple Silicon M5 optimized).

Engines (strict single-model RAM policy — switching engines unloads the previous model immediately!):
  - piper     : Ultra-fast offline Indonesian neural voice (<70ms, ~100MB RAM, id_ID-news_tts-medium.onnx)
  - pocket    : Kyutai Pocket-TTS 100M MLX (~240MB disk, ~559MB RAM, ~395ms warm, 15ms voice-clone prompt!)
  - turbo     : Chatterbox-Turbo 8-bit 350M MLX (~708MB disk, 1-step MeanFlow, rich gravelly Rocky cloning!)
  - omnivoice : Apple Silicon MLX OmniVoice (600+ langs incl. ID/EN + emotion instruct, cached ref_tokens)
"""
import gc
import json
import os
from pathlib import Path
import re
import sys
import threading
import time
import wave

# Isolate JSON protocol stream on original stdout; send any ML library logs to stderr.
_proto_out = os.fdopen(os.dup(1), "w", buffering=1)
os.dup2(2, 1)
sys.stdout = sys.stderr

# Zero-Orphan Watchdog: if VisiPet parent process ever exits unexpectedly, self-terminate immediately (0% zombie RAM!)
_parent_pid = os.getppid()


def _parent_watchdog() -> None:
    while True:
        time.sleep(10.0)
        if os.getppid() != _parent_pid or os.getppid() == 1:
            os._exit(0)


threading.Thread(target=_parent_watchdog, daemon=True).start()

_mlx_cache_capped = False


def _enforce_mlx_cache_cap() -> None:
    """Strictly caps Apple Silicon MLX Metal cache at 64 MB and clears dead buffers after every turn."""
    global _mlx_cache_capped
    try:
        import mlx.core as mx
        if not _mlx_cache_capped:
            if hasattr(mx, "set_cache_limit"):
                mx.set_cache_limit(64 * 1024 * 1024)
            _mlx_cache_capped = True
        if hasattr(mx, "clear_cache"):
            mx.clear_cache()
    except Exception:
        pass

VOICE_LAB_DIR = Path(
    os.environ.get(
        "VISIPET_VOICE_LAB",
        str(Path.home() / "Documents/CodingProject/TugasAkhirKIOSK/voice-lab"),
    )
)
VOICE_LAB_ASSETS = VOICE_LAB_DIR / ".assets"
PIPER_MODEL = VOICE_LAB_ASSETS / "id_ID-news_tts-medium.onnx"
OMNIVOICE_DIR = VOICE_LAB_ASSETS / "omnivoice"
VOICES_STORE = Path.home() / "Library/Application Support/VisiPet/voices"

_piper_voice = None
_omni_model = None
_omni_ref_cache = {}  # (path, mtime) -> mx.array ref_tokens
_pocket_model = None
_pocket_state_cache = {}  # (path, mtime) -> cached pocket-tts speaker model_state
_turbo_model = None
_turbo_conds_cache = {}  # (path, mtime) -> cached chatterbox-turbo conditionals
_qwen3_asr_model = None
_whisper_stt_model = None

POCKET_REPO = "mlx-community/pocket-tts"
TURBO_REPO = "mlx-community/chatterbox-turbo-8bit"
QWEN3_ASR_REPO = "mlx-community/Qwen3-ASR-0.6B-4bit"
WHISPER_TURBO_REPO = "mlx-community/whisper-large-v3-turbo-q4"
WHISPER_PROC_REPO = "openai/whisper-large-v3-turbo"


def _unload_other_stt_models(keep: str) -> None:
    """Zero-Waste RAM Guard: never keep two local STT models loaded simultaneously!"""
    global _qwen3_asr_model, _whisper_stt_model
    dropped = False
    if keep != "qwen3-asr" and _qwen3_asr_model is not None:
        _qwen3_asr_model = None
        dropped = True
    if keep != "whisper-turbo" and _whisper_stt_model is not None:
        _whisper_stt_model = None
        dropped = True
    if dropped:
        gc.collect()
        _enforce_mlx_cache_cap()


def _unload_other_mlx_models(keep: str) -> None:
    """Zero-Waste RAM Guard: never keep two MLX neural voice models loaded at the same time!"""
    global _piper_voice, _omni_model, _pocket_model, _turbo_model
    dropped = False
    if keep != "piper" and _piper_voice is not None:
        _piper_voice = None
        dropped = True
    if keep != "omnivoice" and _omni_model is not None:
        _omni_model = None
        _omni_ref_cache.clear()
        dropped = True
    if keep != "pocket" and _pocket_model is not None:
        _pocket_model = None
        _pocket_state_cache.clear()
        dropped = True
    if keep != "turbo" and _turbo_model is not None:
        _turbo_model = None
        _turbo_conds_cache.clear()
        dropped = True
    if dropped:
        gc.collect()
        _enforce_mlx_cache_cap()

BUILTIN_REFS = {
    "builtin:rocky-james": (
        VOICES_STORE / "rocky-james.wav",
        "Amaze, amaze, amaze! Good, proud. I am scary space monster. You are leaky space blob. Fist my bump.",
        "en",
    ),
    "builtin:jarvis-en": (
        VOICES_STORE / "jarvis-en.wav",
        "Good morning. All systems are online and calibrated. Ready whenever you would like to begin.",
        "en",
    ),
    "builtin:coach-en": (
        VOICES_STORE / "coach-en.wav",
        "Take a breath and slow the room down. Let us focus on the single highest leverage move right now.",
        "en",
    ),
    "builtin:warren-en": (
        VOICES_STORE / "warren-en.wav",
        "Good habits compound quietly every single day. Stay patient, keep things simple, and focus on what matters.",
        "en",
    ),
}

_ID_HINTS = {
    "aku", "kamu", "yang", "tidak", "bisa", "sudah", "belum", "dengan", "untuk",
    "hari", "ini", "selesai", "istirahat", "belajar", "fokus", "buka", "cek",
    "sekarang", "bagus", "tidur", "jam", "menit", "ya", "halo", "siap", "lagi",
}


def emit(obj: dict) -> None:
    _proto_out.write(json.dumps(obj, ensure_ascii=False) + "\n")
    _proto_out.flush()


def clean_text(text: str) -> str:
    text = re.sub(r"\[\[map:[^\]]+\]\]", "", text or "", flags=re.IGNORECASE)
    text = re.sub(r"!\[[^\]]*\]\([^)]+\)", "", text)
    text = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", text)
    text = re.sub(r"https?://\S+", "", text)
    text = re.sub(r"[*_`#~]", "", text)
    return " ".join(text.split()).strip()[:500]


def detect_speech_lang(text: str, preferred: str) -> str:
    words = re.findall(r"[a-zA-Z]+", text.lower())
    if not words:
        return "id" if preferred.lower().startswith("id") else "en"
    id_hits = sum(1 for w in words if w in _ID_HINTS)
    if id_hits == 0 and len(words) >= 3:
        return "en"
    if id_hits >= 2:
        return "id"
    return "id" if preferred.lower().startswith("id") else "en"


def denoise_and_normalize(audio, sr: int):
    """Vectorized (<1ms) DC removal, 75Hz HPF, soft-knee noise gate, and loudness leveling."""
    import numpy as np
    x = np.asarray(audio, dtype=np.float32).reshape(-1)
    if x.size == 0:
        return x

    # 1. Remove DC offset
    x = x - float(np.mean(x))

    # 2. Vectorized 75Hz high-pass filter (<0.7ms via scipy.signal.lfilter!)
    try:
        from scipy.signal import lfilter
        x = lfilter([0.98, -0.98], [1.0, -0.98], x).astype(np.float32)
    except Exception:
        pass

    # 3. Vectorized smooth RMS noise gate eliminating inter-word diffusion hiss
    win = max(64, int(sr * 0.02))
    sq = x * x
    kernel = np.ones(win, dtype=np.float32) / float(win)
    env = np.sqrt(np.convolve(sq, kernel, mode="same") + 1e-12)
    gate = np.clip((env - 0.007) / 0.017, 0.0, 1.0)
    gate = gate * gate * (3.0 - 2.0 * gate)
    smooth_win = max(64, int(sr * 0.035))
    gate = np.convolve(gate, np.ones(smooth_win, dtype=np.float32) / float(smooth_win), mode="same")
    x = x * np.clip(gate * 1.15, 0.0, 1.0)

    # 4. Gentle loudness normalization (target active RMS ~0.19, clean soft-clip)
    active = x[np.abs(x) > 0.02]
    if active.size > 200:
        rms = float(np.sqrt(np.mean(active * active)))
        if rms > 1e-4:
            gain = min(3.2, 0.19 / rms)
            x = np.tanh(x * gain * 1.05) / 1.05

    return np.clip(x, -0.98, 0.98)


def resolve_ref(ref_audio: str, ref_text: str, ref_lang: str):
    r_path = (ref_audio or "").strip()
    r_text = (ref_text or "").strip()
    r_lang = (ref_lang or "").strip().lower()
    if r_path in BUILTIN_REFS:
        p, default_text, default_lang = BUILTIN_REFS[r_path]
        r_path = str(p)
        if not r_text:
            r_text = default_text
        if not r_lang:
            r_lang = default_lang
    return r_path, r_text, r_lang


def synthesize_piper(text: str, out_path: str) -> None:
    global _piper_voice
    _unload_other_mlx_models("piper")
    if _piper_voice is None:
        from piper import PiperVoice
        _piper_voice = PiperVoice.load(str(PIPER_MODEL))
    chunks = list(_piper_voice.synthesize(text))
    if not chunks:
        raise RuntimeError("Piper returned empty audio")
    sample_rate = chunks[0].sample_rate
    pcm = b"".join(c.audio_int16_bytes for c in chunks)
    with wave.open(out_path, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sample_rate)
        wf.writeframes(pcm)


def _get_cached_ref_tokens(model, ref_path: str):
    p = Path(ref_path)
    if not p.is_file():
        return None
    key = (str(p), p.stat().st_mtime)
    if key in _omni_ref_cache:
        return _omni_ref_cache[key]
    from mlx_audio.tts.models.omnivoice.utils import create_voice_clone_prompt
    toks = create_voice_clone_prompt(str(p), model.audio_tokenizer, max_duration_s=10.0)
    # Keep cache bounded to 16 voices so RAM never grows unbounded
    if len(_omni_ref_cache) >= 16:
        _omni_ref_cache.pop(next(iter(_omni_ref_cache)))
    _omni_ref_cache[key] = toks
    return toks


def synthesize_omnivoice(
    text: str,
    out_path: str,
    language: str = "id",
    instruct: str = "",
    ref_audio: str = "",
    ref_text: str = "",
    ref_lang: str = "",
) -> None:
    global _omni_model
    import numpy as np
    _unload_other_mlx_models("omnivoice")
    if _omni_model is None:
        from mlx_audio.tts.utils import load_model
        _omni_model = load_model(OMNIVOICE_DIR)

    lang = detect_speech_lang(text, language)
    style = instruct.strip() if instruct and instruct.strip() else "female, young adult, moderate pitch"
    audio_parts = []
    sr = getattr(_omni_model, "sample_rate", 24000)

    # Adaptive fast diffusion on M5: 14 steps for short lines (~520ms), 16 steps for longer lines (~800ms)
    # Cuts latency >2.3x vs 32 steps while keeping clean crisp articulation!
    steps = 14 if len(text) <= 85 else 16
    gen_kwargs = {
        "text": text,
        "language": lang,
        "num_steps": steps,
        "guidance_scale": 2.0,
    }
    resolved_ref, resolved_ref_text, resolved_ref_lang = resolve_ref(ref_audio, ref_text, ref_lang)

    # STRICT CAPABILITY & ALIGNMENT GUARD:
    # 1) Never feed Indonesian text to an English voice clone (prevents garble/overlap!)
    # 2) Pre-cache ref_tokens in RAM for 0ms speaker re-encoding on every turn!
    lang_matches_ref = (not resolved_ref_lang) or (resolved_ref_lang == lang)
    if resolved_ref and Path(resolved_ref).is_file() and resolved_ref_text and lang_matches_ref:
        cached_toks = _get_cached_ref_tokens(_omni_model, resolved_ref)
        if cached_toks is not None:
            gen_kwargs["ref_tokens"] = cached_toks
            gen_kwargs["ref_text"] = resolved_ref_text
        else:
            gen_kwargs["ref_audio"] = resolved_ref
            gen_kwargs["ref_text"] = resolved_ref_text
    else:
        gen_kwargs["instruct"] = style

    for result in _omni_model.generate(**gen_kwargs):
        arr = np.asarray(result.audio, dtype=np.float32).reshape(-1)
        if arr.size > 0:
            audio_parts.append(arr)
        if getattr(result, "sample_rate", None):
            sr = int(result.sample_rate)

    if not audio_parts:
        raise RuntimeError("OmniVoice returned empty audio")

    full = denoise_and_normalize(np.concatenate(audio_parts), sr)
    int16 = (full * 32767.0).astype(np.int16)
    with wave.open(out_path, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        wf.writeframes(int16.tobytes())


def _resolve_best_ref_for_clone(ref_audio: str, prefer_full_rocky: bool = False) -> str:
    resolved_ref, _, _ = resolve_ref(ref_audio, "", "")
    if prefer_full_rocky and resolved_ref.endswith("rocky-james.wav"):
        full_wav = VOICES_STORE / "rocky-james.full.wav"
        if full_wav.is_file():
            return str(full_wav)
    if resolved_ref and Path(resolved_ref).is_file():
        return resolved_ref
    # Default clean studio voice reference when cloning engine is used without explicit custom WAV
    fallback = VOICES_STORE / ("rocky-james.full.wav" if prefer_full_rocky else "jarvis-en.wav")
    if fallback.is_file():
        return str(fallback)
    return ""


def synthesize_pocket(text: str, out_path: str, ref_audio: str = "") -> None:
    """Kyutai Pocket-TTS 100M MLX: ultra-light (~559 MB RAM, 240 MB disk, ~395ms warm, 15ms voice clone!)."""
    global _pocket_model
    import copy
    import mlx.core as mx
    import numpy as np

    _unload_other_mlx_models("pocket")
    if _pocket_model is None:
        from mlx_audio.tts.utils import load_model
        _pocket_model = load_model(POCKET_REPO)

    ref_path = _resolve_best_ref_for_clone(ref_audio, prefer_full_rocky=False)
    sr = int(getattr(_pocket_model, "sample_rate", 24000))

    if ref_path and Path(ref_path).is_file():
        p = Path(ref_path)
        key = (str(p), p.stat().st_mtime)
        if key not in _pocket_state_cache:
            if len(_pocket_state_cache) >= 12:
                _pocket_state_cache.pop(next(iter(_pocket_state_cache)))
            _pocket_state_cache[key] = _pocket_model.get_state_for_audio_prompt(str(p))
        base_state = _pocket_state_cache[key]
        # Deep-copy only lightweight KV state dict so cached prompt state stays pristine across turns!
        state = copy.deepcopy(base_state)
        audio = _pocket_model.generate_audio(model_state=state, text_to_generate=text)
        mx.eval(audio)
        arr = np.asarray(audio, dtype=np.float32).reshape(-1)
    else:
        parts = []
        for res in _pocket_model.generate(text=text):
            a = np.asarray(res.audio, dtype=np.float32).reshape(-1)
            if a.size > 0:
                parts.append(a)
            if getattr(res, "sample_rate", None):
                sr = int(res.sample_rate)
        arr = np.concatenate(parts) if parts else np.zeros(0, dtype=np.float32)

    if arr.size == 0:
        raise RuntimeError("Pocket-TTS returned empty audio")

    full = denoise_and_normalize(arr, sr)
    int16 = (full * 32767.0).astype(np.int16)
    with wave.open(out_path, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        wf.writeframes(int16.tobytes())


def synthesize_turbo(text: str, out_path: str, ref_audio: str = "") -> None:
    """Chatterbox-Turbo 8-bit 350M MLX: 1-step distilled MeanFlow decoder with rich gravelly Rocky fidelity!"""
    global _turbo_model
    import mlx.core as mx
    import numpy as np

    _unload_other_mlx_models("turbo")
    if _turbo_model is None:
        from mlx_audio.tts.utils import load_model
        _turbo_model = load_model(TURBO_REPO)

    ref_path = _resolve_best_ref_for_clone(ref_audio, prefer_full_rocky=True)
    sr = int(getattr(_turbo_model, "sample_rate", 24000))

    if ref_path and Path(ref_path).is_file():
        p = Path(ref_path)
        key = (str(p), p.stat().st_mtime)
        if key in _turbo_conds_cache:
            _turbo_model._conds = _turbo_conds_cache[key]
        else:
            _turbo_model.prepare_conditionals(str(p))
            if len(_turbo_conds_cache) >= 12:
                _turbo_conds_cache.pop(next(iter(_turbo_conds_cache)))
            _turbo_conds_cache[key] = _turbo_model._conds

    parts = []
    for res in _turbo_model.generate(text):
        mx.eval(res.audio)
        a = np.asarray(res.audio, dtype=np.float32).reshape(-1)
        if a.size > 0:
            parts.append(a)
        if getattr(res, "sample_rate", None):
            sr = int(res.sample_rate)

    if not parts:
        raise RuntimeError("Chatterbox-Turbo returned empty audio")

    full = denoise_and_normalize(np.concatenate(parts), sr)
    int16 = (full * 32767.0).astype(np.int16)
    with wave.open(out_path, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        wf.writeframes(int16.tobytes())


def transcribe_qwen3_asr(audio_path: str) -> str:
    """100% offline Apple Silicon M5 multilingual STT (Auto-detects Indonesian + English code-switching!)."""
    global _qwen3_asr_model
    if not audio_path or not Path(audio_path).is_file():
        raise ValueError("Missing audio file for transcription")
    _unload_other_stt_models("qwen3-asr")
    _enforce_mlx_cache_cap()
    if _qwen3_asr_model is None:
        from mlx_audio.stt.utils import load_model
        _qwen3_asr_model = load_model(QWEN3_ASR_REPO)
    try:
        res = _qwen3_asr_model.generate(audio_path)
        raw = str(getattr(res, "text", res) or "").strip()
        clean = re.sub(r"<\|[^|>]+\|>", "", raw).strip()
        clean = re.sub(r"^language\s+[A-Za-z]+\s*", "", clean, flags=re.IGNORECASE).strip()
        return clean
    finally:
        _enforce_mlx_cache_cap()


def transcribe_whisper_turbo(audio_path: str) -> str:
    """100% offline OpenAI Whisper Large-v3-Turbo Q4 via MLX (auto-detect language, strong on long/noisy audio)."""
    global _whisper_stt_model
    if not audio_path or not Path(audio_path).is_file():
        raise ValueError("Missing audio file for transcription")
    _unload_other_stt_models("whisper-turbo")
    _enforce_mlx_cache_cap()
    if _whisper_stt_model is None:
        from mlx_audio.stt.utils import load_model
        from transformers import WhisperProcessor
        _whisper_stt_model = load_model(WHISPER_TURBO_REPO)
        if getattr(_whisper_stt_model, "_processor", None) is None:
            _whisper_stt_model._processor = WhisperProcessor.from_pretrained(WHISPER_PROC_REPO)
    try:
        res = _whisper_stt_model.generate(audio_path)
        raw = str(getattr(res, "text", res) or "").strip()
        return re.sub(r"<\|[^|>]+\|>", "", raw).strip()
    finally:
        _enforce_mlx_cache_cap()


def main() -> None:
    emit({"ready": True})
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        req_id = ""
        try:
            req = json.loads(line)
            req_id = str(req.get("id", ""))
            op = req.get("op", "tts")
            if op == "unload_stt":
                _unload_other_stt_models("")
                emit({"id": req_id, "ok": True})
                continue
            if op == "unload_tts":
                _unload_other_mlx_models("")
                emit({"id": req_id, "ok": True})
                continue
            if op == "transcribe":
                t0 = time.perf_counter()
                audio_path = str(req.get("audio", "") or "")
                stt_model = str(req.get("sttModel", "qwen3-asr") or "qwen3-asr")
                if stt_model == "whisper-turbo":
                    transcript = transcribe_whisper_turbo(audio_path)
                else:
                    transcript = transcribe_qwen3_asr(audio_path)
                ms = round((time.perf_counter() - t0) * 1000)
                emit({"id": req_id, "ok": True, "text": transcript, "ms": ms})
                continue
            engine = req.get("engine", "piper")
            text = clean_text(req.get("text", ""))
            out_path = req.get("out", "")
            language = req.get("language", "id")
            instruct = req.get("instruct", "")
            ref_audio = req.get("refAudio", "") or ""
            ref_text = req.get("refText", "") or ""
            ref_lang = req.get("refLang", "") or ""
            if not text or not out_path:
                raise ValueError("Missing text or out path")

            t0 = time.perf_counter()
            if engine == "pocket":
                if detect_speech_lang(text, language) == "id" and str(language).lower().startswith("id"):
                    raise RuntimeError("pocket_en_only")
                synthesize_pocket(text, out_path, ref_audio=ref_audio)
                _enforce_mlx_cache_cap()
            elif engine == "turbo":
                if detect_speech_lang(text, language) == "id" and str(language).lower().startswith("id"):
                    raise RuntimeError("turbo_en_only")
                synthesize_turbo(text, out_path, ref_audio=ref_audio)
                _enforce_mlx_cache_cap()
            elif engine == "omnivoice":
                synthesize_omnivoice(
                    text,
                    out_path,
                    language=language,
                    instruct=instruct,
                    ref_audio=ref_audio,
                    ref_text=ref_text,
                    ref_lang=ref_lang,
                )
                _enforce_mlx_cache_cap()
            else:
                # Piper id_ID-news_tts-medium is strictly Indonesian-only!
                if detect_speech_lang(text, language) == "en" and str(language).lower().startswith("en"):
                    raise RuntimeError("piper_id_only")
                synthesize_piper(text, out_path)
            ms = round((time.perf_counter() - t0) * 1000)
            emit({"id": req_id, "ok": True, "path": out_path, "ms": ms})
        except Exception as exc:
            emit({"id": req_id, "ok": False, "error": str(exc)})


if __name__ == "__main__":
    main()
