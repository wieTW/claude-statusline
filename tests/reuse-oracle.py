#!/usr/bin/env python3
"""Independent count of SendMessage reuses in one main transcript (JSON Lines on argv[1] or stdin).

This is the oracle the suite holds lib/collect.sh against. It shares no code with that module and reads the
transcript its own way (Python's json module, line by line), so a mistake in the jq filter cannot repeat here.
It counts the distinct tool_use_id values for which all four conditions of the spec hold:

  1. an assistant line earlier in the transcript holds a tool_use block with that id and the name SendMessage;
  2. a user line's message content holds, as its first tool_result block, a block with that tool_use_id;
  3. that user line's toolUseResult is an object whose success is true;
  4. that toolUseResult's resumedAgentId is a string, or its message is a string starting with
     "Message queued for delivery to ".

A line that is not valid JSON, or not an object, is skipped. Prints the count and nothing else.
"""
import json
import sys

QUEUED = "Message queued for delivery to "


def blocks(line):
    msg = line.get("message")
    if not isinstance(msg, dict):
        return []
    content = msg.get("content")
    if not isinstance(content, list):
        return []
    return [b for b in content if isinstance(b, dict)]


def main():
    src = open(sys.argv[1], encoding="utf-8", errors="replace") if len(sys.argv) > 1 else sys.stdin
    sends = set()
    counted = set()
    for raw in src:
        try:
            line = json.loads(raw)
        except ValueError:
            continue
        if not isinstance(line, dict):
            continue
        kind = line.get("type")
        if kind == "assistant":
            for b in blocks(line):
                if b.get("type") == "tool_use" and b.get("name") == "SendMessage" and isinstance(b.get("id"), str):
                    sends.add(b["id"])
        elif kind == "user":
            first = next((b for b in blocks(line) if b.get("type") == "tool_result"), None)
            if first is None:
                continue
            tid = first.get("tool_use_id")
            if not isinstance(tid, str) or tid not in sends:
                continue
            res = line.get("toolUseResult")
            if not isinstance(res, dict) or res.get("success") is not True:
                continue
            msg = res.get("message")
            if isinstance(res.get("resumedAgentId"), str) or (isinstance(msg, str) and msg.startswith(QUEUED)):
                counted.add(tid)
    print(len(counted))


if __name__ == "__main__":
    main()
