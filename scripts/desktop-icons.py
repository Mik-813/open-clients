#!/usr/bin/env python3
"""Desktop-entry icon resolver, launch watcher, and /proc PID prober for mik.open-clients."""

import json
import os
import re
import shlex
import signal
import subprocess
import sys
import time
from pathlib import Path
from urllib.parse import unquote

ICON_EXTENSIONS = (".svg", ".png", ".webp", ".xpm")
SKIP_ICON_CONTEXTS = {"actions", "animations", "cursors", "emotes", "intl", "panel", "status"}
PRIMARY_ICON_CONTEXTS = {"apps", "devices"}
SECONDARY_ICON_CONTEXTS = {"places", "categories", "mimetypes"}

GENERIC_EXEC_BINS = {
    "sh", "bash", "dash", "zsh", "fish", "env",
    "python", "python3", "node", "nodejs", "java", "electron",
    "uwsm", "uwsm-app", "gtk-launch", "gio", "xdg-open", "xdg-terminal-exec",
    "flatpak", "snap",
    "omarchy-launch-webapp", "omarchy-launch-tui",
    "omarchy-launch-or-focus", "omarchy-launch-or-focus-webapp",
    "omarchy-agent",
}

TERMINAL_BINS = {
    "foot", "footclient", "alacritty", "kitty", "ghostty",
    "wezterm", "wezterm-gui", "konsole", "gnome-terminal",
    "gnome-terminal-server", "xfce4-terminal", "xterm", "urxvt",
    "st", "tilix", "terminator", "xdg-terminal-exec",
}

SHELL_COMMS = {
    "bash", "zsh", "fish", "sh", "dash", "ksh", "csh", "tcsh",
    "nu", "elvish", "xonsh", "tmux", "tmux: server", "screen",
}

TERMINAL_COMMS = {
    "foot", "footclient", "alacritty", "kitty", "ghostty",
    "wezterm", "wezterm-gui", "konsole", "gnome-terminal",
    "gnome-terminal-server", "xfce4-terminal", "xterm", "urxvt",
    "st", "tilix", "terminator",
}

SIZE_RE = re.compile(r"(?<!\d)(\d{2,4})x\d{2,4}(?:@(\d+))?")


def dedupe_paths(paths):
    seen = set()
    result = []
    for raw in paths:
        p = Path(raw).expanduser()
        key = str(p)
        if key not in seen:
            seen.add(key)
            result.append(p)
    return result


def default_application_dirs():
    xdg_data_home = os.environ.get("XDG_DATA_HOME") or str(Path.home() / ".local/share")
    xdg_data_dirs = os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share"
    dirs = [Path(xdg_data_home) / "applications"]
    for entry in xdg_data_dirs.split(":"):
        entry = entry.strip()
        if entry:
            dirs.append(Path(entry) / "applications")
    return dedupe_paths(dirs)


def default_icon_dirs():
    xdg_data_home = os.environ.get("XDG_DATA_HOME") or str(Path.home() / ".local/share")
    xdg_data_dirs = os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share"
    dirs = [Path(xdg_data_home) / "icons", Path.home() / ".icons"]
    for entry in xdg_data_dirs.split(":"):
        entry = entry.strip()
        if entry:
            dirs.append(Path(entry) / "icons")
    dirs.append(Path("/usr/share/pixmaps"))
    return dedupe_paths(dirs)


def strip_desktop_action(ref):
    value = str(ref or "").strip()
    lower = value.lower()
    marker = ".desktop:"
    idx = lower.find(marker)
    if idx >= 0:
        return value[: idx + len(".desktop")]
    return value


