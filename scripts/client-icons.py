#!/usr/bin/env python3
"""Finds the most suitable icon for each client and keeps normalized copies in a persistent cache."""

import contextlib
import fcntl
import hashlib
import importlib.util
import json
import math
import os
import re
import subprocess
import sys
import tempfile
import time
from collections import Counter
from pathlib import Path

_spec = importlib.util.spec_from_file_location("desktop_icons", Path(__file__).with_name("desktop-icons.py"))
desktop_icons = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(desktop_icons)

AGENT_LOGO_DIR = Path("/usr/share/omarchy/shell/plugins/agents/assets")

EXACT_SCORE = 1.0
APP_ID_SCORE = 0.95
LAUNCHER_SCORE = 0.90
MINIMUM_SCORE = 0.65
# Share of the highest possible token weight a single word needs to identify an app by itself.
DISTINCTIVE_SHARE = 0.5

ICON_SIZE = 128
# The artwork leaves a transparent margin, or fractional display scales cut its edges.
ARTWORK_SIZE = 112
# Raise this when normalize_icon draws differently, so that cached images are drawn again.
DRAWING_VERSION = 2
WORD_RE = re.compile(r"[^\W_]+")
CAMEL_RE = re.compile(r"(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])")
APP_ID_RE = re.compile(r"[\w-]+(?:\.[\w-]+)+")
# Chromium web apps: <browser>-<host>__<path>-<profile>
WEB_APP_RE = re.compile(r"[^-]+-(?P<host>[^_/]+)__.*-[^-]*")
TITLE_SEPARATOR_RE = re.compile(r"\s+[-–—|·•:]+\s+|:\s+")


def split_words(value):
    """Words of a name, once as written and once also split at camelCase borders."""
    words = WORD_RE.findall(str(value or ""))
    plain = tuple(word.lower() for word in words)
    camel = tuple(part.lower() for word in words for part in CAMEL_RE.split(word) if part)
    return plain, camel


def join_words(value):
    return "".join(split_words(value)[0])


class IconCatalog:
    """Icon names with the rarity of each of their words."""

    def __init__(self, icon_index):
        self.index = icon_index
        if not icon_index._built_at:
            icon_index.rebuild()
        self.names = {}
        self.twins = {}
        for stem, files in icon_index._by_stem.items():
            name = files[0][0].stem
            if stem.endswith("-light") and all(path.parent == AGENT_LOGO_DIR for path, _, _ in files):
                base = files[0][0].with_name(name[: -len("-light")] + files[0][0].suffix)
                if base.is_file():
                    self.twins[str(base)] = str(files[0][0])
                    continue
            self.names[name] = split_words(name)
        self.frequency = Counter()
        for variants in self.names.values():
            self.frequency.update(set(variants[0]) | set(variants[1]))

    def weight(self, word):
        return math.log((len(self.names) + 1) / (self.frequency[word] + 1)) + 0.1

    def is_distinctive(self, words):
        highest = math.log(len(self.names) + 1) + 0.1
        return sum(self.weight(word) for word in set(words)) >= highest * DISTINCTIVE_SHARE

    def similarity(self, wanted, offered):
        """Weighted Dice of two word sets, and whether the rarest wanted word is shared."""
        wanted, offered = set(wanted), set(offered)
        shared = wanted & offered
        if not shared:
            return 0.0, False
        total = sum(map(self.weight, wanted)) + sum(map(self.weight, offered))
        rarest = max(map(self.weight, wanted))
        return 2 * sum(map(self.weight, shared)) / total, max(map(self.weight, shared)) >= rarest


def identifier_words(identifier):
    """Words that name the app, with the part of a dotted app ID that names it alone."""
    web_app = WEB_APP_RE.fullmatch(identifier)
    if web_app:
        labels = web_app.group("host").split(".")
        return split_words(".".join(labels[:-1] or labels)), ""
    last = identifier.rsplit(".", 1)[-1] if APP_ID_RE.fullmatch(identifier) else ""
    return split_words(identifier), last


def score_name(catalog, identifier, name):
    """Returns (score, acceptable) of an icon name for one class."""
    wanted, last = identifier_words(identifier)
    offered = catalog.names[name]
    joined = "".join(offered[0])
    if joined and joined == "".join(wanted[0]):
        return EXACT_SCORE, True
    results = [catalog.similarity(wanted[i], offered[i]) for i in range(2)]
    if last and joined == join_words(last) and catalog.is_distinctive(split_words(last)[0]):
        results.append((APP_ID_SCORE, True))
    score, rarest_shared = max(results)
    return score, rarest_shared and score >= MINIMUM_SCORE


