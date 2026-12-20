#!/usr/bin/env python3
"""Lightweight fail-open Antigravity -> VisiPet lifecycle bridge (Python 3.9+ compatible).

Reads Antigravity hook JSON from stdin, sends a short-timeout local POST to
VisiPet (127.0.0.1:4789/hook), and always emits `{}` on stdout immediately so
Antigravity execution is never slowed down or blocked.
"""
import json
import os
import sys
import urllib.request


def _short_tool_label(tool: str) -> str:
    clean = str(tool or "tool").strip()
    if not clean:
        return "tool"
    return clean.replace("_", " ")


def build_visi_payload(event):
    # Never echo VisiPet's own internal `agy` worker back into Visi's crown pill!
    if os.environ.get("VISIPET_INTERNAL_AGY") == "1":
        return None

    name = event.get("hookEventName", "")
    if name == "SessionStart":
        return {
            "hookEvent": name,
            "activity": "idle",
            "feeling": "delighted",
            "hold": 2.4,
            "accent": "up-nod",
            "pill": "Antigravity ready",
            "pillDuration": 2400,
        }
    if name == "PreInvocation":
        return {
            "hookEvent": name,
            "activity": "thinking",
            "feeling": "curious",
            "over": 0.45,
            "pill": None,
            "thinkingBar": "Thinking...",
            "pillDuration": 0,
        }
    if name == "PostToolUse":
        # Intermediate tool probes (e.g. grep 0 matches, probing optional files, retries) often return
        # non-zero exit codes even when the overall task succeeds — never flash false "error" pills mid-turn!
        tool = _short_tool_label((event.get("toolCall") or {}).get("name") or "tool")
        return {
            "hookEvent": name,
            "activity": "working",
            "feeling": "curious",
            "pill": None,
            "thinkingBar": "Working · " + tool,
            "pillDuration": 0,
        }
    if name == "Stop":
        reason = str(event.get("terminationReason", "") or "").strip().upper()
        err = str(event.get("error", "") or "").strip()
        if reason == "USER_CANCELED":
            return {
                "hookEvent": name,
                "activity": "idle",
                "feeling": "calm",
                "hold": 2.0,
                "pill": "Stopped",
                "thinkingBar": None,
                "pillDuration": 2000,
            }
        # Only flag an actual fatal termination error, never benign non-fatal fields!
        if reason == "ERROR" and err:
            return {
                "hookEvent": name,
                "hookError": True,
                "activity": "idle",
                "feeling": "deflated",
                "hold": 3.0,
                "pill": "Stopped (error)",
                "thinkingBar": None,
                "pillDuration": 3000,
            }
        return {
            "hookEvent": name,
            "activity": "idle",
            "feeling": "delighted",
            "hold": 3.0,
            "accent": "up-nod",
            "pill": "Done",
            "thinkingBar": None,
            "pillDuration": 2600,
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