def resolve_desktop_path(ref, app_dirs=None):
    cleaned = strip_desktop_action(ref)
    if not cleaned:
        return None
    if cleaned.startswith("file://"):
        cleaned = unquote(cleaned[7:])

    candidate_path = Path(cleaned).expanduser()
    if cleaned.startswith("/") or cleaned.startswith("~") or cleaned.startswith("./") or cleaned.startswith("../"):
        return candidate_path if candidate_path.is_file() else None

    if not cleaned.lower().endswith(".desktop"):
        cleaned += ".desktop"

    search_dirs = default_application_dirs() if app_dirs is None else [Path(d) for d in app_dirs]
    for base in search_dirs:
        direct = base / cleaned
        if direct.is_file():
            return direct

    # XDG Desktop Entry IDs replace subdirectory '/' with '-'
    if "-" in cleaned and "/" not in cleaned:
        parts = cleaned.split("-")
        for split_idx in range(1, len(parts)):
            rel = Path(*parts[:split_idx]) / "-".join(parts[split_idx:])
            for base in search_dirs:
                nested = base / rel
                if nested.is_file():
                    return nested

    return None


class IconIndex:
    """Context-limited XDG icon file index preferring apps/devices over actions."""

    def __init__(self, search_dirs=None, ttl_seconds=30.0):
        self.search_dirs = default_icon_dirs() if search_dirs is None else [Path(d) for d in search_dirs]
        self.ttl_seconds = ttl_seconds
        self._by_stem = {}
        self._built_at = 0.0

    def _context_tier(self, rel_parts, root_name):
        lower_parts = [p.lower() for p in rel_parts[:-1]]
        if not lower_parts:
            return 3
        if root_name == "pixmaps":
            return 3
        for part in lower_parts:
            if part in SKIP_ICON_CONTEXTS:
                return 0
        for part in lower_parts:
            if part in PRIMARY_ICON_CONTEXTS:
                return 3
        for part in lower_parts:
            if part in SECONDARY_ICON_CONTEXTS:
                return 2
        return 1

    def _score(self, path, dir_priority, context_tier, exact_name_bonus=0):
        stem_lower = path.stem.lower()
        non_symbolic = 0 if stem_lower.endswith("-symbolic") else 1
        is_svg = 1 if path.suffix.lower() == ".svg" else 0
        sizes = [int(size) * int(scale or 1) for size, scale in SIZE_RE.findall(str(path))]
        max_size = max(sizes) if sizes else 0
        # Context tier and non-symbolic first, then user dir over system dir, then svg/size.
        return (context_tier, non_symbolic, dir_priority, exact_name_bonus, is_svg, max_size, str(path))

    def rebuild(self):
        by_stem = {}
        total_dirs = len(self.search_dirs)
        for idx, base in enumerate(self.search_dirs):
            if not base.is_dir():
                continue
            dir_priority = total_dirs - idx
            root_name = base.name.lower()
            for dirpath, dirnames, filenames in os.walk(base, followlinks=True):
                # Prune irrelevant icon contexts early for speed.
                dirnames[:] = [d for d in dirnames if d.lower() not in SKIP_ICON_CONTEXTS]
                cur = Path(dirpath)
                try:
                    rel_dir = cur.relative_to(base)
                except ValueError:
                    rel_dir = Path()
                rel_dir_parts = rel_dir.parts
                for filename in filenames:
                    ext = os.path.splitext(filename)[1].lower()
                    if ext not in ICON_EXTENSIONS:
                        continue
                    rel_parts = rel_dir_parts + (filename,)
                    tier = self._context_tier(rel_parts, root_name)
                    if tier <= 0:
                        continue
                    full_path = cur / filename
                    stem_key = full_path.stem.casefold()
                    by_stem.setdefault(stem_key, []).append((full_path, dir_priority, tier))
        self._by_stem = by_stem
        self._built_at = time.monotonic()

    def resolve(self, icon_name):
        value = str(icon_name or "").strip()
        if not value:
            return ""
        if value.startswith("file://"):
            value = unquote(value[7:])
        if value.startswith("/") or value.startswith("~"):
            direct = Path(value).expanduser()
            return str(direct) if direct.is_file() else ""

        now = time.monotonic()
        if not self._built_at or (now - self._built_at) > self.ttl_seconds:
            self.rebuild()

        stem = Path(value).stem if Path(value).suffix.lower() in ICON_EXTENSIONS else value
        stem_key = stem.casefold()
        candidates = self._by_stem.get(stem_key)
        if not candidates and (now - self._built_at) > 2.0:
            self.rebuild()
            candidates = self._by_stem.get(stem_key)
        if not candidates:
            return ""

        best_path = None
        best_score = None
        for path, dir_priority, tier in candidates:
            exact_bonus = 1 if (path.name == value or path.stem == stem) else 0
            score = self._score(path, dir_priority, tier, exact_bonus)
            if best_score is None or score > best_score:
                best_score = score
                best_path = path
        return str(best_path) if best_path else ""


