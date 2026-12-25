import fcntl
import json
import os
from pathlib import Path
import re
import secrets
import selectors
import shutil
import signal
import socket
import stat
import struct
import subprocess
import time
from xml.sax.saxutils import escape


ISOLATION_VERSION = 3
PARENT_CONTAINER = "dev"
STRIPPED_ENV = [
    "DISPLAY", "WAYLAND_DISPLAY", "WAYLAND_SOCKET", "XAUTHORITY", "XAUTHLOCALHOSTNAME",
    "DBUS_SESSION_BUS_ADDRESS", "DBUS_STARTER_ADDRESS", "DBUS_STARTER_BUS_TYPE",
    "SESSION_MANAGER", "DESKTOP_STARTUP_ID", "XDG_ACTIVATION_TOKEN", "SWAYSOCK",
    "HYPRLAND_INSTANCE_SIGNATURE", "MIR_SOCKET", "PULSE_SERVER", "PIPEWIRE_REMOTE",
]
PROTECTED_ENV = {
    "TMPDIR", "DISPLAY", "WAYLAND_DISPLAY", "WAYLAND_SOCKET", "XAUTHORITY",
    "DBUS_SESSION_BUS_ADDRESS", "DBUS_STARTER_ADDRESS", "DBUS_STARTER_BUS_TYPE",
    "XDG_RUNTIME_DIR", "HYPRLAND_INSTANCE_SIGNATURE", "ISOLATED_GUI_SESSION",
    "GDK_BACKEND", "QT_QPA_PLATFORM", "SDL_VIDEODRIVER", "SDL_VIDEO_DRIVER",
    "CLUTTER_BACKEND", "GSETTINGS_BACKEND", "GIO_USE_VFS",
}


def binary(name):
    for directory in ["/usr/bin", "/bin", *os.environ.get("PATH", "").split(os.pathsep)]:
        path = Path(directory) / name
        if path.is_file() and os.access(path, os.X_OK) and path.resolve().name != "distrobox-host-exec":
            return str(path)
    raise RuntimeError(f"Missing local executable: {name}")


def host_runtime_dir():
    return Path(f"/run/user/{os.getuid()}")


def identity(pid):
    try:
        fields = Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()
        return {"pid": pid, "start": fields[19], "group": int(fields[2]), "alive": fields[0] != "Z"}
    except (FileNotFoundError, ProcessLookupError):
        return None


def alive(record):
    current = identity(record["pid"])
    return current is not None and current["alive"] and current["start"] == record["start"]


def x11_snapshot():
    paths = list(Path("/tmp/.X11-unix").glob("*")) + list(Path("/tmp").glob(".X*-lock"))
    result = {}
    for path in paths:
        try:
            value = path.lstat()
            result[str(path)] = [value.st_dev, value.st_ino, value.st_mode]
        except FileNotFoundError:
            pass
    return result


def runtime_snapshot():
    base = host_runtime_dir()
    result = {}
    for name in ["doc", "bus"]:
        path = base / name
        try:
            value = path.stat()
            result[str(path)] = [value.st_dev, value.st_ino, value.st_mode]
        except OSError:
            pass
    return result


def namespace():
    return {name: os.readlink(f"/proc/self/ns/{name}") for name in ["pid", "mnt"]}


def owned_directory(path, mode=None, create=False):
    """Reject aliases before chmod or use as a private mount source."""
    if create:
        path.mkdir(parents=True, exist_ok=True, mode=mode or 0o700)
    info = path.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid():
        raise RuntimeError(f"Private directory must be owned by this user and cannot be a symlink: {path}")
    for shared in [Path("/tmp"), Path("/tmp/.X11-unix"), host_runtime_dir()]:
        if shared.exists() and path.samefile(shared):
            raise RuntimeError(f"Private directory aliases the shared desktop filesystem: {path}")
    if mode is not None:
        path.chmod(mode)
    return path


