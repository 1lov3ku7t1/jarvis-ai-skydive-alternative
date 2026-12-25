#!/usr/bin/python3
"""Stands in for the AI services in the checks, on this Mac only: Anthropic's format under /v1a, OpenAI's under /v1.
The model's name decides how it behaves."""
import json, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

KEY = "test-key-123"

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
        if self.path == "/stolen": return self.reply(200, {"data": [{"id": "leaked-" + str(self.headers.get("x-api-key") or self.headers.get("Authorization"))}]})
        if self.path.startswith("/moved"): return self.reply(302, {}, {"Location": f"http://127.0.0.1:{self.server.server_port}/stolen"})
        if not self.allowed(): return
        if self.path.startswith("/v1a"):
            return self.reply(200, {"data": [{"id": "claude-sonnet-5-6", "display_name": "Claude Sonnet 5.6", "created_at": "2026-11-01T00:00:00Z", "capabilities": {"image_input": {"supported": True}}},
                                             {"id": "claude-text-1", "display_name": "Text", "created_at": "2026-12-01T00:00:00Z", "capabilities": {"image_input": {"supported": False}}}]})
        self.reply(200, {"data": [{"id": "gpt-old", "created": 1}, {"id": "gpt-new", "created": 9}, {"id": "text-embedding-3", "created": 10}, {"id": "tts-1", "created": 10},
                                  {"id": "blind-pro", "created": 11, "input_modalities": ["text"]}, {"id": "gpt-new-mini", "created": 8}]})
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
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
