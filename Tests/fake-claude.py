#!/usr/bin/python3
"""Stands in for Claude Code in the tests: same input and output lines, no network, no usage."""
import json, os, select, sys, time

def wait(seconds):
    """Waits like a long answer. True when the program is told to drop it."""
    end = time.time() + seconds
    while time.time() < end:
        if select.select([sys.stdin], [], [], 0.05)[0]:
            line = sys.stdin.buffer.raw.readline().decode()
            if "interrupt" in line:
                print(json.dumps({"type": "result", "subtype": "error_during_execution", "is_error": True}), flush=True)
                return True
            waiting.append(line)
    return False

waiting = []
def lines():
    while True:
        line = waiting.pop(0) if waiting else sys.stdin.buffer.raw.readline().decode()
        if not line:
            return
        if "control_request" not in line:
            yield line

model = sys.argv[sys.argv.index("--model") + 1]
count = 0
for line in lines():
    content = json.loads(line)["message"]["content"]
    text = content[-1]["text"]
    count += 1
    if text.endswith("CRASH"):
        os._exit(3)
    if text.endswith("HANG") and wait(30):
        continue
    if text.endswith("STUBBORN"):
        time.sleep(30)
    print(json.dumps({"type": "system", "subtype": "init"}), flush=True)
    if text.endswith("LOGIN"):
        result = {"type": "result", "is_error": True, "result": "Failed to authenticate: run `claude auth login`"}
    else:
        image = str(content[0]["type"] == "image").lower()
        result = {"type": "result", "is_error": False, "result": f"model={model} n={count} image={image} {text}"}
    print(json.dumps(result), flush=True)
