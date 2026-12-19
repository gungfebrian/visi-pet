#!/usr/bin/env python3
"""Lightweight fail-open Antigravity -> VisiPet lifecycle bridge (Python 3.9+ compatible).

Reads Antigravity hook JSON from stdin, sends a short-timeout local POST to
VisiPet (127.0.0.1:4789/hook), and always emits `{}` on stdout immediately so
Antigravity execution is never slowed down or blocked.
"""
import json
import sys
import urllib.request


def build_visi_payload(event):
    name = event.get("hookEventName", "")
    if name == "SessionStart":
        return {
            "activity": "idle",
            "feeling": "delighted",
            "hold": 2.8,
            "accent": "up-nod",
            "pill": "✨ Antigravity siap",
            "pillDuration": 2800,
        }
    if name == "PreInvocation":
        return {
            "activity": "thinking",
            "feeling": "curious",
            "over": 0.45,
            "pill": "🧠 Antigravity berpikir...",
            "pillDuration": 0,
        }
    if name == "PostToolUse":
        tool = (event.get("toolCall") or {}).get("name") or "tool"
        err = event.get("error") or ""
        if err:
            return {
                "activity": "thinking",
                "feeling": "startled",
                "hold": 2.5,
                "pill": "⚠️ " + str(tool) + " error",
                "pillDuration": 3000,
            }
        return {
            "activity": "working",
            "feeling": "curious",
            "pill": "⚡ " + str(tool),
            "pillDuration": 3200,
        }
    if name == "Stop":
        reason = event.get("terminationReason", "")
        err = event.get("error") or ""
        if err or reason == "ERROR":
            return {
                "activity": "idle",
                "feeling": "deflated",
                "hold": 3.5,
                "pill": "⚠️ Antigravity berhenti (error)",
                "pillDuration": 3500,
            }
        return {
            "activity": "idle",
            "feeling": "delighted",
            "hold": 3.5,
            "accent": "up-nod",
            "pill": "✨ Antigravity selesai!",
            "pillDuration": 3500,
        }
    return None


def main():
    try:
        raw = sys.stdin.read()
        event = json.loads(raw) if raw.strip() else {}
        payload = build_visi_payload(event)
        if payload:
            req = urllib.request.Request(
                "http://127.0.0.1:4789/hook",
                data=json.dumps(payload).encode("utf-8"),
                headers={"Content-Type": "application/json"},
                method="POST",
            )
            with urllib.request.urlopen(req, timeout=0.18):
                pass
    except Exception:
        pass
    sys.stdout.write("{}\n")


if __name__ == "__main__":
    main()