def client_key(client):
    cls = str(client.get("class") or "").strip()
    initial = str(client.get("initialClass") or "").strip()
    return f"{cls}|{initial}" if cls or initial else ""


def client_classes(client):
    values = (str(client.get(field) or "").strip() for field in ("class", "initialClass"))
    return list(dict.fromkeys(value for value in values if value))


def load_launchers(icon_index, app_dirs=None):
    launchers = {}
    dirs = desktop_icons.default_application_dirs() if app_dirs is None else app_dirs
    for base in map(Path, dirs):
        for path in sorted(base.rglob("*.desktop")) if base.is_dir() else ():
            if path.name in launchers:
                continue
            parsed = desktop_icons.parse_desktop_file(path, icon_index=icon_index)
            if parsed:
                launchers[path.name] = parsed
    return list(launchers.values())


def launchers_for(client, launchers):
    classes = {value.casefold() for value in client_classes(client)}
    return [
        launcher for launcher in launchers
        if classes & {value.casefold() for value in launcher["startupWMClasses"]}
        or Path(launcher["desktopId"]).stem.casefold() in classes
    ]


def rank_candidates(client, catalog, launchers=()):
    """All icons sharing a word with the client or offered by its launcher, best first."""
    found = {}

    def offer(name, source, score, acceptable):
        current = found.get(source)
        if source and (current is None or (acceptable, score) > (current["acceptable"], current["score"])):
            found[source] = {"name": name, "source": source, "score": round(score, 4), "acceptable": acceptable}

    classes = client_classes(client)
    for name in catalog.names:
        score, acceptable = max((score_name(catalog, cls, name) for cls in classes), default=(0.0, False),
                                key=lambda result: (result[1], result[0]))
        if score > 0:
            offer(name, catalog.index.resolve(name), score, acceptable)

    own = launchers_for(client, launchers)
    started_by = client.get("launcher")
    for launcher in own + ([started_by] if isinstance(started_by, dict) else []):
        source = str(launcher.get("iconFile") or "")
        if not Path(source).is_file():
            source = catalog.index.resolve(launcher.get("icon"))
        if source:
            offer(Path(source).stem, source, LAUNCHER_SCORE, True)

    # The title of a terminal or browser names what is open in it, not the app.
    shows_content = any({"TerminalEmulator", "WebBrowser"} & set(item["categories"]) for item in own)
    if not shows_content and not any(item["acceptable"] for item in found.values()):
        parts = set()
        for title in (str(client.get("title") or ""), str(client.get("initialTitle") or "")):
            for part in [title, *TITLE_SEPARATOR_RE.split(title)]:
                if catalog.is_distinctive(split_words(part)[0]):
                    parts.add(join_words(part))
        for name, (plain, _) in catalog.names.items():
            if "".join(plain) in parts:
                offer(name, catalog.index.resolve(name), EXACT_SCORE, True)

    return sorted(found.values(), key=lambda item: (
        not item["acceptable"], -item["score"], len(item["name"]), item["name"]))


def search_candidates(query, catalog):
    joined = join_words(query)
    matches = []
    for name, variants in catalog.names.items():
        if joined and joined in "".join(variants[0]):
            score = len(joined) / len("".join(variants[0]))
        else:
            score = max(catalog.similarity(split_words(query)[i], variants[i])[0] for i in range(2))
        if score > 0:
            matches.append({"name": name, "source": catalog.index.resolve(name), "score": round(score, 4)})
    return sorted(matches, key=lambda item: (-item["score"], len(item["name"]), item["name"]))


