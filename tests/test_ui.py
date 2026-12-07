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


def run_in_pty(argv, keys, env=None, settle=0.4, timeout=10.0):
    """Run argv in a pseudo-terminal, send keys, and return (exit code, text output).

    Waits `settle` seconds before each key so menus have drawn, then reads until the child
    closes the terminal and has exited (up to `timeout`), not for a fixed time: a slow machine
    gets the whole output and a real exit code instead of a cut-off one."""
    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(ROOT)
        os.execvpe(argv[0], argv, env if env is not None else os.environ)
    out = b""

    def read(wait):
        nonlocal out
        end = time.time() + wait
        while time.time() < end:
            if select.select([fd], [], [], 0.05)[0]:
                try:
                    data = os.read(fd, 65536)
                except OSError:  # EIO: the child closed the terminal
                    return False
                if not data:
                    return False
                out += data
        return True

    for k in keys:
        read(settle)
        os.write(fd, k)
    read(timeout)
    end = time.time() + timeout
    while True:
        done, status = os.waitpid(pid, os.WNOHANG)
        if done:
            break
        if time.time() > end:
            os.kill(pid, 9)
            os.waitpid(pid, 0)
            raise AssertionError("timed out; output so far:\n" + out.decode(errors="replace"))
        time.sleep(0.05)
    os.close(fd)
    text = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", out.decode(errors="replace"))
    return os.waitstatus_to_exitcode(status), text


def drive(script, keys, settle=0.4):
    """Run a bash snippet (with lib/ui.sh loaded) in a pty, send keys, return its text output."""
    return run_in_pty(["bash", "-c", "set -euo pipefail; . lib/ui.sh; " + script], keys, settle=settle)[1]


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


def sand_env(tmp, **extra):
    """A throwaway HOME and config, and the fake docker first on PATH."""
    return dict(os.environ, HOME=tmp, SAND_CONFIG_DIR=os.path.join(tmp, "config"), NO_COLOR="1",
                PATH=os.path.join(ROOT, "tests", "bin") + os.pathsep + os.environ["PATH"], **extra)


def drive_sand(args, keys, tmp, settle=0.6, **env):
    """Run bin/sand in a pty with sand_env, send keys, return (exit code, text output)."""
    return run_in_pty([os.path.join(ROOT, "bin", "sand")] + args, keys, sand_env(tmp, **env), settle=settle)


def make_instance(tmp, name):
    os.makedirs(os.path.join(tmp, "config", "instances"), exist_ok=True)
    with open(os.path.join(tmp, "config", "instances", name + ".env"), "w") as f:
        f.write('BASE_IMAGE="ubuntu:26.04"\nFAMILY="apt"\nPORTS="3000"\n')


class TerminalTests(unittest.TestCase):
    """On a terminal, shell and exec must give docker one (-t): without it bash shows no prompt
    and looks hung. tty_flags once ran inside $(...), where stdout is a pipe, so it never did."""

    def docker_execs(self, args):
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            make_instance(tmp, "alpha")
            log = os.path.join(tmp, "docker.log")
            code, out = drive_sand(args, [], tmp, FAKE_DOCKER_RUNNING="1", FAKE_DOCKER_LOG=log)
            self.assertEqual(code, 0, out)
            with open(log) as f:
                return [l for l in f.read().splitlines() if " sand-alpha " in l and "/home/dev/work" in l]

    def test_shell_gets_a_terminal(self):
        execs = self.docker_execs(["shell", "-n", "alpha"])
        self.assertTrue(execs and all(l.startswith("docker exec -it ") for l in execs), execs)

    def test_exec_gets_a_terminal(self):
        execs = self.docker_execs(["exec", "-n", "alpha", "--", "true"])
        self.assertTrue(execs and all(l.startswith("docker exec -it ") for l in execs), execs)


class CopyTests(unittest.TestCase):
    """cp-in asks about each file the container already has, with a box to answer for all."""

    def test_overwrite_for_all_after_merging_the_folder(self):
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            make_instance(tmp, "alpha")
            ctr, src = os.path.join(tmp, "ctr"), os.path.join(tmp, "src", "proj")
            os.makedirs(os.path.join(ctr, "run", "sand"))
            open(os.path.join(ctr, "run", "sand", "net"), "w").close()
            for root, text in ((os.path.join(ctr, "home", "dev", "work", "proj"), "old"), (src, "new")):
                os.makedirs(root)
                for name in ("a.txt", "b.txt"):
                    with open(os.path.join(root, name), "w") as f:
                        f.write(text)
            # folder: enter = merge; a.txt: up to Overwrite, space ticks "all", enter; b.txt: not asked
            code, out = drive_sand(["cp-in", src, "-n", "alpha"], [ENTER, UP + b" ", ENTER], tmp,
                                   FAKE_DOCKER_RUNNING="1", FAKE_DOCKER_ROOT=ctr)
            self.assertEqual(code, 0, out)
            self.assertIn("Folder ~/work/proj already exists", out)
            self.assertEqual(out.count("already exists, with different content"), 1, out)
            self.assertIn("2 overwritten", out)
            for name in ("a.txt", "b.txt"):
                with open(os.path.join(ctr, "home", "dev", "work", "proj", name)) as f:
                    self.assertEqual(f.read(), "new")


class ConfirmTests(unittest.TestCase):
    def test_purge_needs_the_word_not_just_yes(self):
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            os.makedirs(os.path.join(tmp, "config", "instances"))
            with open(os.path.join(tmp, "config", "instances", "keep.env"), "w") as f:
                f.write('BASE_IMAGE="ubuntu:26.04"\n')
            code, out = drive_sand(["uninstall", "--purge"], [b"y" + ENTER], tmp)
            self.assertNotEqual(code, 0)
            self.assertIn("Type 'purge'", out)
            self.assertIn("Aborted", out)
            self.assertTrue(os.path.exists(os.path.join(tmp, "config", "instances", "keep.env")))


if __name__ == "__main__":
    unittest.main()
