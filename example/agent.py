#!/usr/bin/env python3
"""A scripted stand-in for the coding agent, so you can watch the loop with no accounts and no
model. It follows the playbook's steps through the real queue.sh: count first, oldest first,
say what it is doing, ask instead of guessing, change the app, write the changelog, ship, and
mark the item Done with "Build N".

It is not an AI. It understands three kinds of request about the demo app (theme, text size,
accent colour) and asks a question about anything else. In a real app this is where a coding
agent reads PLAYBOOK.md and edits your code.

    agent.py <state-dir>      (agent.sh runs it)
"""
import json
import os
import re
import subprocess
import sys
import time
from datetime import date

STATE = sys.argv[1]
HERE = os.path.dirname(os.path.abspath(__file__))
QUEUE = os.path.join(HERE, "..", "queue.sh")
PAUSE = float(os.environ.get("EXAMPLE_PAUSE", "1.2"))  # so the page can show each step

COLOURS = {"yellow": "#FFCB05", "blue": "#1747C9", "green": "#1E8E4E", "red": "#D4351C", "orange": "#F26B1D", "purple": "#6B3FA0", "pink": "#D6457F"}


def queue(*args):
    return subprocess.run(["bash", QUEUE, *args], check=True, capture_output=True, text=True).stdout.strip()


def read(name):
    with open(os.path.join(STATE, name)) as f:
        return json.load(f)


def write(name, value):
    path = os.path.join(STATE, name)
    with open(path + ".tmp", "w") as f:
        json.dump(value, f, indent=2)
        f.write("\n")
    os.replace(path + ".tmp", path)


def decide(text):
    """What a request means for the demo app: (task title, changes, changelog line), or a question."""
    words = text.lower()
    colour = next((name for name in COLOURS if re.search(rf"\b{name}\b", words)), None)
    if re.search(r"\b(dark|night)\b", words):
        return "Switch the app to a dark theme", {"theme": "dark"}, "The app now uses a dark theme."
    if re.search(r"\b(light|bright)\b", words):
        return "Switch the app to a light theme", {"theme": "light"}, "The app now uses a light theme."
    if re.search(r"\b(bigger|larger|big|large)\b", words):
        return "Make the text larger", {"scale": "+"}, "Text is larger."
    if re.search(r"\b(smaller|small)\b", words):
        return "Make the text smaller", {"scale": "-"}, "Text is smaller."
    if colour:
        return f"Change the accent colour to {colour}", {"accent": COLOURS[colour]}, f"The accent colour is now {colour}."
    if re.search(r"\b(colou?r|accent)\b", words):
        return "Which colour? I know " + ", ".join(COLOURS) + "."
    return "This scripted demo agent only knows themes, text size and accent colour. Which of those would you like? (A real coding agent would take your request from here.)"


def apply(changes):
    app = read("app.json")
    for key, value in changes.items():
        if key == "scale":
            app["scale"] = round(min(1.6, max(0.8, app["scale"] + (0.15 if value == "+" else -0.15))), 2)
        else:
            app[key] = value
    write("app.json", app)


def main():
    if int(queue("count")) == 0:
        print("Queue empty.")
        return
    shipped, lines, report = [], [], []
    items = json.loads(queue("list"))  # oldest first
    # An answer is a new item that points at the question it answers (reply_to). When the owner
    # answers, the original goes back to Planned, so both are here: work them as one request.
    listed = {item["id"] for item in items}
    answers = {item["reply_to"]["id"]: item for item in items if item["reply_to"]}
    for item in items:
        if item["reply_to"] and item["reply_to"]["id"] in listed:
            continue  # handled with its question
        answer = answers.get(item["id"])
        request = " ".join(filter(None, [item["reply_to"] and item["reply_to"]["text"], item["text"], answer and answer["text"]]))
        decision = decide(request)
        if isinstance(decision, str):
            queue("status", item["id"], "needs_input", decision)
            if answer:
                queue("status", answer["id"], "done", "Read; asked again.")
            report.append(f"needs_input  {item['text'][:50]!r}: asked a question")
            continue
        title, changes, line = decision
        queue("status", item["id"], "in_progress")
        task = queue("task", item["id"], title, "doing")
        time.sleep(PAUSE)
        apply(changes)
        time.sleep(PAUSE)
        shipped.append((item, task, line, answer))
        lines.append(line)
    if shipped:
        # "Ship": one build covers every item. The changelog entry is the gate in a real app.
        build = read("build.json")["build"] + 1
        write("changelog.json", [{"build": build, "date": date.today().isoformat(), "changes": lines}] + read("changelog.json"))
        write("build.json", {"build": build})
        for item, task, line, answer in shipped:
            queue("task-status", task, "done", f"demo{build:04d}")
            # Done only after the build exists, with "Build N" so the Changelog files it there.
            queue("status", item["id"], "done", f"{line.rstrip('.')}. Build {build}")
            if answer:
                queue("status", answer["id"], "done", "Answer used.")
            report.append(f"done         {item['text'][:50]!r}: build {build}")
    print("\n".join(report))


if __name__ == "__main__":
    main()
