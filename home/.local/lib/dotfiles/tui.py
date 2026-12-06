# Questions on the terminal for the repo's Python scripts (apply-apps, cloud-drive): keys
# one at a time, the lines redrawn in place, no dependencies.

import os
import re
import sys

# Plain text into a pipe or a log.
COLOURS = ("\033[34m", "\033[32m", "\033[31m", "\033[33m", "\033[2m", "\033[1m", "\033[0m")
BLUE, GREEN, RED, YELLOW, DIM, BOLD, RESET = COLOURS if sys.stdout.isatty() else ("",) * len(COLOURS)


class Aborted(Exception):
    pass


class Screen:
    def __enter__(self):
        import termios
        import tty

        self.fd = sys.stdin.fileno()
        self.saved = termios.tcgetattr(self.fd)
        # TCSANOW: keys typed while the last question closed still count.
        tty.setcbreak(self.fd, termios.TCSANOW)
        self.height = 0
        sys.stdout.write("\033[?25l")
        return self

    def __exit__(self, *exc):
        import termios

        termios.tcsetattr(self.fd, termios.TCSADRAIN, self.saved)
        sys.stdout.write("\033[?25h")
        sys.stdout.flush()

    def draw(self, lines):
        width = os.get_terminal_size().columns
        # Cut to the width: a wrapped line would throw the redraw off.
        lines = [fit(line, width - 1) for line in lines]
        up = f"\033[{self.height}F" if self.height else "\r"
        sys.stdout.write(up + "\033[J" + "\n".join(lines) + "\n")
        sys.stdout.flush()
        self.height = len(lines)

    def key(self):
        import select

        ch = os.read(self.fd, 1)
        if ch in (b"", b"\x03", b"\x04"):
            raise Aborted
        if ch == b"\x1b":
            if not select.select([self.fd], [], [], 0.05)[0]:
                return "esc"
            seq = os.read(self.fd, 2)
            # Drain any trailing bytes of longer CSI/SS3 sequences (Delete, Home, End, F-keys).
            while select.select([self.fd], [], [], 0.005)[0]:
                seq += os.read(self.fd, 16)
            return {b"[A": "up", b"[B": "down", b"[C": "right", b"[D": "left"}.get(seq, "")
        if ch in (b"\r", b"\n"):
            return "enter"
        if ch == b"\x7f":
            return "backspace"
        # A paste or a non-ASCII letter: the rest of its bytes.
        if ch[0] >= 0xC0:
            ch += os.read(self.fd, 3 if ch[0] >= 0xF0 else 2 if ch[0] >= 0xE0 else 1)
        return ch.decode(errors="ignore")


def fit(line, width):
    out, seen = "", 0
    for part in re.split(r"(\033\[[0-9;?]*[A-Za-z])", line):
        if part.startswith("\033"):
            out += part
        else:
            out += part[: max(width - seen, 0)]
            seen += len(part)
    return out + RESET


def scrolled(items, cursor, room):
    top = max(0, min(cursor - room // 2, len(items) - room))
    return top, items[top : top + room]


# Every field on screen at once: ↑↓ or tab move, enter goes on, past the last it
# takes them. A field is (label, example) or (label, example, value). `check` returns
# the answers, or an error to show. None for esc.
def form(title, fields, check, note=""):
    values, cursor, error = [f[2] if len(f) > 2 else "" for f in fields], 0, ""
    with Screen() as screen:
        while True:
            lines = [f"{BOLD}{title}{RESET}"] + ([f"{DIM}{note}{RESET}"] if note else []) + [""]
            for i, (label, example, *_) in enumerate(fields):
                here = i == cursor
                shown = f"{values[i]}{BLUE}▏{RESET}" if here else values[i]
                if not values[i]:
                    shown += f"{DIM}{example}{RESET}"
                lines.append(f" {BLUE + '❯' + RESET if here else ' '} {label:<16}{shown}")
            lines += ["", f"{RED}{error}{RESET}" if error else f"{DIM}↑↓ tab move · enter next · esc cancel{RESET}"]
            screen.draw(lines)
            key = screen.key()
            error = ""
            if key == "esc":
                return None
            if key == "up":
                cursor = (cursor - 1) % len(fields)
            elif key in ("down", "\t"):
                cursor = (cursor + 1) % len(fields)
            elif key == "backspace":
                values[cursor] = values[cursor][:-1]
            elif key == "enter":
                if cursor < len(fields) - 1:
                    cursor += 1
                else:
                    answers = check(values)
                    if isinstance(answers, dict):
                        return answers
                    error = answers
            elif key and key.isprintable():
                values[cursor] += key


# One of `items`, each (title, note): its index, None for esc.
def choose(title, items, note="", cursor=0):
    if not items:
        return None
    width = max(len(t) for t, _ in items) + 2
    with Screen() as screen:
        while True:
            lines = [f"{BOLD}{title}{RESET}"] + ([f"{DIM}{note}{RESET}"] if note else []) + [""]
            top, part = scrolled(items, cursor, max(os.get_terminal_size().lines - 6, 3))
            for i, (t, n) in enumerate(part, top):
                here = i == cursor
                shown = f"{BLUE}{t:<{width}}{RESET}" if here else f"{t:<{width}}"
                lines.append(f" {BLUE + '❯' + RESET if here else ' '} {shown}{DIM}{n}{RESET}")
            lines += ["", f"{DIM}↑↓ move · enter pick · esc cancel{RESET}"]
            screen.draw(lines)
            key = screen.key()
            if key == "up":
                cursor = (cursor - 1) % len(items)
            elif key == "down":
                cursor = (cursor + 1) % len(items)
            elif key == "esc":
                return None
            elif key == "enter":
                return cursor
