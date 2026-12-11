import httpx

WAV = b"RIFF" + b"\x00" * 600


class FakeGeminiHttp:
    def __init__(self, payload: str, status: int = 200):
        self.payload, self.status, self.calls = payload, status, []

    def post(self, url, json=None, headers=None):
        self.calls.append({"url": url, "body": json, "headers": headers})
        if self.status != 200:
            return httpx.Response(self.status, json={"error": {"message": "quota"}})
        return httpx.Response(200, json={"candidates": [{"content": {"role": "model", "parts": [{"text": self.payload}]}}]})


def _engine(monkeypatch, payload, status=200):
    from app.ai import gemini, llm
    from app.config import get_settings

    monkeypatch.setattr(get_settings(), "llm_api_key", "AQ.FAKE")
    http = FakeGeminiHttp(payload, status)
    llm.set_speech_engine(gemini.GeminiEngine(http=http))
    return http


def _post(client, data=None, name="speech.wav", ctype="audio/wav", body=WAV):
    return client.post("/api/translate/audio", files={"audio": (name, body, ctype)},
                       data=data or {"target_lang": "ru", "source_lang": "ky"})


def test_audio_translate_with_gemini(client, monkeypatch):
    from app.ai import llm

    http = _engine(monkeypatch, '{"recognized_text": "Суу", "translated_text": "Вода", "detected_lang": "ky"}')
    try:
        r = _post(client)
        assert r.status_code == 200, r.text
        j = r.json()
        assert j["recognized_text"] == "Суу" and j["translated_text"] == "Вода" and j["detected_lang"] == "ky"
        assert j["engine"] == "gemini" and j["no_speech"] is False
        part = http.calls[0]["body"]["contents"][0]["parts"]
        assert part[0]["inlineData"]["mimeType"] == "audio/wav" and part[0]["inlineData"]["data"]
        assert "single word" in part[1]["text"] and "Russian" in part[1]["text"]
        assert http.calls[0]["headers"]["x-goog-api-key"] == "AQ.FAKE"
        # m4a by extension; an emergency phrase uses the verified phrasebook translation
        _engine(monkeypatch, '{"recognized_text": "Жардам бериңиз!", "translated_text": "помогите", "detected_lang": "ky"}')
        j = _post(client, name="x.m4a", ctype="application/octet-stream").json()
        assert j["important"] is True and j["emergency_number"] == "112" and j.get("matched_phrase_id")
        # silence
        _engine(monkeypatch, '{"recognized_text": "", "translated_text": "", "detected_lang": "unknown"}')
        assert _post(client).json()["no_speech"] is True
    finally:
        llm.set_speech_engine(None)


def test_audio_translate_errors(client, monkeypatch):
    from app.ai import llm

    llm.set_speech_engine(None)
    assert _post(client).status_code == 503  # no Gemini key in tests
    assert _post(client, name="a.txt", ctype="text/plain").status_code == 415
    assert _post(client, body=b"tiny").status_code == 422
    http = _engine(monkeypatch, "", status=429)
    try:
        r = _post(client)
        assert r.status_code == 503 and r.json()["detail"]["code"] == "speech_busy"
        # overloaded main model -> one retry on the lighter fallback model
        assert len(http.calls) == 2 and "flash-lite" in http.calls[1]["url"]
        _engine(monkeypatch, "", status=400)  # Gemini cannot decode the audio: "no speech", not an error
        j = _post(client).json()
        assert j["no_speech"] is True and j["reason"] == "unreadable"
    finally:
        llm.set_speech_engine(None)


def test_text_translate(client):
    r = client.post("/api/translate/text", json={"text": "Help!", "target_lang": "ky"})
    j = r.json()
    assert r.status_code == 200 and j["translated_text"] and j["recognized_text"] == "Help!"
    assert client.post("/api/translate/text", json={"text": "", "target_lang": "ky"}).status_code == 422


def _wav(seconds: float, amplitude: int, rate: int = 16000) -> bytes:
    import math
    import struct

    n = int(seconds * rate)
    pcm = b"".join(struct.pack("<h", int(amplitude * math.sin(i / 8))) for i in range(n))
    fmt = struct.pack("<HHIIHH", 1, 1, rate, rate * 2, 2, 16)
    body = b"WAVE" + b"fmt " + struct.pack("<I", 16) + fmt + b"data" + struct.pack("<I", len(pcm)) + pcm
    return b"RIFF" + struct.pack("<I", len(body)) + body


def test_short_or_silent_wav_is_no_speech_without_calling_gemini(client, monkeypatch):
    from app.ai import llm
    from app.api.translate import wav_stats

    loud = _wav(1.0, 8000)
    s = wav_stats(loud)
    assert abs(s["duration"] - 1.0) < 0.01 and s["peak"] > 7000
    http = _engine(monkeypatch, '{"recognized_text": "суу", "translated_text": "вода", "detected_lang": "ky"}')
    try:
        j = _post(client, body=_wav(0.2, 8000)).json()
        assert j["no_speech"] is True and j["reason"] == "too_short"
        j = _post(client, body=_wav(1.5, 60)).json()
        assert j["no_speech"] is True and j["reason"] == "silence"
        assert http.calls == []  # neither reached Gemini
        j = _post(client, body=loud).json()
        assert j["recognized_text"] == "суу" and j["duration_s"] == 1.0
        body = http.calls[0]["body"]
        assert body["contents"][0]["parts"][0]["inlineData"]["mimeType"] == "audio/wav"
        assert "enum" not in str(body["generationConfig"]["responseSchema"])
        # fenced / wrapped JSON and an empty answer are handled
        _engine(monkeypatch, '```json\n{"recognized_text": "help", "translated_text": "жардам", "detected_lang": "EN"}\n```')
        j = _post(client, body=loud).json()
        assert j["recognized_text"] == "help" and j["detected_lang"] == "en"
        _engine(monkeypatch, "")
        j = _post(client, body=loud).json()
        assert j["no_speech"] is True and j["reason"] == "unclear"
    finally:
        llm.set_speech_engine(None)