def resolve_icon_file(icon_name, icon_dirs=None, icon_index=None):
    value = str(icon_name or "").strip()
    if not value:
        return ""
    if value.startswith("file://"):
        value = unquote(value[7:])
    if value.startswith("/") or value.startswith("~"):
        direct = Path(value).expanduser()
        return str(direct) if direct.is_file() else ""
    idx = icon_index if icon_index is not None else IconIndex(search_dirs=icon_dirs)
    return idx.resolve(value)


def split_cmd(text):
    try:
        return shlex.split(text)
    except ValueError:
        return str(text or "").split()


def extract_flag_value(tokens, flag_names):
    for i, tok in enumerate(tokens):
        for flag in flag_names:
            prefix = flag + "="
            if tok.startswith(prefix):
                val = tok[len(prefix):].strip()
                if val and not val.startswith("%"):
                    return val
            elif tok == flag and i + 1 < len(tokens):
                val = tokens[i + 1].strip()
                if val and not val.startswith("%"):
                    return val
    return ""


def parse_exec_hints(exec_line):
    tokens = split_cmd(exec_line)
    if not tokens:
        return "", ""

    app_id = extract_flag_value(tokens, ("--app-id", "--class", "--name"))

    # Find first real command token (skip env and KEY=VALUE assignments).
    idx = 0
    while idx < len(tokens):
        tok = tokens[idx]
        base = os.path.basename(tok)
        if base == "env":
            idx += 1
            continue
        if "=" in tok and not tok.startswith("-") and not tok.startswith("/"):
            idx += 1
            continue
        break

    if idx >= len(tokens):
        return app_id, ""

    first = os.path.basename(tokens[idx])

    # Handle `flatpak run [opts] <app.id>`
    if first == "flatpak" and idx + 1 < len(tokens) and tokens[idx + 1] == "run":
        for tok in tokens[idx + 2:]:
            if not tok.startswith("-") and not tok.startswith("%"):
                if not app_id:
                    app_id = tok
                break
        return app_id, ""

    # Unwrap `uwsm app -- <cmd>` or `uwsm-app -- <cmd>`
    if first in ("uwsm", "uwsm-app"):
        sub_idx = idx + 1
        while sub_idx < len(tokens) and tokens[sub_idx] != "--":
            sub_idx += 1
        if sub_idx + 1 < len(tokens):
            first = os.path.basename(tokens[sub_idx + 1])

    exec_bin = "" if first.lower() in GENERIC_EXEC_BINS or first.startswith("%") else first
    return app_id, exec_bin


def parse_desktop_file(path, icon_dirs=None, icon_index=None):
    desktop_path = Path(path)
    if not desktop_path.is_file():
        return None

    in_entry = False
    entry_type = ""
    name = ""
    icon = ""
    exec_line = ""
    terminal = False
    categories = []
    startup_wm_classes = []

    try:
        raw = desktop_path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None

    for raw_line in raw.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("[") and line.endswith("]"):
            if in_entry:
                break
            in_entry = (line == "[Desktop Entry]")
            continue
        if not in_entry or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        value = value.strip()
        if key == "Type":
            entry_type = value
        elif key == "Name" and not name:
            name = value
        elif key == "Icon":
            icon = value
        elif key == "Exec":
            exec_line = value
        elif key == "Terminal":
            terminal = value.lower() in ("true", "1", "yes")
        elif key == "Categories":
            categories = [c.strip() for c in value.split(";") if c.strip()]
        elif key == "StartupWMClass" and value:
            if value not in startup_wm_classes:
                startup_wm_classes.append(value)

    if entry_type and entry_type != "Application":
        return None
    if not icon:
        return None

    app_id, exec_bin = parse_exec_hints(exec_line)
    icon_file = resolve_icon_file(icon, icon_dirs=icon_dirs, icon_index=icon_index)

    return {
        "desktopId": desktop_path.name,
        "desktopPath": str(desktop_path),
        "name": name,
        "icon": icon,
        "iconFile": icon_file,
        "startupWMClass": startup_wm_classes[0] if startup_wm_classes else "",
        "startupWMClasses": startup_wm_classes,
        "appId": app_id,
        "execBin": exec_bin,
        "terminal": terminal,
        "categories": categories,
    }


