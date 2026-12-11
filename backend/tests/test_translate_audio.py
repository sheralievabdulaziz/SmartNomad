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
    _engine(monkeypatch, "", status=429)
    try:
        assert _post(client).status_code == 502
    finally:
        llm.set_speech_engine(None)


def test_text_translate(client):
    r = client.post("/api/translate/text", json={"text": "Help!", "target_lang": "ky"})
    j = r.json()
    assert r.status_code == 200 and j["translated_text"] and j["recognized_text"] == "Help!"
    assert client.post("/api/translate/text", json={"text": "", "target_lang": "ky"}).status_code == 422
