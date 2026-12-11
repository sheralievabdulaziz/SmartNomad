import httpx


class FakeGemini:
    def __init__(self, text="1. Нажмите SOS и позвоните 112.", status=200):
        self.text, self.status, self.calls = text, status, []

    def post(self, url, json=None, headers=None):
        self.calls.append({"url": url, "body": json})
        if self.status != 200:
            return httpx.Response(self.status, json={"error": {"message": "overloaded"}})
        return httpx.Response(200, json={"modelVersion": "gemini-2.5-flash",
                                         "candidates": [{"content": {"parts": [{"text": self.text}]}}]})


def _gemini(monkeypatch, **kw):
    from app.ai import gemini, llm
    from app.config import get_settings

    monkeypatch.setattr(get_settings(), "llm_api_key", "AQ.FAKE")
    http = FakeGemini(**kw)
    llm.set_speech_engine(gemini.GeminiEngine(http=http))
    return http


def test_assistant_chat_uses_gemini_with_guide_prompt_and_route(client, monkeypatch):
    from app.ai import llm

    http = _gemini(monkeypatch)
    try:
        r = client.post("/api/assistant/chat", json={
            "message": "Что делать при горной болезни?", "lang": "ru", "route_id": 1,
            "route_context": "Ала-Арча", "history": [{"role": "user", "content": "Привет"}]})
        assert r.status_code == 200, r.text
        j = r.json()
        assert j["engine"] == "gemini" and j["source"] == "Gemini AI" and j["reply"].startswith("1. Нажмите SOS")
        body = http.calls[0]["body"]
        system = body["systemInstruction"]["parts"][0]["text"]
        assert "MChS" in system and "Answer ONLY in Russian" in system and "112" in system
        last = body["contents"][-1]["parts"][0]["text"]
        assert "<route>" in last and "max altitude" in last and "<app_data>" in last
        assert body["contents"][0]["parts"][0]["text"] == "Привет"
        # Kyrgyz request -> Kyrgyz instruction
        client.post("/api/assistant/chat", json={"message": "Суу кайда?", "lang": "ky"})
        assert "Answer ONLY in Kyrgyz" in http.calls[-1]["body"]["systemInstruction"]["parts"][0]["text"]
    finally:
        llm.set_speech_engine(None)


def test_assistant_chat_falls_back_to_offline_knowledge(client, monkeypatch):
    from app.ai import llm

    llm.set_speech_engine(None)
    j = client.post("/api/assistant/chat", json={"message": "Recommend a route", "lang": "en"}).json()
    assert j["engine"] == "rule_based" and j["source"] == "offline_kb" and j["reply"]
    assert j["recommendations"]  # the route card still works
    http = _gemini(monkeypatch, status=503)
    try:
        j = client.post("/api/assistant/chat", json={"message": "help, I am lost", "lang": "en"}).json()
        assert j["engine"] == "rule_based" and "llm_error" in j["fallback_reason"] and j["reply"]
        assert len(http.calls) == 2  # main model, then the fallback model
    finally:
        llm.set_speech_engine(None)
    assert client.post("/api/assistant/chat", json={"message": ""}).status_code == 422