def _extract_command_from_daemon_tokens(tokens):
    if not tokens:
        return []
    if "--" in tokens:
        dash = tokens.index("--")
        return tokens[dash + 1:]
    # Fallback without `--`: skip leading `app` and short/long options.
    idx = 0
    if tokens[0] in ("app", "app-slice", "uwsm-app"):
        idx = 1
    while idx < len(tokens) and tokens[idx].startswith("-"):
        flag = tokens[idx]
        idx += 1
        if flag in ("-p", "-s", "-t", "-d", "-a", "--property", "--slice", "--unit-type", "--app-name") and idx < len(tokens):
            idx += 1
    return tokens[idx:]


def _resolve_tui_desktop_for_app_id(app_id, cmd, app_dirs=None, icon_dirs=None, icon_index=None):
    # Direct candidates from app_id: e.g. org.omarchy.cliamp -> cliamp.desktop
    candidates = [app_id]
    if app_id.startswith("org.omarchy."):
        slug = app_id[len("org.omarchy."):]
        if slug:
            candidates.extend([slug, f"omarchy-{slug}", f"omarchy-agent-{slug}"])

    for cand in candidates:
        path = resolve_desktop_path(cand, app_dirs=app_dirs)
        if path:
            parsed = parse_desktop_file(path, icon_dirs=icon_dirs, icon_index=icon_index)
            if parsed:
                parsed["appId"] = app_id
                return parsed

    # If a unique .desktop file declares this exact --app-id (or matches -e command), use it.
    exec_target = ""
    if "-e" in cmd:
        e_idx = cmd.index("-e")
        if e_idx + 1 < len(cmd):
            exec_target = os.path.basename(cmd[e_idx + 1])

    search_dirs = default_application_dirs() if app_dirs is None else [Path(d) for d in app_dirs]
    matches = []
    seen_ids = set()
    for base in search_dirs:
        if not base.is_dir():
            continue
        for entry_path in sorted(base.glob("*.desktop")):
            if entry_path.name in seen_ids:
                continue
            seen_ids.add(entry_path.name)
            parsed = parse_desktop_file(entry_path, icon_dirs=icon_dirs, icon_index=icon_index)
            if not parsed:
                continue
            if parsed["appId"].lower() == app_id.lower():
                matches.append(parsed)

    if len(matches) == 1:
        matches[0]["appId"] = app_id
        return matches[0]
    if len(matches) > 1 and exec_target:
        narrowed = [
            m for m in matches
            if m["execBin"].lower() == exec_target.lower()
            or Path(m["desktopId"]).stem.lower() == exec_target.lower()
        ]
        if len(narrowed) == 1:
            narrowed[0]["appId"] = app_id
            return narrowed[0]
    return None