def normalize_icon(source, target):
    """Trims the icon, scales it to one size and adds a margin, replacing the target atomically."""
    target = Path(target)
    target.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix=target.name + ".", suffix=".tmp", dir=target.parent)
    os.close(fd)
    # Small vector logos have to be drawn large, or scaling them up blurs them.
    size = ["-size", "512x512"] if str(source).lower().endswith(".svg") else []
    try:
        subprocess.run([
            "magick", *size, "-background", "none", str(source),
            "-alpha", "on", "-fuzz", "5%", "-trim", "+repage",
            "-resize", f"{ARTWORK_SIZE}x{ARTWORK_SIZE}", "-gravity", "center", "-background", "none",
            "-extent", f"{ICON_SIZE}x{ICON_SIZE}", "-strip", "PNG32:" + temporary,
        ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        os.replace(temporary, target)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


class IconCache:
    """Automatic icons live in the cache directory, hand-picked ones in the state directory."""

    def __init__(self, cache_dir=None, state_dir=None, background="dark", normalize=normalize_icon):
        cache_home = os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache"
        state_home = os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state"
        self.dirs = {
            "automatic": Path(cache_dir or Path(cache_home) / "omarchy/open-clients"),
            "picked": Path(state_dir or Path(state_home) / "omarchy/open-clients"),
        }
        self.background = background
        self.normalize = normalize
        # Part of the image names. A refresh changes it, so every image is drawn again
        # under a new path, which also makes the taskbar reload it.
        self.revision = ""
        self.entries = {kind: self._read(kind) for kind in self.dirs}

    def _index_path(self, kind):
        return self.dirs[kind] / ("icons.json" if kind == "automatic" else "picked-icons.json")

    def _read(self, kind):
        try:
            icons = json.loads(self._index_path(kind).read_text(encoding="utf-8"))["icons"]
            return {
                key: entry for key, entry in icons.items()
                if isinstance(entry, dict) and isinstance(entry.get("image"), str)
                and isinstance(entry.get("source"), str)
            }
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            return {}

    def _write(self, kind):
        path = self._index_path(kind)
        path.parent.mkdir(parents=True, exist_ok=True)
        fd, temporary = tempfile.mkstemp(prefix=path.name + ".", suffix=".tmp", dir=path.parent)
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                json.dump({"version": 1, "icons": self.entries[kind]}, handle, indent=2, sort_keys=True)
            os.replace(temporary, path)
        finally:
            if os.path.exists(temporary):
                os.unlink(temporary)

    @contextlib.contextmanager
    def locked(self):
        directory = self.dirs["automatic"]
        directory.mkdir(parents=True, exist_ok=True)
        with open(directory / "icons.lock", "w", encoding="utf-8") as handle:
            fcntl.flock(handle, fcntl.LOCK_EX)
            self.entries = {kind: self._read(kind) for kind in self.dirs}
            yield self

    def visible(self):
        """Usable icons by client key; a hand-picked one always wins."""
        merged = {}
        for kind in ("automatic", "picked"):
            for key, entry in self.entries[kind].items():
                if Path(entry["image"]).is_file():
                    merged[key] = {**entry, "kind": kind}
        return merged

    def store(self, key, candidate, kind="automatic", light_twin=""):
        source = candidate["source"]
        entry = {"name": candidate["name"], "source": source, "score": candidate["score"]}
        if light_twin:
            entry.update(lightSource=light_twin, background=self.background)
        self._draw(entry, kind)
        self.entries[kind][key] = entry
        self._write(kind)
        return {**entry, "kind": kind}

    def _draw(self, entry, kind, source=None):
        """Draws the entry's image from its icon, or from another picture of it."""
        if source is None:
            use_light = self.background == "light" and entry.get("lightSource")
            source = entry["lightSource"] if use_light else entry["source"]
        identity = f"{source}\0{os.stat(source).st_mtime_ns}\0{self.revision}\0{DRAWING_VERSION}"
        name = hashlib.sha256(identity.encode()).hexdigest()[:24] + ".png"
        image = self.dirs[kind] / "icons" / name
        if not image.is_file():
            self.normalize(source, image)
        entry.update(image=str(image), drawing=DRAWING_VERSION)

    def replace_automatic(self, entries):
        self.entries["automatic"] = entries
        self._write("automatic")

    def redraw_picks(self, broken):
        """Draws the images of hand picks again when they are missing or listed as broken."""
        for entry in self.entries["picked"].values():
            if Path(entry["image"]).is_file() and entry["image"] not in broken:
                continue
            with contextlib.suppress(OSError, subprocess.CalledProcessError):
                self._draw(entry, "picked")
                self._write("picked")

    def remove_pick(self, key):
        if self.entries["picked"].pop(key, None) is None:
            return False
        self._write("picked")
        return True

    def tidy(self):
        """Draws missing or outdated images, matches logos to the background and removes leftovers."""
        for kind, entries in self.entries.items():
            changed = False
            for key, entry in list(entries.items()):
                other_background = "lightSource" in entry and entry.get("background") != self.background
                outdated = entry.get("drawing") != DRAWING_VERSION
                if Path(entry["image"]).is_file() and not other_background and not outdated:
                    continue
                try:
                    self._draw(entry, kind)
                    if "lightSource" in entry:
                        entry["background"] = self.background
                    changed = True
                except (OSError, subprocess.CalledProcessError):
                    if Path(entry["image"]).is_file():
                        if outdated:
                            # The icon itself is gone, but its cached picture is enough.
                            with contextlib.suppress(OSError, subprocess.CalledProcessError):
                                self._draw(entry, kind, source=entry["image"])
                                changed = True
                    elif kind == "automatic":
                        del entries[key]
                        changed = True
            if changed:
                self._write(kind)
            used = {entry["image"] for entry in entries.values()}
            images = self.dirs[kind] / "icons"
            for path in images.iterdir() if images.is_dir() else ():
                if str(path) not in used and path.suffix in (".png", ".tmp"):
                    path.unlink(missing_ok=True)


def store_best_icon(client, key, cache, catalog, launchers):
    """Caches the best usable icon; raises when there are matches but none can be drawn."""
    error = None
    for candidate in rank_candidates(client, catalog, launchers):
        if not candidate["acceptable"]:
            break
        try:
            return cache.store(key, candidate, light_twin=catalog.twins.get(candidate["source"], ""))
        except (OSError, subprocess.CalledProcessError) as failure:
            error = failure
    if error:
        raise error
    return None


def find_icons(clients, cache, make_catalog, get_launchers):
    """Finds and caches icons for the clients that have none; returns the icons by client key."""
    result = {}
    catalog = launchers = None
    for client in clients:
        key = client_key(client)
        if not key:
            continue
        known = cache.visible().get(key)
        if known:
            result[key] = known
            continue
        if catalog is None:
            catalog = make_catalog()
            launchers = get_launchers(catalog.index)
        with contextlib.suppress(OSError, subprocess.CalledProcessError):
            entry = store_best_icon(client, key, cache, catalog, launchers)
            if entry:
                result[key] = entry
    return result


def refresh_icons(clients, cache, make_catalog, get_launchers, broken=()):
    """Forgets the automatic icons and finds those of the clients again; returns all icons.

    An old icon is kept only when its replacement cannot be drawn. Old images stay on
    disk until the next load, because the taskbar shows them until this is done.
    """
    catalog = make_catalog()
    launchers = get_launchers(catalog.index)
    previous = cache.entries["automatic"]
    kept = {}
    cache.revision = str(time.time_ns())
    cache.redraw_picks(broken)
    cache.replace_automatic({})
    for client in clients:
        key = client_key(client)
        if not key or key in cache.visible():
            continue
        try:
            store_best_icon(client, key, cache, catalog, launchers)
        except (OSError, subprocess.CalledProcessError):
            if key in previous:
                kept[key] = previous[key]
    if kept:
        cache.replace_automatic({**kept, **cache.entries["automatic"]})
    return cache.visible()


def default_catalog():
    return IconCatalog(desktop_icons.IconIndex(desktop_icons.default_icon_dirs() + [AGENT_LOGO_DIR]))


def print_json(value):
    print(json.dumps(value, separators=(",", ":")))
    return 0


def main(argv=None):
    """Usage: client-icons.py COMMAND [JSON]; every command prints JSON."""
    args = sys.argv[1:] if argv is None else list(argv)
    try:
        request = json.loads(args[1]) if len(args) > 1 else {}
    except ValueError:
        request = None
    if not args or not isinstance(request, dict):
        return 2
    command = args[0]

    if command == "candidates":
        catalog = default_catalog()
        query = str(request.get("query") or "")
        ranked = (search_candidates(query, catalog) if query
                  else rank_candidates(request, catalog, load_launchers(catalog.index)))
        return print_json({"candidates": ranked[: int(request.get("limit") or 60)]})

    cache = IconCache(background="light" if request.get("background") == "light" else "dark")
    with cache.locked():
        if command == "load":
            cache.tidy()
            return print_json({"icons": cache.visible()})
        if command == "find":
            return print_json({"icons": find_icons(
                request.get("clients") or [], cache, default_catalog, load_launchers)})
        if command == "refresh":
            return print_json({"icons": refresh_icons(
                request.get("clients") or [], cache, default_catalog, load_launchers,
                request.get("broken") or [])})
        key = client_key(request)
        if command == "unpick" and key:
            cache.remove_pick(key)
            return print_json({"icons": cache.visible()})
        if command == "pick" and key:
            catalog = default_catalog()
            source = catalog.index.resolve(request.get("icon"))
            if not source:
                return 1
            try:
                entry = cache.store(key, {"name": Path(source).stem, "source": source, "score": EXACT_SCORE},
                                    kind="picked", light_twin=catalog.twins.get(source, ""))
            except (OSError, subprocess.CalledProcessError):
                return 1
            return print_json({"icons": {key: entry}})
    return 2


if __name__ == "__main__":
    sys.exit(main())
