#!/usr/bin/env python3
"""Answer pill prompts with real input on a private Hyprland through isolated-gui.

Pass the compiled dotfiles-desktop executable as the only argument. Prompts must
survive clicks elsewhere and other panels, and close when answered or cancelled.
"""

import contextlib
import json
import os
from pathlib import Path
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import time

CONFIG = Path(__file__).resolve().parents[2] / "config"
ESCAPE, ENTER, KEY_A = 1, 28, 30
OUTSIDE = (120, 500)
KEYMAP = b"""xkb_keymap {
xkb_keycodes { include "evdev+aliases(qwerty)" };
xkb_types { include "complete" };
xkb_compat { include "complete" };
xkb_symbols { include "pc+us+inet(evdev)" };
};\0"""
WINDOW = """
import sys
import gi
gi.require_version("Gtk", "4.0")
from gi.repository import Gtk
def activate(app):
    window = Gtk.ApplicationWindow(application=app, title="Chat - with separators", maximized=True)
    click = Gtk.GestureClick()
    click.connect("pressed", lambda *_: print("click", flush=True))
    keys = Gtk.EventControllerKey()
    keys.connect("key-pressed", lambda _c, value, *_: print("key", value, flush=True))
    window.add_controller(click)
    window.add_controller(keys)
    window.present()
app = Gtk.Application(application_id="org.dotfiles.Fixture", flags=32)
app.connect("activate", activate)
app.run([])
"""


class Input:
    """A virtual pointer and keyboard over the bare Wayland protocol."""
    def __init__(self, size):
        self.size = size
        self.connection = socket.socket(socket.AF_UNIX)
        self.connection.connect(str(Path(os.environ["XDG_RUNTIME_DIR"]) / os.environ["WAYLAND_DISPLAY"]))
        self.send(1, 1, struct.pack("=I", 2))
        self.send(1, 0, struct.pack("=I", 3))
        names = self.globals()
        for identity, interface in [(4, "wl_seat"), (5, "zwlr_virtual_pointer_manager_v1"), (6, "zwp_virtual_keyboard_manager_v1")]:
            text = interface.encode() + b"\0"
            text += b"\0" * (-len(text) % 4)
            self.send(2, 0, struct.pack("=II", names[interface], len(interface) + 1) + text + struct.pack("=II", 1, identity))
        self.send(5, 0, struct.pack("=II", 4, 7))
        self.send(6, 0, struct.pack("=II", 4, 8))
        with tempfile.TemporaryFile() as keymap:
            keymap.write(KEYMAP)
            keymap.flush()
            self.send(8, 0, struct.pack("=II", 1, len(KEYMAP)), [keymap.fileno()])

    def send(self, target, opcode, payload=b"", files=()):
        socket.send_fds(self.connection, [struct.pack("=IHH", target, opcode, len(payload) + 8) + payload], files)

    def globals(self):
        names, pending = {}, b""
        while True:
            pending += self.connection.recv(65536)
            while len(pending) >= 8:
                target, opcode, length = struct.unpack_from("=IHH", pending)
                if len(pending) < length:
                    break
                if target == 3:
                    return names
                if target == 2 and opcode == 0:
                    name, size = struct.unpack_from("=II", pending, 8)
                    names[pending[16:15 + size].decode()] = name
                pending = pending[length:]

    def now(self):
        return time.monotonic_ns() // 1_000_000 & 0xFFFFFFFF

    def click(self, x, y):
        self.send(7, 1, struct.pack("=IIIII", self.now(), int(x), int(y), *self.size))
        self.send(7, 4)
        time.sleep(0.1)
        for state in (1, 0):
            self.send(7, 2, struct.pack("=III", self.now(), 0x110, state))
            self.send(7, 4)
            time.sleep(0.05)

    def key(self, code):
        for state in (1, 0):
            self.send(8, 1, struct.pack("=III", self.now(), code, state))
            time.sleep(0.03)