def parse_daemon_line(line, app_dirs=None, icon_dirs=None, icon_index=None):
    text = str(line or "")
    marker = "received:"
    idx = text.find(marker)
    if idx < 0:
        return None
    payload = text[idx + len(marker):].strip()
    if not payload:
        return None

    tokens = split_cmd(payload)
    cmd = _extract_command_from_daemon_tokens(tokens)
    if not cmd:
        return None

    first = os.path.basename(cmd[0])

    # 1. gtk-launch [--] <desktop-id-or-path>
    if first == "gtk-launch":
        ref = ""
        rest = cmd[1:]
        i = 0
        while i < len(rest):
            tok = rest[i]
            if tok == "--":
                if i + 1 < len(rest):
                    ref = rest[i + 1]
                break
            if tok.startswith("-"):
                i += 1
                continue
            ref = tok
            break
        path = resolve_desktop_path(ref, app_dirs=app_dirs)
        if not path:
            return None
        parsed = parse_desktop_file(path, icon_dirs=icon_dirs, icon_index=icon_index)
        if parsed:
            parsed["source"] = "daemon"
        return parsed

    # 2. gio launch <path.desktop>
    if first == "gio" and len(cmd) >= 3 and cmd[1] == "launch":
        path = resolve_desktop_path(cmd[2], app_dirs=app_dirs)
        if not path:
            return None
        parsed = parse_desktop_file(path, icon_dirs=icon_dirs, icon_index=icon_index)
        if parsed:
            parsed["source"] = "daemon"
        return parsed

    # 3. Direct .desktop argument (e.g. `uwsm app -- Discord.desktop[:action]`)
    stripped_first = strip_desktop_action(cmd[0])
    if stripped_first.lower().endswith(".desktop"):
        path = resolve_desktop_path(cmd[0], app_dirs=app_dirs)
        if not path:
            return None
        parsed = parse_desktop_file(path, icon_dirs=icon_dirs, icon_index=icon_index)
        if parsed:
            parsed["source"] = "daemon"
        return parsed

    # 4. Terminal TUI launch with explicit --app-id / --class (e.g. omarchy-launch-tui)
    if first.lower() in TERMINAL_BINS:
        app_id = extract_flag_value(cmd[1:], ("--app-id", "--class"))
        if app_id:
            parsed = _resolve_tui_desktop_for_app_id(
                app_id, cmd, app_dirs=app_dirs, icon_dirs=icon_dirs, icon_index=icon_index
            )
            if parsed:
                parsed["source"] = "daemon"
            return parsed

    return None


def _read_proc_stat(pid, proc_root="/proc"):
    stat_path = Path(proc_root) / str(pid) / "stat"
    try:
        raw = stat_path.read_text(encoding="utf-8", errors="replace").strip()
    except OSError:
        return None, None
    l_idx = raw.find("(")
    r_idx = raw.rfind(")")
    if l_idx < 0 or r_idx < 0 or r_idx <= l_idx:
        return None, None
    comm = raw[l_idx + 1 : r_idx]
    rest = raw[r_idx + 2 :].split()
    if len(rest) < 2:
        return comm, None
    try:
        ppid = int(rest[1])
    except ValueError:
        ppid = None
    return comm, ppid


def _read_proc_environ(pid, proc_root="/proc"):
    env_path = Path(proc_root) / str(pid) / "environ"
    try:
        raw = env_path.read_bytes()
    except OSError:
        return {}
    result = {}
    for entry in raw.split(b"\0"):
        if b"=" not in entry:
            continue
        k, v = entry.split(b"=", 1)
        if k in (b"GIO_LAUNCHED_DESKTOP_FILE", b"GIO_LAUNCHED_DESKTOP_FILE_PID", b"BAMF_DESKTOP_FILE_HINT"):
            result[k.decode("utf-8", errors="replace")] = v.decode("utf-8", errors="replace")
    return result


