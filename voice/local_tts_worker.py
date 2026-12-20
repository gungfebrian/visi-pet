#!/usr/bin/env python3
"""Persistent on-demand local TTS worker for VisiPet.

Engines from user's TA voice-lab:
  - piper     : Ultra-fast offline Indonesian neural voice (id_ID-news_tts-medium.onnx)
  - omnivoice : Expressive Apple Silicon MLX OmniVoice-bfloat16 with emotion instruct + zero-shot ref_audio voice cloning
"""
import json
import os
from pathlib import Path
import re
import sys
import time
import wave

# Isolate JSON protocol stream on original stdout; send any ML library logs to stderr.
_proto_out = os.fdopen(os.dup(1), "w", buffering=1)
os.dup2(2, 1)
sys.stdout = sys.stderr

VOICE_LAB_DIR = Path(
    os.environ.get(
        "VISIPET_VOICE_LAB",
        str(Path.home() / "Documents/CodingProject/TugasAkhirKIOSK/voice-lab"),
    )
)
VOICE_LAB_ASSETS = VOICE_LAB_DIR / ".assets"
PIPER_MODEL = VOICE_LAB_ASSETS / "id_ID-news_tts-medium.onnx"
OMNIVOICE_DIR = VOICE_LAB_ASSETS / "omnivoice"

_piper_voice = None
_omni_model = None

_ID_HINTS = {
    "aku", "kamu", "yang", "tidak", "bisa", "sudah", "belum", "dengan", "untuk",
    "hari", "ini", "selesai", "istirahat", "belajar", "fokus", "buka", "cek",
    "sekarang", "bagus", "tidur", "jam", "menit", "ya", "halo", "siap", "lagi",
}


def emit(obj: dict) -> None:
    _proto_out.write(json.dumps(obj, ensure_ascii=False) + "\n")
    _proto_out.flush()


def clean_text(text: str) -> str:
    text = re.sub(r"[*_`#~]", "", text or "")
    return " ".join(text.split()).strip()[:500]


def detect_speech_lang(text: str, preferred: str) -> str:
    words = re.findall(r"[a-zA-Z]+", text.lower())
    if not words:
        return "id" if preferred.lower().startswith("id") else "en"
    id_hits = sum(1 for w in words if w in _ID_HINTS)
    # Prevent mismatched Indonesian phonemizer on English lines (which introduces breathy hiss!)
    if id_hits == 0 and len(words) >= 3:
        return "en"
    if id_hits >= 2:
        return "id"
    return "id" if preferred.lower().startswith("id") else "en"


def denoise_and_normalize(audio, sr: int):
    import numpy as np
    x = np.asarray(audio, dtype=np.float32).reshape(-1)
    if x.size == 0:
        return x

    # 1. Remove DC offset
    x = x - float(np.mean(x))

    # 2. Gentle high-pass (~75 Hz) to clear sub-bass rumble
    hp = np.empty_like(x)
    alpha_hp = 0.98
    prev_x = 0.0
    prev_y = 0.0
    for i in range(x.size):
        xi = float(x[i])
        yi = alpha_hp * (prev_y + xi - prev_x)
        hp[i] = yi
        prev_x = xi
        prev_y = yi
    x = hp

    # 3. Smooth RMS noise gate to eliminate inter-word diffusion hiss (desis) cleanly
    win = max(64, int(sr * 0.02))
    sq = x * x
    kernel = np.ones(win, dtype=np.float32) / float(win)
    env = np.sqrt(np.convolve(sq, kernel, mode="same") + 1e-12)
    # Soft knee gate: silence floor below 0.008, full open above 0.024
    gate = np.clip((env - 0.007) / 0.017, 0.0, 1.0)
    gate = gate * gate * (3.0 - 2.0 * gate)  # smoothstep
    # Smooth gate release so word tails never clip abruptly
    smooth_win = max(64, int(sr * 0.035))
    gate = np.convolve(gate, np.ones(smooth_win, dtype=np.float32) / float(smooth_win), mode="same")
    x = x * np.clip(gate * 1.15, 0.0, 1.0)

    # 4. Gentle loudness normalization (target active RMS ~0.18, soft-clipped cleanly)
    active = x[np.abs(x) > 0.02]
    if active.size > 200:
        rms = float(np.sqrt(np.mean(active * active)))
        if rms > 1e-4:
            gain = min(3.2, 0.19 / rms)
            x = np.tanh(x * gain * 1.05) / 1.05

    return np.clip(x, -0.98, 0.98)


def synthesize_piper(text: str, out_path: str) -> None:
    global _piper_voice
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


ROCKY_BUILTIN_REF_TEXT = (
    "Amaze, amaze, amaze! Good, proud. I am scary space monster. "
    "You are leaky space blob. Fist my bump."
)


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
    if _omni_model is None:
        from mlx_audio.tts.utils import load_model
        _omni_model = load_model(OMNIVOICE_DIR)

    lang = detect_speech_lang(text, language)
    style = instruct.strip() if instruct and instruct.strip() else "female, young adult, moderate pitch"
    audio_parts = []
    sr = getattr(_omni_model, "sample_rate", 24000)

    # Full 32 diffusion steps with official guidance_scale=2.0 eliminates hiss & artifacts cleanly
    gen_kwargs = {
        "text": text,
        "language": lang,
        "num_steps": 32,
        "guidance_scale": 2.0,
    }
    resolved_ref = ref_audio
    resolved_ref_text = (ref_text or "").strip()
    resolved_ref_lang = (ref_lang or "").strip().lower()
    if resolved_ref == "builtin:rocky-james":
        resolved_ref = str(Path.home() / "Library/Application Support/VisiPet/voices/rocky-james.wav")
        if not resolved_ref_text:
            resolved_ref_text = ROCKY_BUILTIN_REF_TEXT
        resolved_ref_lang = "en"

    # STRICT CAPABILITY & ALIGNMENT GUARD:
    # 1) Never feed Indonesian text to an English voice clone (causes garble/overlap!).
    # 2) MLX OmniVoice requires matching ref_text with ref_audio; without ref_text, use clean Voice Design instruct!
    lang_matches_ref = (not resolved_ref_lang) or (resolved_ref_lang == lang)
    if resolved_ref and Path(resolved_ref).is_file() and resolved_ref_text and lang_matches_ref:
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
            if engine == "omnivoice":
                synthesize_omnivoice(
                    text,
                    out_path,
                    language=language,
                    instruct=instruct,
                    ref_audio=ref_audio,
                    ref_text=ref_text,
                    ref_lang=ref_lang,
                )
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
