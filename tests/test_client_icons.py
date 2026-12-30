import importlib.util
import json
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPT_PATH = Path(__file__).resolve().parent.parent / "scripts" / "client-icons.py"
SPEC = importlib.util.spec_from_file_location("client_icons", SCRIPT_PATH)
client_icons = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(client_icons)

AGENT_LOGOS = ["claude", "codex", "codex-light", "copilot", "opencode", "agy"]
ICON_NAMES = [
    "omarchy-agent-claude", "omarchy-agent-codex", "omarchy-agent-copilot", "omarchy-agent-opencode",
    "omarchy-agent-agy", "omarchy-agent-pi", "omarchy-agent-omp", "omarchy-spotify",
    "google-gemini", "google-maps", "google-chrome", "chatgpt", "whatsapp", "basecamp", "github", "foot",
    "preferences-git", "preferences-desktop", "org.gnome.Papers", "org.gnome.DiskUtility",
    "org.gnome.Calculator", "com.github.xournalpp.xournalpp", "org.telegram.desktop",
    "application-x-executable", "utilities-terminal", "google-photos", "youtube", "zed", "discord",
] + [f"filler{letter}{digit}" for letter in "abcdefghij" for digit in range(20)]


class ClientIconsTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.icons_dir = self.root / "icons"
        self.logos_dir = self.root / "agents"
        self.normalized = []
        for directory, names in ((self.icons_dir, ICON_NAMES), (self.logos_dir, AGENT_LOGOS)):
            directory.mkdir()
            for name in names:
                (directory / f"{name}.svg").write_text("<svg/>", encoding="utf-8")
        patcher = mock.patch.object(client_icons, "AGENT_LOGO_DIR", self.logos_dir)
        patcher.start()
        self.addCleanup(patcher.stop)

    def catalog(self, *dirs):
        index = client_icons.desktop_icons.IconIndex(list(dirs) or [self.icons_dir, self.logos_dir])
        return client_icons.IconCatalog(index)

    def normalize(self, source, target):
        self.normalized.append(Path(source).name)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(Path(source).name, encoding="utf-8")

    def cache(self, background="dark"):
        return client_icons.IconCache(self.root / "cache", self.root / "state", background, self.normalize)

    def find(self, cache, *clients, launchers=()):
        return client_icons.find_icons(clients, cache, self.catalog, lambda index: launchers)

    def refresh(self, cache, *clients, broken=()):
        return client_icons.refresh_icons(clients, cache, self.catalog, lambda index: (), broken)

    def best(self, cls, catalog=None, launchers=(), **fields):
        ranked = client_icons.rank_candidates({"class": cls, **fields}, catalog or self.catalog(), launchers)
        return ranked[0]["name"] if ranked and ranked[0]["acceptable"] else None

    def launcher(self, desktop_id, icon, wm_classes=(), categories=()):
        return {"desktopId": desktop_id, "icon": icon, "iconFile": "",
                "startupWMClasses": list(wm_classes), "categories": list(categories)}

    def test_finds_the_most_suitable_icon(self):
        expected = {
            "org.omarchy.claude": "claude",
            "org.omarchy.codex": "codex",
            "org.omarchy.copilot": "copilot",
            "org.omarchy.opencode": "opencode",
            "org.omarchy.agy": "agy",
            "chrome-gemini.google.com__app-Default": "google-gemini",
            "chrome-maps.google.com__-Default": "google-maps",
            "chrome-chatgpt.com__-Default": "chatgpt",
            "Google-chrome": "google-chrome",
            "org.telegram.desktop": "org.telegram.desktop",
            "GitHub Desktop": "github",
            "You-Tube": "youtube",
            "foot": "foot",
        }
        catalog = self.catalog()
        self.assertEqual({cls: self.best(cls, catalog) for cls in expected}, expected)

    def test_rejects_icons_that_only_share_common_words(self):
        catalog = self.catalog()
        for cls in ("com.mitchellh.ghostty", "ghostty", "org.gnome.Nautilus", "code"):
            self.assertIsNone(self.best(cls, catalog), cls)

    def test_agents_without_a_logo_keep_their_launcher_icon(self):
        for agent in ("pi", "omp"):
            launcher = self.launcher(f"omarchy-agent-{agent}.desktop", f"omarchy-agent-{agent}",
                                     [f"org.omarchy.{agent}"])
            self.assertEqual(self.best(f"org.omarchy.{agent}", launchers=[launcher]), f"omarchy-agent-{agent}")

    def test_a_logo_beats_the_launcher_icon(self):
        launcher = self.launcher("omarchy-agent-claude.desktop", "omarchy-agent-claude", ["org.omarchy.claude"])
        self.assertEqual(self.best("org.omarchy.claude", launchers=[launcher]), "claude")

    def test_works_without_the_agents_folder(self):
        launcher = self.launcher("omarchy-agent-claude.desktop", "omarchy-agent-claude", ["org.omarchy.claude"])
        catalog = self.catalog(self.icons_dir, self.root / "missing")
        self.assertEqual(self.best("org.omarchy.claude", catalog, [launcher]), "omarchy-agent-claude")

    def test_launcher_names_a_web_app_whose_host_does_not(self):
        cls = "chrome-launchpad.37signals.com__-Default"
        self.assertIsNone(self.best(cls))
        self.assertEqual(self.best(cls, launchers=[self.launcher("Basecamp.desktop", "basecamp", [cls])]), "basecamp")
        self.assertEqual(self.best(cls, launcher={"icon": "basecamp"}), "basecamp")

    def test_title_is_used_only_when_the_class_finds_nothing(self):
        self.assertEqual(self.best("webapp-custom", title="Inbox - Discord"), "discord")
        self.assertIsNone(self.best("webapp-custom", title="Chatting on Discord today"))
        self.assertEqual(self.best("zed", title="Discord"), "zed")

    def test_title_of_a_terminal_or_browser_is_ignored(self):
        terminal = self.launcher("ghostty.desktop", "missing-icon", categories=["TerminalEmulator"])
        self.assertIsNone(self.best("ghostty", launchers=[terminal], title="discord"))

    def test_candidates_are_sorted_and_searchable(self):
        ranked = client_icons.rank_candidates({"class": "google-maps"}, self.catalog())
        self.assertEqual(ranked[0]["name"], "google-maps")
        scores = [(item["acceptable"], item["score"]) for item in ranked]
        self.assertEqual(scores, sorted(scores, reverse=True))
        self.assertIn("google-photos", [item["name"] for item in ranked])
        self.assertEqual(client_icons.search_candidates("tube", self.catalog())[0]["name"], "youtube")

    def test_cached_icon_is_not_looked_up_again(self):
        client = {"class": "zed", "initialClass": "zed"}
        self.find(self.cache(), client)
        with mock.patch.object(client_icons, "rank_candidates", side_effect=AssertionError):
            again = self.find(self.cache(), {**client, "title": "Discord"})
        self.assertEqual(again["zed|zed"]["name"], "zed")
        self.assertEqual(self.normalized, ["zed.svg"])

    def test_client_without_a_match_is_not_cached_and_can_match_later(self):
        client = {"class": "webapp-custom", "initialClass": ""}
        self.assertEqual(self.find(self.cache(), {**client, "title": "New Tab"}), {})
        self.assertEqual(self.cache().visible(), {})
        self.find(self.cache(), {**client, "title": "Discord"})
        self.assertEqual(self.cache().visible()["webapp-custom|"]["name"], "discord")

    def test_hand_pick_wins_and_survives_a_refresh(self):
        self.find(self.cache(), {"class": "zed"}, {"class": "foot"})
        pick = {"name": "discord", "source": str(self.icons_dir / "discord.svg"), "score": 1.0}
        self.cache().store("zed|", pick, kind="picked")
        self.assertEqual(self.cache().visible()["zed|"]["name"], "discord")

        shown = self.refresh(self.cache(), {"class": "zed"})
        self.assertEqual((shown["zed|"]["name"], shown["zed|"]["kind"]), ("discord", "picked"))
        refreshed = self.cache()
        refreshed.tidy()
        self.assertEqual({key: entry["name"] for key, entry in refreshed.visible().items()}, {"zed|": "discord"})

        self.assertTrue(refreshed.remove_pick("zed|"))
        self.assertEqual(self.cache().visible(), {})

    def test_refresh_draws_a_changed_picture_under_a_new_path(self):
        client = {"class": "zed"}
        old = self.find(self.cache(), client)["zed|"]["image"]
        new = self.refresh(self.cache(), client)["zed|"]["image"]
        self.assertNotEqual(new, old)
        self.assertEqual(self.normalized, ["zed.svg", "zed.svg"])
        self.assertTrue(Path(old).is_file(), "the taskbar still shows it")

        self.cache().tidy()
        self.assertFalse(Path(old).exists())
        self.assertTrue(Path(new).is_file())

    def test_refresh_forgets_an_icon_without_a_match(self):
        self.find(self.cache(), {"class": "zed"}, {"class": "foot"})
        (self.icons_dir / "zed.svg").unlink()
        self.assertEqual(list(self.refresh(self.cache(), {"class": "zed"}, {"class": "foot"})), ["foot|"])

    def test_refresh_keeps_an_icon_that_cannot_be_drawn_again(self):
        old = self.find(self.cache(), {"class": "zed"})
        cache = self.cache()
        cache.normalize = mock.Mock(side_effect=OSError)
        self.assertEqual(self.refresh(cache, {"class": "zed"}), old)
        self.assertEqual(self.cache().visible(), old)

    def test_refresh_that_cannot_read_the_icons_changes_nothing(self):
        old = self.find(self.cache(), {"class": "zed"})
        with mock.patch.object(self, "catalog", side_effect=OSError), self.assertRaises(OSError):
            self.refresh(self.cache(), {"class": "zed"})
        self.assertEqual(self.cache().visible(), old)

    def test_refresh_draws_a_broken_hand_pick_again(self):
        pick = {"name": "discord", "source": str(self.icons_dir / "discord.svg"), "score": 1.0}
        broken = self.cache().store("zed|", pick, kind="picked")["image"]
        self.assertEqual(self.refresh(self.cache())["zed|"]["image"], broken)
        self.assertNotEqual(self.refresh(self.cache(), broken=[broken])["zed|"]["image"], broken)

    def test_missing_image_is_restored_or_forgotten(self):
        found = self.find(self.cache(), {"class": "zed"}, {"class": "foot"})
        for entry in found.values():
            Path(entry["image"]).unlink()
        (self.icons_dir / "foot.svg").unlink()
        self.assertEqual(self.cache().visible(), {})

        self.cache().tidy()
        visible = self.cache().visible()
        self.assertEqual(list(visible), ["zed|"])
        self.assertTrue(Path(visible["zed|"]["image"]).is_file())

    def test_cached_image_outlives_its_source(self):
        self.find(self.cache(), {"class": "zed"})
        (self.icons_dir / "zed.svg").unlink()
        self.cache().tidy()
        self.assertIn("zed|", self.cache().visible())

    def test_images_drawn_by_an_older_version_are_drawn_again(self):
        pick = {"name": "discord", "source": str(self.icons_dir / "discord.svg"), "score": 1.0}
        self.find(self.cache(), {"class": "zed"}, {"class": "foot"})
        self.cache().store("github|", pick, kind="picked")
        for path in (self.root / "cache" / "icons.json", self.root / "state" / "picked-icons.json"):
            index = json.loads(path.read_text(encoding="utf-8"))
            for entry in index["icons"].values():
                del entry["drawing"]
                old = Path(entry["image"]).with_name("old-" + Path(entry["image"]).name)
                Path(entry["image"]).rename(old)
                entry["image"] = str(old)
            path.write_text(json.dumps(index), encoding="utf-8")
        before = self.cache().visible()
        (self.icons_dir / "foot.svg").unlink()
        self.normalized.clear()

        self.cache().tidy()
        after = self.cache().visible()
        self.assertEqual(sorted(after), sorted(before))
        self.assertEqual(after["github|"]["kind"], "picked")
        for key, entry in after.items():
            self.assertNotEqual(entry["image"], before[key]["image"])
            self.assertTrue(Path(entry["image"]).is_file())
            self.assertFalse(Path(before[key]["image"]).exists())
        self.assertCountEqual(
            self.normalized, ["zed.svg", "discord.svg", Path(before["foot|"]["image"]).name])

        self.normalized.clear()
        self.cache().tidy()
        self.assertEqual(self.normalized, [])

    def test_artwork_is_centred_with_a_margin(self):
        for size, offset, box in (("40x40", "+0+0", "112x112+8+8"), ("20x40", "+30+5", "56x112+36+8")):
            source, target = self.root / "source.png", self.root / "target.png"
            subprocess.run(["magick", "-size", "64x64", "xc:none", "(", "-size", size, "xc:red", ")",
                            "-geometry", offset, "-composite", str(source)], check=True)
            client_icons.normalize_icon(source, target)
            found = subprocess.check_output(
                ["magick", str(target), "-alpha", "extract", "-threshold", "0", "-format", "%wx%h %@", "info:"],
                text=True)
            self.assertEqual(found, f"128x128 {box}")

    def test_logo_follows_the_background(self):
        self.assertIsNone(self.catalog().names.get("codex-light"))
        dark = self.find(self.cache(), {"class": "org.omarchy.codex"})["org.omarchy.codex|"]["image"]
        self.assertEqual(Path(dark).read_text(encoding="utf-8"), "codex.svg")
        self.cache("light").tidy()
        light = self.cache("light").visible()["org.omarchy.codex|"]["image"]
        self.assertEqual(Path(light).read_text(encoding="utf-8"), "codex-light.svg")
        self.assertFalse(Path(dark).exists())

    def test_damaged_index_counts_as_empty(self):
        self.find(self.cache(), {"class": "zed"})
        (self.root / "cache" / "icons.json").write_text("{broken", encoding="utf-8")
        self.assertEqual(self.cache().visible(), {})


if __name__ == "__main__":
    unittest.main()