def probe_pid(pid, proc_root="/proc", app_dirs=None, icon_dirs=None, icon_index=None):
    try:
        pid = int(pid)
    except (TypeError, ValueError):
        return None
    if pid <= 0:
        return None

    env = _read_proc_environ(pid, proc_root=proc_root)
    desktop_ref = env.get("GIO_LAUNCHED_DESKTOP_FILE") or env.get("BAMF_DESKTOP_FILE_HINT") or ""
    if not desktop_ref:
        return None

    used_gio = bool(env.get("GIO_LAUNCHED_DESKTOP_FILE"))
    launcher_pid = None
    if used_gio and env.get("GIO_LAUNCHED_DESKTOP_FILE_PID"):
        try:
            launcher_pid = int(env["GIO_LAUNCHED_DESKTOP_FILE_PID"])
        except ValueError:
            launcher_pid = None

    desktop_path = resolve_desktop_path(desktop_ref, app_dirs=app_dirs)
    if not desktop_path:
        return None
    parsed = parse_desktop_file(desktop_path, icon_dirs=icon_dirs, icon_index=icon_index)
    if not parsed:
        return None

    pid_comm, ppid = _read_proc_stat(pid, proc_root=proc_root)
    direct_pid = (launcher_pid == pid) if launcher_pid is not None else (not used_gio)

    launcher_alive = False
    launcher_comm = None
    if launcher_pid is not None:
        launcher_comm, _ = _read_proc_stat(launcher_pid, proc_root=proc_root)
        launcher_alive = launcher_comm is not None

    launcher_same_comm = bool(
        launcher_comm and pid_comm and launcher_comm.lower() == pid_comm.lower()
    )

    inherited_via_shell_or_terminal = False
    if not direct_pid:
        cur = ppid
        visited = {pid}
        steps = 0
        while cur and cur > 1 and cur not in visited and steps < 64:
            visited.add(cur)
            steps += 1
            comm, next_ppid = _read_proc_stat(cur, proc_root=proc_root)
            if comm is None:
                break
            comm_lower = comm.lower()
            if comm_lower in SHELL_COMMS or comm_lower in TERMINAL_COMMS:
                inherited_via_shell_or_terminal = True
                break
            if launcher_pid is not None and cur == launcher_pid:
                break
            cur = next_ppid

    result = dict(parsed)
    result.update({
        "pid": pid,
        "source": "proc",
        "directPid": direct_pid,
        "launcherPid": launcher_pid,
        "launcherAlive": launcher_alive,
        "launcherSameComm": launcher_same_comm,
        "inheritedViaShellOrTerminal": inherited_via_shell_or_terminal,
    })
    return result


def cmd_watch():
    icon_index = IconIndex()
    proc = subprocess.Popen(
        ["journalctl", "--user", "-u", "wayland-wm-app-daemon.service", "-f", "-n", "0", "-o", "cat"],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
        bufsize=1,
    )

    def handle_stop(_signum, _frame):
        if proc.poll() is None:
            proc.terminate()
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, handle_stop)
    signal.signal(signal.SIGINT, handle_stop)

    try:
        assert proc.stdout is not None
        for line in proc.stdout:
            event = parse_daemon_line(line, icon_index=icon_index)
            if not event:
                continue
            event["timestamp"] = int(time.time() * 1000)
            print(json.dumps(event, separators=(",", ":")), flush=True)
    finally:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                proc.kill()
    return 0


def cmd_probe_pids(args):
    icon_index = IconIndex()
    results = {}
    seen = set()
    for raw_pid in args:
        try:
            pid = int(raw_pid)
        except ValueError:
            continue
        if pid <= 0 or pid in seen:
            continue
        seen.add(pid)
        info = probe_pid(pid, icon_index=icon_index)
        if info:
            results[str(pid)] = info
    print(json.dumps(results, separators=(",", ":")))
    return 0


def cmd_resolve_desktop(args):
    if not args:
        print("{}")
        return 2
    path = resolve_desktop_path(args[0])
    if not path:
        print("{}")
        return 1
    parsed = parse_desktop_file(path)
    if not parsed:
        print("{}")
        return 1
    parsed["source"] = "ipc"
    parsed["timestamp"] = int(time.time() * 1000)
    print(json.dumps(parsed, separators=(",", ":")))
    return 0


def cmd_resolve_icon(args):
    if not args:
        print("{}")
        return 2
    icon_name = str(args[0] or "").strip()
    if not icon_name:
        print("{}")
        return 2
    resolved = IconIndex().resolve(icon_name)
    print(json.dumps({"icon": icon_name, "iconFile": resolved}, separators=(",", ":")))
    return 0


def main(argv=None):
    args = sys.argv[1:] if argv is None else list(argv)
    if not args:
        return 2
    subcmd = args[0]
    if subcmd == "watch":
        return cmd_watch()
    if subcmd == "probe-pids":
        return cmd_probe_pids(args[1:])
    if subcmd == "resolve-desktop":
        return cmd_resolve_desktop(args[1:])
    if subcmd == "resolve-icon":
        return cmd_resolve_icon(args[1:])
    return 2


if __name__ == "__main__":
    sys.exit(main())