class Prompt:
    """A request to one of the shell's private sockets."""
    def __init__(self, endpoint, payload):
        self.connection = socket.socket(socket.AF_UNIX)
        self.connection.settimeout(3)
        self.connection.connect(str(Path(os.environ["XDG_RUNTIME_DIR"]) / endpoint))
        self.connection.sendall(json.dumps(payload).encode() + b"\n")
        self.lines = self.connection.makefile()
        assert self.reply() == {"accepted": True}

    def reply(self):
        return json.loads(self.lines.readline())


def main():
    if not os.environ.get("ISOLATED_GUI_SESSION"):
        raise SystemExit("Run through the isolated-gui helper")
    binary = Path(sys.argv[1]).resolve(strict=True)
    directory = Path(tempfile.mkdtemp(prefix="pill-prompts-", dir=Path.home() / ".cache/agent-desktops"))
    print(f"Screenshots and logs: {directory}", flush=True)
    shell_file = str(CONFIG / "shell/shell.qml")
    fixture = directory / "fixture.json"
    fixture.write_text(json.dumps({"notifications": []}))
    entry = directory / "bin/hyprland-dialog"
    entry.parent.mkdir()
    entry.symlink_to(binary)
    env = dict(os.environ, DOTFILES_SHELL_FIXTURE=str(fixture), DOTFILES_DESKTOP_BINARY=str(binary),
               DOTFILES_HYPR_ROOT=str(CONFIG), XDG_STATE_HOME=str(directory / "state"))

    def output(*args):
        return subprocess.run(args, env=env, check=True, capture_output=True, text=True, timeout=5).stdout

    def call(method, *values):
        return output("/usr/bin/quickshell", "ipc", "--path", shell_file, "call", "shell", method, *values)

    def panel():
        return json.loads(call("status"))["panel"]

    def wait(check, label, timeout=8):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            with contextlib.suppress(subprocess.CalledProcessError):
                if check():
                    return
            time.sleep(0.05)
        raise AssertionError(label)

    def expect_panel(name, label):
        wait(lambda: panel() == name, f"{label}: expected panel {name!r}, got {panel()!r}")
        time.sleep(0.4)

    def shot(name):
        output("grim", str(directory / f"{name}.png"))

    with contextlib.ExitStack() as stack:
        def start(name, args):
            log = stack.enter_context((directory / f"{name}.log").open("wb"))
            process = subprocess.Popen(args, env=env, stdin=subprocess.DEVNULL, stdout=log, stderr=log)
            stack.callback(lambda: (process.poll() is None and process.kill(), process.wait()))
            return process

        def received(kind):
            return (directory / "window.log").read_text().splitlines().count(kind)

        output("hyprctl", "eval", "hl.config({ input = { follow_mouse = 2 }, misc = { anr_missed_pings = 1 } })")
        output("hyprctl", "eval", f'hl.env("PATH", "{entry.parent}:" .. os.getenv("PATH"))')
        start("window", ["/usr/bin/python3", "-c", WINDOW])
        wait(lambda: "Chat - with separators" in output("hyprctl", "clients"), "The application window did not open")
        start("shell", ["/usr/bin/quickshell", "--no-color", "--path", shell_file])
        wait(lambda: panel() == "", "The shell did not start", 20)
        monitor = json.loads(output("hyprctl", "monitors", "-j"))[0]
        devices = Input((monitor["width"], monitor["height"]))
        inside = (monitor["width"] // 2, 30)

        def portal():
            runtime = stack.enter_context(tempfile.TemporaryDirectory(prefix="dotfiles-portal-", dir=os.environ["XDG_RUNTIME_DIR"]))
            (Path(runtime) / "request.json").write_text(json.dumps({
                "kind": "access", "app": {"id": "sample", "name": "Sample", "icon": ""}, "title": "Allow microphone access?",
                "subtitle": "", "body": "The application would like to use your microphone.", "choices": []}))
            prompt = Prompt("dotfiles-portal-shell.sock", {"action": "open", "directory": runtime})
            return lambda: (prompt.reply(), json.loads((Path(runtime) / "response.json").read_text())["response"])[1]

        def credentials():
            prompt = Prompt("dotfiles-credentials-shell.sock", {"action": "open", "data": {
                "id": "sample", "kind": "network", "networkType": "wifi", "subtitle": "Sample Wi-Fi", "rememberAllowed": False,
                "fields": [{"key": "password", "label": "Password", "secret": True}]}})
            return lambda: prompt.reply()["response"]

        def dialog():
            process = subprocess.Popen([entry, "--title", "Permission request", "--text", "An application <b>grim</b> is trying to capture your screen.",
                                        "--buttons", "Deny;Allow once"], env=env, stdout=subprocess.PIPE, text=True)
            return lambda: process.communicate(timeout=3)[0].strip()

        for name, open_prompt, cancelled in [("portal", portal, 1), ("credentials", credentials, 1), ("dialog", dialog, "")]:
            answer = open_prompt()
            expect_panel(name, "Opening the prompt")
            shot(name)
            keys, clicks = received(f"key {ord('a')}"), received("click")
            devices.key(KEY_A)
            devices.key(ENTER) if name == "dialog" else None
            time.sleep(0.2)
            assert received(f"key {ord('a')}") == keys, f"{name}: a new prompt did not take the keyboard"
            assert panel() == name, f"{name}: a stray Return answered the prompt"
            devices.click(*OUTSIDE)
            devices.key(KEY_A)
            wait(lambda: received(f"key {ord('a')}") == keys + 1, f"{name}: the clicked application did not get the keyboard")
            devices.click(OUTSIDE[0] + 3, OUTSIDE[1])
            wait(lambda: received("click") > clicks, f"{name}: the open prompt blocks the application")
            assert panel() == name, f"{name}: a click elsewhere dismissed the prompt"
            call("toggle", "power")
            expect_panel("power", f"{name}: covering the prompt")
            devices.click(*OUTSIDE)
            expect_panel(name, f"{name}: returning to the covered prompt")
            devices.key(KEY_A)
            wait(lambda: received(f"key {ord('a')}") == keys + 2, f"{name}: the returning prompt took the keyboard")
            devices.click(*inside)
            devices.key(ESCAPE)
            expect_panel("", f"{name}: Escape")
            assert answer() == cancelled, f"{name}: Escape did not cancel the request"
            print(f"ok {name}", flush=True)

        fixture.write_text(json.dumps({"notifications": [], "auth": True}))
        expect_panel("authentication", "Opening the password prompt")
        devices.click(*OUTSIDE)
        time.sleep(0.3)
        assert panel() == "authentication", "A click elsewhere dismissed the password prompt"
        devices.click(*inside)
        devices.key(ESCAPE)
        expect_panel("", "Cancelling the password prompt")
        fixture.write_text(json.dumps({"notifications": []}))
        print("ok authentication", flush=True)

        frozen = start("frozen", ["/usr/bin/python3", "-c", WINDOW.replace("org.dotfiles.Fixture", "org.telegram.desktop")])
        wait(lambda: '"class": "org.telegram.desktop"' in output("hyprctl", "clients", "-j"), "The second window did not open")
        frozen.send_signal(signal.SIGSTOP)
        expect_panel("dialog", "A frozen application")
        shot("unresponsive")
        frozen.send_signal(signal.SIGCONT)
        expect_panel("", "A recovered application must withdraw its dialog")
        frozen.send_signal(signal.SIGSTOP)
        expect_panel("dialog", "A second freeze")
        devices.click(*inside)
        devices.key(ESCAPE)
        expect_panel("", "Escape waits for the application")
        time.sleep(4)
        assert panel() == "", "The dialog returned although the user chose to wait"
        assert frozen.poll() is None
        frozen.send_signal(signal.SIGCONT)
        time.sleep(2)
        frozen.send_signal(signal.SIGSTOP)
        expect_panel("dialog", "A third freeze")
        devices.click(*inside)
        for code in (15, ENTER):
            devices.key(code)
        wait(lambda: frozen.poll() == -signal.SIGKILL, "Terminate did not stop the application")
        expect_panel("", "Terminating the application")
        print("ok unresponsive application", flush=True)


if __name__ == "__main__":
    main()