class Session:
    def __init__(self, name):
        if not re.fullmatch(r"[a-z0-9][a-z0-9_-]{0,63}", name):
            raise RuntimeError("Use a short session name containing lowercase letters, numbers, hyphens or underscores")
        self.name = name
        self.path = Path.home() / ".cache" / "agent-desktops" / name
        owned_directory(self.path, mode=0o700, create=True)
        self.state_path = self.path / "state.json"
        self.state = None

    def __enter__(self):
        self.lock = (self.path / "lock").open("a")
        fcntl.flock(self.lock, fcntl.LOCK_EX)
        if self.state_path.exists():
            self.state = json.loads(self.state_path.read_text())
            if self.state["namespace"] != namespace():
                raise RuntimeError("This session belongs to a different container; enter its original container")
            if self.state["boot"] != Path("/proc/sys/kernel/random/boot_id").read_text().strip():
                self.state = None
        return self

    def __exit__(self, *_):
        if self.lock:
            self.lock.close()

    def unlock(self):
        self.lock.close()
        self.lock = None

    def save(self):
        temporary = self.path / "state.new"
        temporary.write_text(json.dumps(self.state, indent=2) + "\n")
        temporary.chmod(0o600)
        temporary.replace(self.state_path)

    def mount_runtime_path(self):
        host_runtime = host_runtime_dir()
        return str(host_runtime) if host_runtime.is_dir() else str(self.path / "runtime")

    def service_environment(self, extra=None):
        env = os.environ.copy()
        for key in STRIPPED_ENV:
            env.pop(key, None)
        env.update({"TMPDIR": "/tmp", "XDG_RUNTIME_DIR": self.mount_runtime_path()})
        if extra:
            env.update(extra)
        return env

    def required_services(self):
        return ["bus", "host_compositor", "wm"] if self.state.get("backend") == "hyprland" else ["display", "bus", "wm"]

    def environment(self, additions=None):
        env = self.service_environment({
            "DBUS_SESSION_BUS_ADDRESS": self.state["bus"],
            "GTK_A11Y": "none", "NO_AT_BRIDGE": "1", "GSETTINGS_BACKEND": "memory", "GIO_USE_VFS": "local",
            "ISOLATED_GUI_SESSION": self.state["token"],
        })
        if self.state.get("backend") == "hyprland":
            env.update({
                "WAYLAND_DISPLAY": self.state["wayland_display"],
                "HYPRLAND_INSTANCE_SIGNATURE": self.state["hyprland_signature"],
                "XDG_SESSION_TYPE": "wayland", "XDG_CURRENT_DESKTOP": "Hyprland", "XDG_SESSION_DESKTOP": "Hyprland",
                "GDK_BACKEND": "wayland", "QT_QPA_PLATFORM": "wayland", "CLUTTER_BACKEND": "wayland",
                "SDL_VIDEODRIVER": "wayland", "SDL_VIDEO_DRIVER": "wayland",
                "MOZ_ENABLE_WAYLAND": "1", "MOZ_DBUS_REMOTE": "0",
            })
        else:
            env.update({
                "DISPLAY": self.state["display"], "XAUTHORITY": self.state["authority"],
                "XDG_SESSION_TYPE": "x11", "XDG_CURRENT_DESKTOP": "Openbox", "XDG_SESSION_DESKTOP": "openbox",
                "GDK_BACKEND": "x11", "QT_QPA_PLATFORM": "xcb", "CLUTTER_BACKEND": "x11",
                "SDL_VIDEODRIVER": "x11", "SDL_VIDEO_DRIVER": "x11", "MOZ_ENABLE_WAYLAND": "0",
            })
        if self.state["render"] == "software":
            env.update({"GSK_RENDERER": "cairo", "LIBGL_ALWAYS_SOFTWARE": "1", "WEBKIT_DISABLE_DMABUF_RENDERER": "1"})
        for value in additions or []:
            key, separator, data = value.partition("=")
            if not separator or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", key) or key in PROTECTED_ENV:
                raise RuntimeError(f"Invalid or isolation-critical environment override: {key}")
            env[key] = data
        return env

    def command(self, command, pass_fds=()):
        if not self.state or self.state.get("isolation_version") != ISOLATION_VERSION:
            raise RuntimeError("Private mount isolation is missing; restart this named session")
        private_tmp = self.private_tmp()
        private_runtime = self.private_runtime()
        args = [binary("bwrap"), "--unshare-user", "--bind", "/", "/", "--dev-bind", "/dev", "/dev", "--bind", str(private_tmp), "/tmp"]
        host_runtime = host_runtime_dir()
        if host_runtime.is_dir():
            args += ["--bind", str(private_runtime), str(host_runtime)]
        if pass_fds:
            raise RuntimeError("Passing extra descriptors through the private mount wrapper is unsupported")
        return [*args, "--", *command]

    def private_tmp(self, create=False):
        owned_directory(self.path)
        private_tmp = owned_directory(self.path / "tmp", mode=0o1777 if create else None, create=create)
        owned_directory(private_tmp / ".X11-unix", mode=0o1777 if create else None, create=create)
        return private_tmp

    def private_runtime(self, create=False):
        owned_directory(self.path)
        return owned_directory(self.path / "runtime", mode=0o700 if create else None, create=create)

    def verify_mount_isolation(self, prefix=()):
        private_tmp = self.private_tmp()
        private_runtime = self.private_runtime()
        mounts = [("/tmp", private_tmp), ("/tmp/.X11-unix", private_tmp / ".X11-unix")]
        host_runtime = host_runtime_dir()
        if host_runtime.is_dir():
            mounts.append((str(host_runtime), private_runtime))
        targets = [target for target, _ in mounts]
        expected = [[source.stat().st_dev, source.stat().st_ino] for _, source in mounts]
        shared = [[Path(target).stat().st_dev, Path(target).stat().st_ino] if Path(target).exists() else None for target in targets]
        probe = '''import json, os, sys
targets, expected, shared, outer_namespace = json.loads(sys.argv[1])
actual = [[os.stat(p).st_dev, os.stat(p).st_ino] for p in targets]
if actual != expected or any(a == s for a, s in zip(actual, shared)):
    raise SystemExit("Private /tmp or runtime directory is not mounted")
if os.readlink("/proc/self/ns/mnt") == outer_namespace:
    raise SystemExit("Mount namespace is shared with the caller")
'''
        try:
            subprocess.run([*prefix, *self.command([binary("python3"), "-c", probe,
                                                    json.dumps([targets, expected, shared, namespace()["mnt"]])])],
                           check=True, capture_output=True, text=True, timeout=10)
        except (OSError, subprocess.SubprocessError) as error:
            detail = (error.stderr if isinstance(error, subprocess.CalledProcessError) else str(error)).strip()
            raise RuntimeError(f"Private filesystem isolation could not be verified; refusing to start display server: {detail}") from error

    def check_host_sockets(self):
        current_x11 = x11_snapshot()
        for path, original in self.state.get("host_x11", {}).items():
            if current_x11.get(path) != original:
                raise RuntimeError(f"Host X11 endpoint changed: {path}; refusing GUI work; restart this private session")
        current_runtime = runtime_snapshot()
        for path, original in self.state.get("host_runtime", {}).items():
            if current_runtime.get(path) != original:
                raise RuntimeError(f"Host runtime endpoint changed: {path}; refusing GUI work; restart this private session")

    def check_abstract_socket(self):
        # Clients may prefer Linux abstract X11 sockets. Our server disables
        # that transport; an occupant here is foreign, so fail before using it.
        probe = socket.socket(socket.AF_UNIX)
        probe.settimeout(0.2)
        try:
            probe.connect("\0/tmp/.X11-unix/X" + self.state["display"][1:])
        except (FileNotFoundError, ConnectionRefusedError):
            return
        finally:
            probe.close()
        raise RuntimeError("A foreign abstract X11 listener occupies this display; refusing GUI work")

    def spawn(self, command, env, log, cwd=None, pass_fds=(), prefix=()):
        executable = shutil.which(command[0], path=env.get("PATH"))
        if executable and Path(executable).resolve().name == "distrobox-host-exec":
            raise RuntimeError("Host-forwarding commands are unsupported; run this backend natively in its environment")
        env = dict(env)
        env["ISOLATED_GUI_SESSION"] = self.state["token"]
        with (self.path / log).open("ab") as output:
            process = subprocess.Popen([*prefix, *self.command(command, pass_fds)], cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                                       stdout=output, stderr=subprocess.STDOUT, start_new_session=True, pass_fds=pass_fds)
        record = identity(process.pid)
        record.update({"command": command, "log": str(self.path / log)})
        return process, record

    def read_line(self, descriptor, process):
        with selectors.DefaultSelector() as selector:
            selector.register(descriptor, selectors.EVENT_READ)
            if not selector.select(8):
                raise RuntimeError("Private display/session bus did not become ready; inspect its log")
            value = os.read(descriptor, 4096).decode().strip()
            if not value or process.poll() is not None:
                raise RuntimeError("Private display/session bus exited during startup; inspect its log")
            return value

    def authority(self, display, cookie):
        values = [b"", display.encode(), b"MIT-MAGIC-COOKIE-1", cookie]
        data = struct.pack("!H", 65535) + b"".join(struct.pack("!H", len(value)) + value for value in values)
        path = Path(self.state["authority"])
        path.write_bytes(data)
        path.chmod(0o600)

    def start_bus(self, runtime):
        config = self.path / "dbus.conf"
        bus_path = str(Path(self.mount_runtime_path()) / "bus")
        config.write_text('<busconfig><type>session</type><listen>unix:path=' + escape(bus_path) + '</listen><auth>EXTERNAL</auth><policy context="default"><allow own="*"/><allow send_destination="*"/><allow receive_sender="*"/></policy></busconfig>\n')
        self.state["bus"] = "unix:path=" + bus_path
        process, record = self.spawn([binary("dbus-daemon"), "--config-file=" + str(config), "--nofork"], self.service_environment(), "dbus.log")
        self.state["services"]["bus"] = record
        self.save()
        for _ in range(100):
            if process.poll() is not None:
                raise RuntimeError("Private D-Bus exited during startup; inspect dbus.log")
            probe = socket.socket(socket.AF_UNIX)
            try:
                probe.connect(str(runtime / "bus"))
                return
            except (FileNotFoundError, ConnectionRefusedError):
                time.sleep(0.05)
            finally:
                probe.close()
        raise RuntimeError("Private D-Bus did not become ready; inspect dbus.log")

    def start_x11(self, size, runtime, private_tmp):
        cookie = secrets.token_bytes(16)
        self.authority("0", cookie)
        # Toolbx can share the host's /tmp and network namespace. Xvfb
        # -displayfd disables locking and probes from display 0; the Unix
        # listener code can unlink an existing socket. Never use it here.
        with (self.path.parent / "display-allocation.lock").open("a") as allocation:
            fcntl.flock(allocation, fcntl.LOCK_EX)
            reserved = set()
            for state_file in self.path.parent.glob("*/state.json"):
                try:
                    other = json.loads(state_file.read_text())
                    if other.get("services", {}).get("display"):
                        reserved.add(other.get("display"))
                except (OSError, ValueError):
                    continue
            for number in range(100, 10000):
                if f":{number}" in reserved:
                    continue
                paths = [Path(f"/tmp/.X{number}-lock"), Path(f"/tmp/.X11-unix/X{number}"), Path(f"/tmp/.X11-unix/X{number}_")]
                paths += [private_tmp / f".X{number}-lock", private_tmp / ".X11-unix" / f"X{number}"]
                if any(os.path.lexists(path) for path in paths):
                    continue
                probe = socket.socket(socket.AF_UNIX)
                try:
                    probe.bind(f"\0/tmp/.X11-unix/X{number}")
                except OSError:
                    continue
                finally:
                    probe.close()
                self.state["display"] = f":{number}"
                self.authority(str(number), cookie)
                process, record = self.spawn([binary("Xvfb"), self.state["display"], "-screen", "0", size + "x24", "-nolisten", "tcp", "-nolisten", "local", "-auth", self.state["authority"]], self.service_environment(), "xvfb.log")
                self.state["services"]["display"] = record
                self.save()
                for _ in range(100):
                    if process.poll() is not None:
                        raise RuntimeError("Private Xvfb exited during startup; inspect xvfb.log")
                    check = subprocess.run(self.command([binary("xdpyinfo"), "-display", self.state["display"]]), env=self.environment(), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=1)
                    if check.returncode == 0:
                        break
                    time.sleep(0.05)
                else:
                    raise RuntimeError("Private Xvfb did not become ready; inspect xvfb.log")
                break
            else:
                raise RuntimeError("No unoccupied high-numbered X display is available")
        self.start_bus(runtime)
        _, record = self.spawn([binary("openbox"), "--sm-disable"], self.environment(), "openbox.log")
        self.state["services"]["wm"] = record
        self.save()

    def parent_container(self, *options):
        return [binary("podman"), "exec", "--user", str(os.getuid()), *options, PARENT_CONTAINER]

    def spawn_parent_compositor(self, size):
        # Podman's client does not forward signals, so record the process it
        # starts: the container shares the host PID namespace.
        pid_path = self.path / "mutter.pid"
        pid_path.unlink(missing_ok=True)
        env = self.service_environment({"DBUS_SESSION_BUS_ADDRESS": self.state["bus"]})
        exposed = ["TMPDIR", "XDG_RUNTIME_DIR", "DBUS_SESSION_BUS_ADDRESS", "ISOLATED_GUI_SESSION"]
        prefix = [*self.parent_container(*(f"--env={name}" for name in exposed)),
                  "/bin/sh", "-c", 'echo $$ > "$0"; exec "$@"', str(pid_path)]
        client, record = self.spawn(["/usr/bin/mutter", "--headless", "--wayland", "--no-x11", "--virtual-monitor", size],
                                    env, "mutter.log", prefix=prefix)
        for _ in range(200):
            if client.poll() is not None:
                raise RuntimeError(f"Private headless mutter did not start in {PARENT_CONTAINER}; inspect mutter.log")
            if pid_path.exists() and (pid := pid_path.read_text().strip()):
                record.update(identity(int(pid)))
                return client, record
            time.sleep(0.05)
        raise RuntimeError("Private headless mutter did not report its PID; inspect mutter.log")

    def start_hyprland(self, size, runtime):
        for entry in list(runtime.glob("wayland-*")):
            entry.unlink(missing_ok=True)
        shutil.rmtree(runtime / "hypr", ignore_errors=True)
        self.verify_mount_isolation(self.parent_container())
        self.start_bus(runtime)
        mutter, record = self.spawn_parent_compositor(size)
        self.state["services"]["host_compositor"] = record
        self.save()
        mutter_socket = None
        for _ in range(200):
            if mutter.poll() is not None:
                raise RuntimeError("Private headless mutter exited during startup; inspect mutter.log")
            mutter_socket = next((p.name for p in sorted(runtime.glob("wayland-*")) if p.is_socket()), None)
            if mutter_socket:
                break
            time.sleep(0.05)
        if not mutter_socket:
            raise RuntimeError("Private headless mutter did not create a Wayland socket; inspect mutter.log")
        hypr_conf = self.path / "hyprland.lua"
        hypr_conf.write_text(
            "hl.config({\n"
            "    autogenerated = false,\n"
            "    ecosystem = { no_update_news = true, no_donation_nag = true },\n"
            "    misc = { disable_hyprland_logo = true, disable_splash_rendering = true },\n"
            "    xwayland = { enabled = false },\n"
            "})\n"
            'hl.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })\n'
        )
        hypr_env = self.service_environment({
            "WAYLAND_DISPLAY": mutter_socket,
            "DBUS_SESSION_BUS_ADDRESS": self.state["bus"],
            "HYPRLAND_NO_SD_NOTIFY": "1",
            "HYPRLAND_NO_SD_VARS": "1",
        })
        hypr, record = self.spawn([binary("Hyprland"), "--config", str(hypr_conf)], hypr_env, "hyprland.log")
        self.state["services"]["wm"] = record
        self.save()
        wl_socket = None
        sig = None
        for _ in range(200):
            if hypr.poll() is not None:
                raise RuntimeError("Private Hyprland exited during startup; inspect hyprland.log")
            wl_socket = next((p.name for p in sorted(runtime.glob("wayland-*")) if p.name != mutter_socket and p.is_socket()), None)
            hypr_dir = runtime / "hypr"
            if hypr_dir.is_dir():
                sig = next((p.name for p in sorted(hypr_dir.iterdir()) if (p / ".socket.sock").is_socket()), None)
            if wl_socket and sig:
                break
            time.sleep(0.05)
        if not wl_socket or not sig:
            raise RuntimeError("Private Hyprland did not become ready; inspect hyprland.log")
        self.state["wayland_display"] = wl_socket
        self.state["hyprland_signature"] = sig
        self.save()

    def start(self, size, render, backend="x11"):
        required_bins = (
            ["bwrap", "dbus-daemon", "podman", "Hyprland", "hyprctl", "grim"]
            if backend == "hyprland"
            else ["bwrap", "Xvfb", "dbus-daemon", "openbox", "xdpyinfo", "xprop", "xdotool", "import"]
        )
        for name in required_bins:
            binary(name)
        if self.state and self.state.get("backend", "x11") == backend and all(alive(self.state["services"].get(name, {"pid": 0, "start": ""})) for name in self.required_services()):
            if self.state.get("isolation_version") != ISOLATION_VERSION:
                raise RuntimeError("Legacy session lacks runtime isolation; stop this named session and restart it")
            if backend == "x11" and int(self.state["display"].removeprefix(":")) < 100:
                raise RuntimeError("Legacy shared-tmp session is unsafe; stop this named session and restart it")
            self.ready()
            return
        if self.state:
            self.stop()
        runtime = self.private_runtime(create=True)
        (runtime / "bus").unlink(missing_ok=True)
        private_tmp = self.private_tmp(create=True)
        self.state = {
            "name": self.name, "backend": backend, "isolation_version": ISOLATION_VERSION,
            "host_x11": x11_snapshot(), "host_runtime": runtime_snapshot(),
            "namespace": namespace(), "boot": Path("/proc/sys/kernel/random/boot_id").read_text().strip(),
            "display": "", "wayland_display": "", "hyprland_signature": "",
            "bus": "", "authority": str(self.path / "Xauthority"), "render": render,
            "size": size, "token": secrets.token_hex(16), "services": {}, "apps": [],
        }
        self.save()
        try:
            self.verify_mount_isolation()
            if backend == "hyprland":
                self.start_hyprland(size, runtime)
            else:
                self.start_x11(size, runtime, private_tmp)
            self.ready()
        except BaseException:
            self.stop()
            raise

    def ready(self):
        if not self.state or not all(alive(self.state["services"].get(name, {"pid": 0, "start": ""})) for name in self.required_services()):
            raise RuntimeError("Private session is stopped or unhealthy; restart it before GUI work")
        if self.state.get("isolation_version") != ISOLATION_VERSION:
            raise RuntimeError("Legacy session lacks runtime isolation; stop this named session and restart it")
        self.check_host_sockets()
        if self.state.get("backend") == "hyprland":
            subprocess.run(self.command([binary("hyprctl"), "version"]), env=self.environment(), check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=5)
            return
        self.check_abstract_socket()
        subprocess.run(self.command([binary("xdpyinfo")]), env=self.environment(), check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, timeout=5)
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            value = subprocess.run(self.command([binary("xprop"), "-root", "_NET_SUPPORTING_WM_CHECK"]), env=self.environment(), capture_output=True, text=True, timeout=2)
            if "window id" in value.stdout:
                return
            time.sleep(0.05)
        raise RuntimeError("Openbox did not initialize on the private display; inspect openbox.log")

    def owns_group(self, record):
        if alive(record):
            return True
        token = ("ISOLATED_GUI_SESSION=" + self.state["token"]).encode()
        for entry in Path("/proc").glob("[0-9]*"):
            current = identity(int(entry.name))
            if current and current["alive"] and current["group"] == record["group"]:
                try:
                    if token in (entry / "environ").read_bytes().split(b"\0"):
                        return True
                except (PermissionError, ProcessLookupError, FileNotFoundError):
                    continue
        return False

    def terminate(self, record):
        if not self.owns_group(record):
            return
        try:
            os.killpg(record["group"], signal.SIGTERM)
            deadline = time.monotonic() + 2
            while time.monotonic() < deadline and self.owns_group(record):
                time.sleep(0.05)
            if self.owns_group(record):
                os.killpg(record["group"], signal.SIGKILL)
        except ProcessLookupError:
            pass

    def stop(self, app=None):
        if not self.state:
            return
        if app is not None:
            records = [record for record in self.state["apps"] if record["pid"] == app]
            if not records:
                raise RuntimeError("That PID was not launched by this session")
        else:
            records = [*reversed(self.state["apps"]), *reversed(list(self.state["services"].values()))]
        for record in records:
            self.terminate(record)
        if app is None:
            self.state["services"] = {}
        self.state["apps"] = [record for record in self.state["apps"] if record not in records]
        self.save()
        self.check_host_sockets()
