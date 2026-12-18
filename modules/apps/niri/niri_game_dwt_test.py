import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location(
    "niri_game_dwt", Path(__file__).with_name("niri_game_dwt.py")
)
dwt = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dwt)


def win(wid, app_id, focused=False):
    return {"id": wid, "app_id": app_id, "is_focused": focused}


class HandleTest(unittest.TestCase):
    def test_windows_changed_sets_initial_state(self):
        state = dwt.new_state()
        ev = {
            "WindowsChanged": {
                "windows": [
                    win(1, "com.mitchellh.ghostty", focused=False),
                    win(2, "com.mojang.minecraft", focused=True),
                ]
            }
        }
        self.assertIs(dwt.handle(state, ev), True)
        self.assertIsNone(dwt.handle(state, ev))

    def test_focus_changed_to_and_from_games_and_null(self):
        state = dwt.new_state()
        ev = {
            "WindowsChanged": {
                "windows": [
                    win(1, "com.mitchellh.ghostty", focused=True),
                    win(2, "steam_app_12345"),
                    win(3, "cs2"),
                    win(4, None),
                ]
            }
        }
        self.assertIs(dwt.handle(state, ev), False)
        self.assertIs(dwt.handle(state, {"WindowFocusChanged": {"id": 2}}), True)
        self.assertIsNone(dwt.handle(state, {"WindowFocusChanged": {"id": 3}}))
        self.assertIs(dwt.handle(state, {"WindowFocusChanged": {"id": None}}), False)
        self.assertIs(dwt.handle(state, {"WindowFocusChanged": {"id": 3}}), True)
        self.assertIs(dwt.handle(state, {"WindowFocusChanged": {"id": 4}}), False)

    def test_window_opened_or_changed_updates_and_ignores_unfocused(self):
        state = dwt.new_state()
        dwt.handle(state, {"WindowsChanged": {"windows": [win(1, "ghostty", True)]}})
        opened_bg = {"WindowOpenedOrChanged": {"window": win(2, "com.mojang.minecraft")}}
        self.assertIsNone(dwt.handle(state, opened_bg))
        opened_fg = {
            "WindowOpenedOrChanged": {"window": win(2, "com.mojang.minecraft", True)}
        }
        self.assertIs(dwt.handle(state, opened_fg), True)
        self.assertIsNone(dwt.handle(state, opened_fg))

    def test_window_closed_restores_dwt_when_focused_game_closes(self):
        state = dwt.new_state()
        dwt.handle(
            state,
            {"WindowsChanged": {"windows": [win(1, "com.mojang.minecraft", True)]}},
        )
        self.assertIs(dwt.handle(state, {"WindowClosed": {"id": 1}}), False)

    def test_ignores_unrelated_events(self):
        state = dwt.new_state()
        self.assertIsNone(dwt.handle(state, {"OverviewOpenedOrClosed": {"is_open": True}}))

    def test_does_not_match_similar_app_ids(self):
        state = dwt.new_state()
        ev = {"WindowsChanged": {"windows": [win(1, "steam_app_abc", True)]}}
        self.assertIs(dwt.handle(state, ev), False)


if __name__ == "__main__":
    unittest.main()
