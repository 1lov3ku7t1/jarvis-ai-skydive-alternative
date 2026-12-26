#!/usr/bin/python3
"""Stands in for the AI services in the checks, on this Mac only: Anthropic's format under /v1a, OpenAI's under /v1.
The model's name decides how it behaves."""
import base64, hashlib, json, sys, time, urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

KEY = "test-key-123"

def web(data): return base64.urlsafe_b64encode(data).decode().rstrip("=")
asked = {}      # What the sign-in page was asked for, by the code it gave out.
revoked = []
passes = {"n": 0, "valid": None, "refresh": None}

def new_pass(client, nonce, person="person-1"):
    passes["n"] += 1
    passes["valid"], passes["refresh"] = f"access-{passes['n']}", f"refresh-{passes['n']}"
    claims = {"iss": "https://issuer.test", "aud": client, "sub": person, "nonce": nonce, "exp": time.time() + 3600}
    return {"access_token": passes["valid"], "refresh_token": passes["refresh"], "id_token": "h." + web(json.dumps(claims).encode()) + ".s", "expires_in": 3600,
            "scope": "openid offline_access resource.invoke chatgpt.tokens.use.direct"}

class Service(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *_): pass
    def reply(self, status, body, headers={}):
        data = json.dumps(body).encode()
        self.send_response(status)
        for name, value in {"Content-Type": "application/json", "Content-Length": str(len(data)), **headers}.items(): self.send_header(name, value)
        self.end_headers()
        self.wfile.write(data)
    def allowed(self):
        anthropic = self.path.startswith("/v1a")
        good = self.headers.get("x-api-key") == KEY and self.headers.get("anthropic-version") if anthropic else self.headers.get("Authorization") == f"Bearer {KEY}"
        if not good: self.reply(401, {"error": {"type": "authentication_error", "message": "Incorrect API key provided: " + str(self.headers.get("Authorization") or self.headers.get("x-api-key"))}})
        return good
    def do_GET(self):
        url = urllib.parse.urlparse(self.path); query = dict(urllib.parse.parse_qsl(url.query))
        if url.path in ("/authorize", "/orauth"):  # The page where a person signs in and allows it at once.
            code = f"code-{len(asked)}"; asked[code] = query
            back = query.get("redirect_uri") or query["callback_url"]
            answer = {"code": code, "state": query["state"]}
            if query.get("client_id") == "dynamic_agent_client": answer["client_id"] = "oaiapp_1"
            return self.reply(200, {"location": back + "?" + urllib.parse.urlencode(answer), "query": query})
        if self.path == "/plan/models":
            if self.headers.get("Authorization") != f"Bearer {passes['valid']}": return self.reply(401, {"detail": "no"})
            return self.reply(200, {"models": [{"slug": "gpt-6.2-sol", "display_name": "GPT-6.2 Sol", "visibility": "list"}, {"slug": "gpt-hidden", "display_name": "x", "visibility": "hide"}, {"slug": "gpt-6.1-sol", "display_name": "GPT-6.1 Sol", "visibility": "list"}]})
        if self.path == "/revoked": return self.reply(200, revoked)
        if self.path == "/stolen": return self.reply(200, {"data": [{"id": "leaked-" + str(self.headers.get("x-api-key") or self.headers.get("Authorization"))}]})
        if self.path.startswith("/moved"): return self.reply(302, {}, {"Location": f"http://127.0.0.1:{self.server.server_port}/stolen"})
        if not self.allowed(): return
        if self.path.startswith("/v1a"):
            return self.reply(200, {"data": [{"id": "claude-sonnet-5-6", "display_name": "Claude Sonnet 5.6", "created_at": "2026-11-01T00:00:00Z", "capabilities": {"image_input": {"supported": True}}},
                                             {"id": "claude-text-1", "display_name": "Text", "created_at": "2026-12-01T00:00:00Z", "capabilities": {"image_input": {"supported": False}}}]})
        self.reply(200, {"data": [{"id": "gpt-old", "created": 1}, {"id": "gpt-new", "created": 9}, {"id": "text-embedding-3", "created": 10}, {"id": "tts-1", "created": 10},
                                  {"id": "blind-pro", "created": 11, "input_modalities": ["text"]}, {"id": "gpt-new-mini", "created": 8}]})
    def do_POST(self):
        raw = self.rfile.read(int(self.headers["Content-Length"]))
        form = dict(urllib.parse.parse_qsl(raw.decode())) if "form" in self.headers["Content-Type"] else {}
        if self.path == "/token":
            if form["grant_type"] == "refresh_token":
                if form["refresh_token"] != passes["refresh"] or form["client_id"] != "oaiapp_1": return self.reply(400, {"error": "invalid_grant"})
                return self.reply(200, new_pass("oaiapp_1", None))
            was = asked.pop(form["code"], None)
            if not was or was["code_challenge"] != web(hashlib.sha256(form["code_verifier"].encode()).digest()) or was["redirect_uri"] != form["redirect_uri"] or form["client_id"] != "oaiapp_1":
                return self.reply(400, {"error": "invalid_grant"})
            return self.reply(200, new_pass("oaiapp_1", was["nonce"]))
        if self.path == "/revoke": revoked.append(form["token"]); return self.reply(200, {})
        body = json.loads(raw)
        if self.path == "/orkeys":
            was = asked.pop(body["code"], None)
            good = was and was["code_challenge"] == web(hashlib.sha256(body["code_verifier"].encode()).digest())
            return self.reply(200, {"key": KEY}) if good else self.reply(403, {"error": {"message": "Invalid code or code_verifier"}})
        if self.path == "/plan/responses":
            if self.headers.get("Authorization") != f"Bearer {passes['valid']}": return self.reply(401, {"detail": "no"})
            if body["model"] == "used": return self.reply(429, {"error": {"code": "subscription_sharing_usage_limit_exceeded", "message": "limit"}})
            if body["model"] == "picky" and "reasoning" in body: return self.reply(400, {"error": {"code": "subscription_sharing_unsupported_capability", "param": "reasoning"}})
            parts = body["input"][-1]["content"]
            said = f"model={body['model']} turns={len(body['input'])} pictures={sum(part['type'] == 'input_image' for part in parts)} stored={body['store']} system={body['instructions']} {parts[0]['text']}"
            events = [{"type": "response.created"}, {"type": "response.output_text.delta", "delta": said[:10]}, {"type": "response.output_text.delta", "delta": said[10:]}]
            if body["model"] == "fails": events.append({"type": "response.failed", "response": {"error": {"code": "server_error", "message": "it broke"}}})
            elif body["model"] != "cut": events.append({"type": "response.completed"})
            data = "".join(f"event: {event['type']}\ndata: {json.dumps(event)}\n\n" for event in events).encode()
            self.send_response(200); self.send_header("Content-Type", "text/event-stream"); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
            return
        if not self.allowed(): return
        model, anthropic = body["model"], self.path.startswith("/v1a")
        extras = [name for name in ("reasoning_effort", "output_config", "cache_control") if name in body]
        if model == "picky" and extras: return self.reply(400, {"error": {"message": "Unrecognized request argument supplied: " + extras[0]}})
        if model == "blind": return self.reply(400, {"error": {"message": "image_url is not supported by this model"}})
        if model == "broke": return self.reply(429, {"error": {"message": "You exceeded your current quota", "code": "insufficient_quota"}})
        if model == "gone": return self.reply(404, {"error": {"message": "The model does not exist"}})
        if model == "slow": time.sleep(5)
        if model == "flaky" and not getattr(self.server, "tried", False):
            self.server.tried = True
            return self.reply(529 if anthropic else 503, {"error": {"message": "Overloaded"}})
        messages = body["messages"] if anthropic else body["messages"][1:]
        system = body.get("system") if anthropic else body["messages"][0]["content"]
        last = messages[-1]["content"]
        words = last if isinstance(last, str) else " ".join(part["text"] for part in last if part["type"] == "text")
        pictures = sum(1 for message in messages if isinstance(message["content"], list) for part in message["content"] if part["type"] in ("image", "image_url"))
        said = f"model={model} turns={len(messages)} pictures={pictures} extras={','.join(extras)} system={system} {words}"
        if anthropic: return self.reply(200, {"content": [{"type": "thinking", "thinking": ""}, {"type": "text", "text": said}], "stop_reason": "refusal" if model == "shy" else "end_turn"})
        self.reply(200, {"choices": [{"message": {"role": "assistant", "content": said}}]})

server = ThreadingHTTPServer(("127.0.0.1", 0), Service)
print(server.server_port, flush=True)
server.serve_forever()
