#!/usr/bin/env python3
"""Terminal UI tests: drive lib/ui.sh menus through a pseudo-terminal with real keystrokes.

Run: python3 -m unittest discover -s tests -p 'test_*.py'
"""
import os
import pty
import re
import select
import time
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
UP, DOWN, ENTER = b"\x1b[A", b"\x1b[B", b"\r"


def drive(script, keys, settle=0.4):
    """Run a bash snippet (with lib/ui.sh loaded) in a pty, send keys, return its text output."""
    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(ROOT)
        os.execvp("bash", ["bash", "-c", "set -euo pipefail; . lib/ui.sh; " + script])
    out = b""

    def read(wait):
        nonlocal out
        end = time.time() + wait
        while time.time() < end:
            if select.select([fd], [], [], 0.05)[0]:
                try:
                    out += os.read(fd, 65536)
                except OSError:
                    return

    for k in keys:
        read(settle)
        os.write(fd, k)
    read(1.0)
    os.waitpid(pid, 0)
    return re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", out.decode(errors="replace"))


def result(text):
    m = re.findall(r"RESULT (.*)", text)
    return m[-1].strip() if m else None


class SelectTests(unittest.TestCase):
    def test_enter_picks_default(self):
        out = drive('ui_select "T" 1 a b c; echo "RESULT $UI_INDEX"', [ENTER])
        self.assertEqual(result(out), "1")

    def test_arrows_wrap_around(self):
        out = drive('ui_select "T" 0 a b c; echo "RESULT $UI_INDEX"', [UP, ENTER])
        self.assertEqual(result(out), "2")

    def test_vim_keys(self):
        out = drive('ui_select "T" 0 a b c; echo "RESULT $UI_INDEX"', [b"j", b"j", b"k", ENTER])
        self.assertEqual(result(out), "1")


class MultiTests(unittest.TestCase):
    def test_space_toggles_several(self):
        out = drive('ui_multi "T" "0 0 0" a b c; echo "RESULT ${UI_CHECKED[*]}"', [b" ", DOWN, DOWN, b" ", ENTER])
        self.assertEqual(result(out), "1 0 1")

    def test_preselected_can_be_unticked(self):
        out = drive('ui_multi "T" "1 1" a b; echo "RESULT ${UI_CHECKED[*]}"', [b" ", ENTER])
        self.assertEqual(result(out), "0 1")

    def test_a_toggles_all(self):
        out = drive('ui_multi "T" "0 1 0" a b c; echo "RESULT ${UI_CHECKED[*]}"', [b"a", ENTER])
        self.assertEqual(result(out), "0 0 0")  # something was ticked -> untick all
        out = drive('ui_multi "T" "0 0" a b; echo "RESULT ${UI_CHECKED[*]}"', [b"a", ENTER])
        self.assertEqual(result(out), "1 1")

    def test_checklist_right_after_a_text_prompt(self):
        out = drive('ui_input "P" ""; ui_multi "T" "0 0" a b; echo "RESULT ${UI_CHECKED[*]}"',
                    [ENTER, b" ", DOWN, b" ", ENTER])
        self.assertEqual(result(out), "1 1")


class InputTests(unittest.TestCase):
    def test_default_value_is_kept(self):
        out = drive('ui_input "Port" "3000"; echo "RESULT $UI_VALUE"', [ENTER])
        self.assertEqual(result(out), "3000")

    def test_confirm(self):
        self.assertIn("RESULT yes", drive('ui_confirm "Go?" y && echo "RESULT yes"', [ENTER]))
        self.assertIn("RESULT no", drive('ui_confirm "Go?" y || echo "RESULT no"', [b"n\r"]))


if __name__ == "__main__":
    unittest.main()


class SecretTests(unittest.TestCase):
    KEY = b"yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk="

    def snippet(self):
        return '. lib/vpn.sh; ui_secret "Key"; echo "RESULT $UI_VALUE"'

    def test_paste_shows_stars_not_the_key(self):
        out = drive(self.snippet(), [self.KEY, ENTER])
        self.assertEqual(result(out), self.KEY.decode())
        self.assertIn("*" * len(self.KEY), out)
        self.assertNotIn(self.KEY.decode(), out.split("RESULT")[0])

    def test_backspace_and_clear(self):
        out = drive(self.snippet(), [b"abc", b"\x7f", b"d", ENTER])
        self.assertEqual(result(out), "abd")
        out = drive(self.snippet(), [b"wrong", b"\x15", b"ok", ENTER])
        self.assertEqual(result(out), "ok")
