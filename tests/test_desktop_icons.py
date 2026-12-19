import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT_PATH = Path(__file__).resolve().parent.parent / "scripts" / "desktop-icons.py"
SPEC = importlib.util.spec_from_file_location("desktop_icons", SCRIPT_PATH)
desktop_icons = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(desktop_icons)


class DesktopIconsHelperTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.apps_dir = self.root / "applications"
        self.icons_dir = self.root / "icons"
        self.proc_root = self.root / "proc"
        self.apps_dir.mkdir(parents=True)
        self.icons_dir.mkdir(parents=True)
        self.proc_root.mkdir(parents=True)

    def tearDown(self):
        self.tmp.cleanup()

    def write_desktop(self, filename: str, content: str) -> Path:
        path = self.apps_dir / filename
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")
        return path

    def write_proc(self, pid: int, comm: str, ppid: int, env: dict | None = None):
        pdir = self.proc_root / str(pid)
        pdir.mkdir(parents=True, exist_ok=True)
        (pdir / "stat").write_text(f"{pid} ({comm}) S {ppid} 1 1 0 -1 0\n", encoding="utf-8")
        if env is not None:
            raw = b"".join(f"{k}={v}\0".encode("utf-8") for k, v in env.items())
            (pdir / "environ").write_bytes(raw)

    def test_parse_desktop_file_reads_first_section_only_and_multi_wmclass(self):
        desktop = self.write_desktop(
            "google-chrome.desktop",
            """[Desktop Entry]
Name=Google Chrome
Exec=/usr/bin/google-chrome-stable %U
Icon=google-chrome
StartupWMClass=Google-chrome
StartupWMClass=google-chrome
Categories=Network;WebBrowser;

[Desktop Action new-window]
Name=New Window
Icon=wrong-action-icon
Exec=/usr/bin/google-chrome-stable --new-window
""",
        )
        icon_svg = self.icons_dir / "hicolor" / "scalable" / "apps" / "google-chrome.svg"
        icon_svg.parent.mkdir(parents=True)
        icon_svg.write_text("<svg/>", encoding="utf-8")

        index = desktop_icons.IconIndex(search_dirs=[self.icons_dir])
        parsed = desktop_icons.parse_desktop_file(desktop, icon_index=index)
        self.assertIsNotNone(parsed)
        self.assertEqual(parsed["icon"], "google-chrome")
        self.assertEqual(parsed["iconFile"], str(icon_svg))
        self.assertEqual(parsed["startupWMClass"], "Google-chrome")
        self.assertEqual(parsed["startupWMClasses"], ["Google-chrome", "google-chrome"])
        self.assertEqual(parsed["execBin"], "google-chrome-stable")
        self.assertEqual(parsed["categories"], ["Network", "WebBrowser"])
        self.assertFalse(parsed["terminal"])

    def test_icon_index_prefers_apps_context_hidpi_size_and_ignores_actions_context(self):
        actions_svg = self.icons_dir / "hicolor" / "scalable" / "actions" / "zoom.svg"
        actions_svg.parent.mkdir(parents=True)
        actions_svg.write_text("<svg/>", encoding="utf-8")

        small_png = self.icons_dir / "hicolor" / "48x48" / "apps" / "zoom.png"
        small_png.parent.mkdir(parents=True)
        small_png.write_bytes(b"png")

        hidpi_png = self.icons_dir / "hicolor" / "256x256@2" / "apps" / "zoom.png"
        hidpi_png.parent.mkdir(parents=True)
        hidpi_png.write_bytes(b"png")

        index = desktop_icons.IconIndex(search_dirs=[self.icons_dir])
        self.assertEqual(index.resolve("zoom"), str(hidpi_png))

        # An icon existing only under actions/ must not be selected as an app icon.
        only_action = self.icons_dir / "hicolor" / "scalable" / "actions" / "edit-copy.svg"
        only_action.write_text("<svg/>", encoding="utf-8")
        index2 = desktop_icons.IconIndex(search_dirs=[self.icons_dir])
        self.assertEqual(index2.resolve("edit-copy"), "")

    def test_parse_daemon_line_handles_gtk_launch_quoted_id(self):
        desktop = self.write_desktop(
            "GitHub Copilot.desktop",
            """[Desktop Entry]
Name=GitHub Copilot
Exec=/usr/bin/github %U
Icon=github
StartupWMClass=github
""",
        )
        icon_png = self.icons_dir / "github.png"
        icon_png.write_bytes(b"png")

        index = desktop_icons.IconIndex(search_dirs=[self.icons_dir])
        line = "received: app -- gtk-launch -- 'GitHub Copilot.desktop'"
        result = desktop_icons.parse_daemon_line(line, app_dirs=[self.apps_dir], icon_index=index)
        self.assertIsNotNone(result)
        self.assertEqual(result["desktopPath"], str(desktop))
        self.assertEqual(result["icon"], "github")
        self.assertEqual(result["iconFile"], str(icon_png))
        self.assertEqual(result["startupWMClass"], "github")
        self.assertEqual(result["source"], "daemon")

    def test_parse_daemon_line_handles_terminal_app_id(self):
        self.write_desktop(
            "cliamp.desktop",
            """[Desktop Entry]
Name=cliamp
Exec=cliamp
Icon=cliamp
Terminal=true
Categories=Audio;ConsoleOnly;
""",
        )
        icon_svg = self.icons_dir / "hicolor" / "scalable" / "apps" / "cliamp.svg"
        icon_svg.parent.mkdir(parents=True)
        icon_svg.write_text("<svg/>", encoding="utf-8")

        index = desktop_icons.IconIndex(search_dirs=[self.icons_dir])
        line = (
            "received: app -p OOMPolicy=continue -- foot --working-directory=/home/mik "
            "--app-id=org.omarchy.cliamp -e sh -c 'exec \"$@\"' _ cliamp cliamp"
        )
        result = desktop_icons.parse_daemon_line(line, app_dirs=[self.apps_dir], icon_index=index)
        self.assertIsNotNone(result)
        self.assertEqual(result["desktopId"], "cliamp.desktop")
        self.assertEqual(result["appId"], "org.omarchy.cliamp")
        self.assertEqual(result["icon"], "cliamp")
        self.assertEqual(result["iconFile"], str(icon_svg))
        self.assertTrue(result["terminal"])

    def test_parse_daemon_line_ignores_plain_terminal_launch(self):
        index = desktop_icons.IconIndex(search_dirs=[self.icons_dir])
        line = "received: app -p OOMPolicy=continue -- foot --working-directory=/home/mik"
        self.assertIsNone(desktop_icons.parse_daemon_line(line, app_dirs=[self.apps_dir], icon_index=index))

    def test_probe_pid_direct_exited_wrapper_and_shell_inherited_trees(self):
        icon_file = self.icons_dir / "myapp.png"
        icon_file.write_bytes(b"png")
        desktop = self.write_desktop(
            "my-app.desktop",
            f"""[Desktop Entry]
Name=My App
Exec=/usr/bin/my-app
Icon={icon_file}
StartupWMClass=MyApp
""",
        )
        index = desktop_icons.IconIndex(search_dirs=[self.icons_dir])

        # 1. Direct launch: pid == GIO_LAUNCHED_DESKTOP_FILE_PID
        self.write_proc(
            4242,
            "my-app",
            1,
            {
                "GIO_LAUNCHED_DESKTOP_FILE": str(desktop),
                "GIO_LAUNCHED_DESKTOP_FILE_PID": "4242",
            },
        )
        probed = desktop_icons.probe_pid(
            4242, proc_root=self.proc_root, app_dirs=[self.apps_dir], icon_index=index
        )
        self.assertIsNotNone(probed)
        self.assertEqual(probed["icon"], str(icon_file))
        self.assertEqual(probed["iconFile"], str(icon_file))
        self.assertTrue(probed["directPid"])
        self.assertTrue(probed["launcherAlive"])
        self.assertFalse(probed["inheritedViaShellOrTerminal"])

        # 2. Exited wrapper script: launcher PID 3000 no longer exists, child 3001 is reparented to 1.
        self.write_proc(
            3001,
            "my-app-bin",
            1,
            {
                "GIO_LAUNCHED_DESKTOP_FILE": str(desktop),
                "GIO_LAUNCHED_DESKTOP_FILE_PID": "3000",
            },
        )
        probed_wrapped = desktop_icons.probe_pid(
            3001, proc_root=self.proc_root, app_dirs=[self.apps_dir], icon_index=index
        )
        self.assertIsNotNone(probed_wrapped)
        self.assertFalse(probed_wrapped["directPid"])
        self.assertFalse(probed_wrapped["launcherAlive"])
        self.assertFalse(probed_wrapped["inheritedViaShellOrTerminal"])

        # 3. Child launched via bash inside foot: should flag inheritedViaShellOrTerminal=True
        self.write_proc(1000, "foot", 1)
        self.write_proc(1500, "bash", 1000)
        self.write_proc(
            2000,
            "mpv",
            1500,
            {
                "GIO_LAUNCHED_DESKTOP_FILE": str(desktop),
                "GIO_LAUNCHED_DESKTOP_FILE_PID": "1000",
            },
        )
        probed_child = desktop_icons.probe_pid(
            2000, proc_root=self.proc_root, app_dirs=[self.apps_dir], icon_index=index
        )
        self.assertIsNotNone(probed_child)
        self.assertFalse(probed_child["directPid"])
        self.assertTrue(probed_child["launcherAlive"])
        self.assertFalse(probed_child["launcherSameComm"])
        self.assertTrue(probed_child["inheritedViaShellOrTerminal"])

    def test_resolve_desktop_path_supports_absolute_id_actions_and_nested_subdirs(self):
        desktop = self.write_desktop(
            "CustomTool.desktop",
            """[Desktop Entry]
Name=Custom Tool
Icon=custom-tool
Exec=custom-tool
""",
        )
        nested = self.write_desktop(
            "vendor/sub-tool.desktop",
            """[Desktop Entry]
Name=Sub Tool
Icon=sub-tool
Exec=sub-tool
""",
        )
        self.assertEqual(desktop_icons.resolve_desktop_path(str(desktop), [self.apps_dir]), desktop)
        self.assertEqual(desktop_icons.resolve_desktop_path("CustomTool.desktop", [self.apps_dir]), desktop)
        self.assertEqual(desktop_icons.resolve_desktop_path("CustomTool", [self.apps_dir]), desktop)
        self.assertEqual(
            desktop_icons.resolve_desktop_path("CustomTool.desktop:new-window", [self.apps_dir]),
            desktop,
        )
        self.assertEqual(
            desktop_icons.resolve_desktop_path("vendor-sub-tool.desktop", [self.apps_dir]),
            nested,
        )
        self.assertIsNone(desktop_icons.resolve_desktop_path("Missing.desktop", [self.apps_dir]))

    def test_resolve_icon_cli_resolves_name_and_direct_file(self):
        xdg_icon = self.root / "data" / "icons" / "hicolor" / "scalable" / "apps" / "omarchy-custom.svg"
        xdg_icon.parent.mkdir(parents=True, exist_ok=True)
        xdg_icon.write_text("<svg/>", encoding="utf-8")

        direct_icon = self.root / "direct.png"
        direct_icon.write_bytes(b"\x89PNG")

        env = dict(os.environ)
        env["XDG_DATA_HOME"] = str(self.root / "data")
        env["XDG_DATA_DIRS"] = ""

        proc = subprocess.run(
            [sys.executable, str(SCRIPT_PATH), "resolve-icon", "omarchy-custom"],
            capture_output=True,
            text=True,
            env=env,
            check=True,
        )
        payload = json.loads(proc.stdout)
        self.assertEqual(payload["icon"], "omarchy-custom")
        self.assertEqual(payload["iconFile"], str(xdg_icon))

        proc_file = subprocess.run(
            [sys.executable, str(SCRIPT_PATH), "resolve-icon", str(direct_icon)],
            capture_output=True,
            text=True,
            env=env,
            check=True,
        )
        self.assertEqual(json.loads(proc_file.stdout)["iconFile"], str(direct_icon))


if __name__ == "__main__":
    unittest.main()
