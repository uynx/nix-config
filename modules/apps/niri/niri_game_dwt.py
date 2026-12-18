import json
import os
import re
import subprocess

GAME_RE = re.compile(r"^(com\.mojang\.minecraft|steam_app_[0-9]+|cs2)$")


def new_state():
    return {"windows": {}, "focused": None, "no_dwt": None}


def is_game(app_id):
    return bool(app_id and GAME_RE.match(app_id))


def handle(state, event):
    if "WindowsChanged" in event:
        wins = event["WindowsChanged"]["windows"]
        state["windows"] = {w["id"]: w.get("app_id") for w in wins}
        state["focused"] = next(
            (w["id"] for w in wins if w.get("is_focused")), None
        )
    elif "WindowOpenedOrChanged" in event:
        w = event["WindowOpenedOrChanged"]["window"]
        state["windows"][w["id"]] = w.get("app_id")
        if w.get("is_focused"):
            state["focused"] = w["id"]
    elif "WindowClosed" in event:
        wid = event["WindowClosed"]["id"]
        state["windows"].pop(wid, None)
        if state["focused"] == wid:
            state["focused"] = None
    elif "WindowFocusChanged" in event:
        state["focused"] = event["WindowFocusChanged"]["id"]
    else:
        return None

    want = is_game(state["windows"].get(state["focused"]))
    if want == state["no_dwt"]:
        return None
    state["no_dwt"] = want
    return want


def main():
    dwt_cfg = os.environ["NIRI_DWT_CFG"]
    no_dwt_cfg = os.environ["NIRI_NO_DWT_CFG"]
    state = new_state()
    proc = subprocess.Popen(
        ["niri", "msg", "-j", "event-stream"],
        stdout=subprocess.PIPE,
        text=True,
    )
    try:
        for line in proc.stdout:
            flip = handle(state, json.loads(line))
            if flip is None:
                continue
            cfg = no_dwt_cfg if flip else dwt_cfg
            subprocess.run(
                ["niri", "msg", "action", "load-config-file", "--path", cfg],
                check=True,
            )
    finally:
        proc.terminate()
        proc.wait()


if __name__ == "__main__":
    main()
