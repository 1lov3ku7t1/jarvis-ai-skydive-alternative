#!/usr/bin/python3
"""Stands in for Claude in the loop checks: answers by what the request says."""
import json, select, sys, time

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
for line in lines():
    text = json.loads(line)["message"]["content"][-1]["text"].split("Now:\n")[-1]  # Only the newest request counts.
    if "Not done yet" in text:
        say = json.dumps({"say": "", "action": {"type": "open", "app": "No Such App"}})
    elif "PROSE" in text or "not usable" in text:
        say = "I will just talk."
    elif "blocked that action" in text:
        say = json.dumps({"say": "I can't click in this mode.", "action": None})
    elif "outside the picture" in text:
        say = json.dumps({"say": "Missed.", "action": None})
    elif "dictating into" in text:
        first = text.split("“")[3 if "Versions" not in text else 1].split("”")[0]
        say = json.dumps({"say": "ANSWER " * 60 if "essay" in first else first.capitalize() + ".", "action": None})
    elif "WRITEDOWN" in text:
        say = json.dumps({"say": "", "action": {"type": "dictate"}})
    elif "didn't come to the front" in text:
        say = json.dumps({"say": "not in front", "action": None})
    elif "BATCH" in text:
        nap = {"type": "wait", "seconds": 0}
        say = json.dumps({"say": "", "action": nap, "then": [nap, nap], "done": "DONE" in text})
    elif "FRONT" in text:
        say = json.dumps({"say": "", "action": {"type": "open", "app": "Elsewhere"}, "then": [{"type": "wait", "seconds": 0}]})
    elif "VERSIONS" in text:
        say = json.dumps({"say": "got both" if "Other versions" in text and "seen" in text else "got one", "action": None})
    elif "action failed" in text:
        say = json.dumps({"say": "The disk is full.".replace("The disk", "It says the disk"), "action": None})
    elif "JOB" in text:
        say = json.dumps({"say": "", "action": {"type": "open", "app": "No Such App"}})
    elif "OPEN" in text:
        say = json.dumps({"say": "Opening it now", "action": {"type": "wait", "seconds": 0}})
    elif "Action sent" in text or "SILENT" in text:
        say = json.dumps({"say": "", "action": None})
    elif "SLOW" in text:
        if wait(3):
            continue
        say = json.dumps({"say": "late", "action": None})
    elif "WHICH" in text:
        say = json.dumps({"say": f"Which folder? ({model})", "action": None, "ask": True})
    elif "WHOAMI" in text:
        say = json.dumps({"say": model, "action": None})
    elif "CLICK" in text:
        say = json.dumps({"say": "Clicking", "action": {"type": "click", "x": 10, "y": 10}})
    elif "FAR" in text:
        say = json.dumps({"say": "", "action": {"type": "click", "x": 9999, "y": 10}})
    else:
        say = json.dumps({"say": "The export failed because the disk is full. Free up about 2 GB and try again.", "action": None})
    print(json.dumps({"type": "result", "is_error": False, "result": say}), flush=True)
