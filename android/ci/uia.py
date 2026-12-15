#!/usr/bin/env python3
"""Tiny UiAutomator driver for the release smoke test: find a node by resource-id, text or
content-desc in a fresh `uiautomator dump`, and tap it. Usage:
  uia.py tap id:generateButton      uia.py wait text:Studio      uia.py has desc:Undo"""
import re, subprocess, sys, time, xml.etree.ElementTree as ET

def dump():
    for _ in range(3):
        subprocess.run(["adb", "shell", "uiautomator", "dump", "/sdcard/ui.xml"], capture_output=True)
        out = subprocess.run(["adb", "exec-out", "cat", "/sdcard/ui.xml"], capture_output=True).stdout
        try:
            return ET.fromstring(out)
        except ET.ParseError:
            time.sleep(1)
    return ET.fromstring("<hierarchy/>")

def find(sel):
    kind, value = sel.split(":", 1)
    attr = {"id": "resource-id", "text": "text", "desc": "content-desc"}[kind]
    for n in dump().iter("node"):
        v = n.get(attr, "")
        if v == value or (attr == "resource-id" and v.endswith("/" + value)):
            x1, y1, x2, y2 = map(int, re.findall(r"\d+", n.get("bounds")))
            return (x1 + x2) // 2, (y1 + y2) // 2
    return None

def wait(sel, timeout=30):
    end = time.time() + timeout
    while time.time() < end:
        p = find(sel)
        if p:
            return p
        time.sleep(1)
    sys.exit(f"not found within {timeout}s: {sel}")

cmd, sel = sys.argv[1], sys.argv[2]
if cmd == "tap":
    x, y = wait(sel)
    subprocess.run(["adb", "shell", "input", "tap", str(x), str(y)], check=True)
    time.sleep(1)
elif cmd == "wait":
    wait(sel, int(sys.argv[3]) if len(sys.argv) > 3 else 30)
elif cmd == "has":
    sys.exit(0 if find(sel) else 1)
