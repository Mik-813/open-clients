#!/usr/bin/env python3
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import unquote

ICON_ROOTS = [
    Path.home() / ".local/share/icons",
    Path("/usr/local/share/icons"),
    Path("/usr/share/icons"),
    Path("/usr/share/pixmaps"),
]

def resolve_source(value):
    if value.startswith("image://icon/"):
        value = unquote(value[len("image://icon/"):])
    elif value.startswith("file://"):
        value = unquote(value[len("file://"):])

    direct = Path(value).expanduser()
    if direct.is_file():
        return direct

    name = direct.name
    if not name or not re.fullmatch(r"[A-Za-z0-9_.+-]+", name):
        return None
    stem = Path(name).stem.casefold()
    found = []
    for root in ICON_ROOTS:
        if not root.exists():
            continue
        for directory, _, files in os.walk(root):
            for filename in files:
                path = Path(directory) / filename
                if path.stem.casefold() == stem and path.suffix.lower() in (".svg", ".png", ".xpm", ".webp"):
                    found.append(path)

    def score(path):
        sizes = [int(value) for value in re.findall(r"(?<!\d)(\d{2,4})x\d{2,4}", str(path))]
        vector = path.suffix.lower() == ".svg"
        return (1 if vector else 0, max(sizes or [0]), str(path))

    return max(found, key=score) if found else None


def main():
    if len(sys.argv) != 3:
        return 2
    source_value, cache_value = sys.argv[1:]
    source = resolve_source(source_value)
    if source is None:
        return 1

    cache = Path(cache_value)
    cache.parent.mkdir(parents=True, exist_ok=True)
    if not cache.is_file() or source.stat().st_mtime_ns > cache.stat().st_mtime_ns:
        fd, temporary = tempfile.mkstemp(prefix=cache.name + ".", suffix=".tmp", dir=cache.parent)
        os.close(fd)
        try:
            subprocess.run([
                "magick", str(source),
                "-background", "none", "-alpha", "on", "-fuzz", "5%", "-trim", "+repage",
                "-resize", "128x128", "-gravity", "center", "-background", "none",
                "-extent", "128x128", "-strip", "PNG32:" + temporary,
            ], check=True)
            os.replace(temporary, cache)
        finally:
            if os.path.exists(temporary):
                os.unlink(temporary)

    print(cache)
    return 0

if __name__ == "__main__":
    sys.exit(main())
