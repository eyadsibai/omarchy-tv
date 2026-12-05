"""Offline regression tests: python3 -B -m unittest discover -s tests -v."""

import contextlib
import io
import json
import os
from pathlib import Path
import runpy
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch
import wave


ROOT = Path(__file__).resolve().parents[1]
CHECK = ROOT / ".local/bin/tv-check"
TV = ROOT / ".local/bin/tv"
LUA = ROOT / ".config/mpv/tv/tv"


def write_guide(path, programmes, channels=()):
    """An XMLTV guide, gzipped when path ends in .gz. programmes: (channel id, start, stop, title)
    with times in epoch seconds; channels: (id, display name)."""
    import gzip
    from datetime import UTC, datetime
    from xml.sax.saxutils import escape

    def t(x):
        return datetime.fromtimestamp(x, UTC).strftime("%Y%m%d%H%M%S +0000")
    body = "".join(f'<channel id="{cid}"><display-name>{name}</display-name></channel>' for cid, name in channels)
    body += "".join(f'<programme channel="{cid}" start="{t(a)}" stop="{t(b)}"><title>{escape(title)}</title></programme>'
                    for cid, a, b, title in programmes)
    xml = f'<?xml version="1.0"?><tv>{body}</tv>'.encode()
    path.write_bytes(gzip.compress(xml) if path.suffix == ".gz" else xml)


class Fixture(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="tv-test-")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.home = self.root / "home"
        self.home.mkdir()
        self.state = self.root / "state" / "tv"
        self.config = self.root / "config" / "tv"
        self.config.mkdir(parents=True)
        self.playlist = self.config / "tv.m3u"
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.run_dir = self.root / "run"
        self.env = dict(os.environ, HOME=str(self.home), XDG_CONFIG_HOME=str(self.config.parent),
                        XDG_STATE_HOME=str(self.state.parent), XDG_RUNTIME_DIR=str(self.run_dir), TV_M3U="",
                        XDG_CACHE_HOME=str(self.root / "cache"), TV_EPG="",
                        TV_FONT="",
                        PATH=str(self.bin) + os.pathsep + os.environ["PATH"], TV_TEST_DEAD="[]")
        self.write_playlist(self.playlist, ["A", "B", "C"])
        self.executable("ffprobe", f"#!{sys.executable}\n" + '''
import json, os, pathlib, sys, time
if marker := os.environ.get("TV_TEST_MARKER"):
    pathlib.Path(marker).touch()
    deadline = time.monotonic() + 10
    while not pathlib.Path(os.environ["TV_TEST_RELEASE"]).exists():
        if time.monotonic() > deadline:
            sys.exit(2)
        time.sleep(0.01)
if sys.argv[-1].rsplit("/", 1)[-1] in json.loads(os.environ["TV_TEST_DEAD"]):
    print("unavailable", file=sys.stderr)
    sys.exit(1)
print(json.dumps({"streams": [{"codec_type": "video", "codec_name": "h264", "width": 1280, "height": 720}]}))
''')

    def executable(self, name, text):
        path = self.bin / name
        path.write_text(text)
        path.chmod(0o755)

    def write_playlist(self, path, names):
        path.write_text("#EXTM3U\n" + "".join(
            f'#EXTINF:-1 group-title="Test",{name}\nhttps://example.invalid/{name}\n' for name in names))

    def urls(self, path):
        return [s for s in path.read_text().splitlines() if s and not s.startswith("#")]

    def check(self, *args, playlist=None, dead=(), expected=0):
        proc = subprocess.run(
            [sys.executable, str(CHECK), "-p", str(playlist or self.playlist), "--no-retry", "--json", *args],
            env=dict(self.env, TV_TEST_DEAD=json.dumps(dead)), capture_output=True, text=True, timeout=15, check=False)
        self.assertEqual(proc.returncode, expected, proc.stderr)
        return json.loads(proc.stdout)

    def load_checker(self):
        with patch.dict(os.environ, self.env, clear=True):
            return runpy.run_path(str(CHECK), run_name="tv_check_test")["main"].__globals__

    def invoke(self, module, *args):
        output, errors = io.StringIO(), io.StringIO()
        with patch.dict(os.environ, self.env, clear=True), \
                patch.object(sys, "argv", [str(CHECK), "-p", str(self.playlist), "--no-retry", "--json", *args]), \
                contextlib.redirect_stdout(output), contextlib.redirect_stderr(errors):
            return module["main"]()


class CheckerTests(Fixture):
    def setUp(self):
        super().setUp()
        self.playing = self.state / "playing.m3u"

    def names(self, path):
        return [url.rsplit("/", 1)[-1] for url in self.urls(path)]

    def sync(self, playlist=None):
        proc = subprocess.run([sys.executable, str(CHECK), "-p", str(playlist or self.playlist), "--sync"],
                              env=self.env, capture_output=True, text=True, timeout=15, check=False)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        return Path(proc.stdout.strip())

    def epg(self, *args, playlist=None, expected=0):
        proc = subprocess.run([sys.executable, str(CHECK), "-p", str(playlist or self.playlist), "--epg", *args],
                              env=self.env, capture_output=True, text=True, timeout=15, check=False)
        self.assertEqual(proc.returncode, expected, proc.stderr)
        return proc

    def test_header_attributes_move_out_of_the_way_of_mpv(self):
        # mpv reads --playlist as M3U only when the first line is a bare #EXTM3U.
        self.playlist.write_text(self.playlist.read_text().replace("#EXTM3U", '#EXTM3U url-tvg="https://g.invalid/a.xml"', 1))
        lines = self.sync().read_text().splitlines()
        self.assertEqual(lines[0], "#EXTM3U")
        self.assertIn('# #EXTM3U url-tvg="https://g.invalid/a.xml"', lines)
        self.assertEqual(self.names(self.playing), ["A", "B", "C"])

    def test_guide_matches_channels_by_id_then_name_and_is_cached(self):
        now = int(time.time())
        guide = self.root / "guide.xml.gz"
        write_guide(guide, [("a.tv", now - 600, now + 600, "Now on A"), ("a.tv", now + 600, now + 1200, "Next on A"),
                            ("a.tv", now - 90000, now - 86400, "Long gone"), ("bee", now - 60, now + 60, "On B"),
                            ("nobody", now - 60, now + 60, "Not ours")],
                    channels=[("a.tv", "Channel A"), ("bee", "B (1080p)")])
        self.playlist.write_text(f'#EXTM3U x-tvg-url="{guide}"\n'
                                 '#EXTINF:-1 tvg-id="A.tv" group-title="Test",A\nhttps://example.invalid/A\n'
                                 '#EXTINF:-1 group-title="Test",B [Not 24/7]\nhttps://example.invalid/B\n'
                                 '#EXTINF:-1 group-title="Test",C\nhttps://example.invalid/C\n')
        # Through playing.m3u, as the player asks for it.
        cache = Path(self.epg(playlist=self.sync()).stdout.strip())
        progs = json.loads(cache.read_text())["channels"]
        self.assertEqual([p[2] for p in progs["https://example.invalid/A"]], ["Now on A", "Next on A"])
        self.assertEqual([p[2] for p in progs["https://example.invalid/B"]], ["On B"])
        self.assertNotIn("https://example.invalid/C", progs)
        # Fresh: not fetched again, even with the guide gone.
        guide.unlink()
        self.assertEqual(self.epg(playlist=self.playing).stdout.strip(), str(cache))
        # Forced with the guide gone: the old guide beats none.
        proc = self.epg("--force", playlist=self.playing)
        self.assertEqual(proc.stdout.strip(), str(cache))
        self.assertIn("could not read the guide", proc.stderr)

    def test_no_guide_prints_nothing_and_env_names_one(self):
        self.assertEqual(self.epg().stdout, "")
        now = int(time.time())
        guide = self.root / "guide.xml"
        write_guide(guide, [("x", now - 60, now + 60, "On A")], channels=[("x", "A")])
        self.env["TV_EPG"] = str(guide)
        cache = Path(self.epg().stdout.strip())
        self.assertEqual(json.loads(cache.read_text())["channels"]["https://example.invalid/A"][0][2], "On A")

    def test_prune_and_revive_notify_the_desktop(self):
        sent = self.root / "sent"
        self.executable("omarchy-notification-send", f'#!/bin/sh\nprintf "%s|" "$@" >> {sent}\necho >> {sent}\n')
        self.check("--prune", "--prune-after=1", "--notify", dead=["A"])
        self.check("--revive", "--revive-after=1", "--notify")
        self.check("--prune", "--prune-after=1", "--notify", dead=["A", "B", "C"], expected=1)
        lines = sent.read_text().splitlines()
        self.assertEqual(len(lines), 3, lines)
        self.assertIn("Pruned 1 dead TV channel|A|", lines[0])
        self.assertIn("Revived 1 TV channel|A|", lines[1])
        self.assertIn("TV channels not pruned|3 of 3 channels failed", lines[2])
        # Without --notify, nothing.
        self.check("--prune", "--prune-after=1", dead=["B"])
        self.assertEqual(len(sent.read_text().splitlines()), 3)

    def test_prune_and_revive_require_two_runs_and_never_write_the_playlist(self):
        original = self.playlist.read_text().replace(
            "https://example.invalid/A", "#EXTVLCOPT:http-referrer=https://example.invalid/\nhttps://example.invalid/A")
        self.playlist.write_text(original)
        self.assertEqual(self.check("--prune", dead=["A"])["pruned"], [])
        result = self.check("--prune", dead=["A"])
        self.assertEqual(result["pruned"], ["https://example.invalid/A"])
        self.assertEqual(result["playing"], str(self.playing))
        self.assertEqual(self.names(self.playing), ["B", "C"])
        self.assertEqual(self.names(self.state / "offline.m3u"), ["A"])
        self.assertEqual(self.check("--revive")["revived"], [])
        self.assertEqual(self.check("--revive")["revived"], ["https://example.invalid/A"])
        # Back at its place in the playlist, with its headers.
        self.assertEqual(self.names(self.playing), ["A", "B", "C"])
        self.assertIn("#EXTVLCOPT:http-referrer=https://example.invalid/", self.playing.read_text())
        self.assertEqual(self.urls(self.state / "offline.m3u"), [])
        self.assertEqual(self.playlist.read_text(), original)

    def test_combined_prune_and_revive(self):
        self.check("--prune", "--prune-after=1", dead=["A"])
        result = self.check("--prune", "--prune-after=1", "--revive", "--revive-after=1", dead=["B"])
        self.assertEqual(result["pruned"], ["https://example.invalid/B"])
        self.assertEqual(result["revived"], ["https://example.invalid/A"])
        self.assertEqual(self.names(self.playing), ["A", "C"])
        self.assertEqual(self.names(self.state / "offline.m3u"), ["B"])

    def test_sync_picks_up_playlist_edits_and_keeps_pruned_channels_out(self):
        self.assertEqual(self.sync(), self.playing)
        self.assertEqual(self.names(self.playing), ["A", "B", "C"])
        self.check("--prune", "--prune-after=1", dead=["A"])
        self.write_playlist(self.playlist, ["A", "C", "Added"])
        self.sync()
        self.assertEqual(self.names(self.playing), ["C", "Added"])
        self.assertIn("Generated by tv-check", self.playing.read_text())

    def test_pruned_channels_removed_from_the_playlist_are_ignored(self):
        self.check("--prune", "--prune-after=1", dead=["A"])
        self.write_playlist(self.playlist, ["B", "C"])
        result = self.check("--revive", "--revive-after=1")
        self.assertEqual(result["offline"], [])
        self.assertEqual(result["revived"], [])
        self.assertEqual(self.names(self.playing), ["B", "C"])

    def test_custom_playlist_cannot_revive_default_playlist_channels(self):
        self.check("--prune", "--prune-after=1", dead=["A"])
        other = self.root / "other.m3u"
        self.write_playlist(other, ["Other", "A"])
        result = self.check("--revive", "--revive-after=1", playlist=other)
        self.assertEqual(result["revived"], [])
        self.assertEqual(self.names(Path(result["playing"])), ["Other", "A"])
        self.assertEqual(self.names(self.state / "offline.m3u"), ["A"])
        self.assertEqual(self.names(self.playing), ["B", "C"])

    def test_custom_archives_are_isolated_and_symlink_aliases_share_them(self):
        other = self.root / "other.m3u"
        self.write_playlist(other, ["D", "E", "F"])
        playing = Path(self.check("--prune", "--prune-after=1", playlist=other, dead=["D"])["playing"])
        self.assertEqual(playing.parent.parent, self.state / "playlists")
        self.assertEqual(self.names(playing), ["E", "F"])
        self.assertEqual(self.check("--revive", "--revive-after=1")["revived"], [])
        alias = self.root / "alias.m3u"
        alias.symlink_to(other)
        result = self.check("--revive", "--revive-after=1", playlist=alias)
        self.assertEqual(result["revived"], ["https://example.invalid/D"])
        self.assertEqual(self.names(playing), ["D", "E", "F"])
        self.assertTrue(alias.is_symlink())

    def test_probing_another_playlist_preserves_existing_health(self):
        self.check(dead=["A"])
        other = self.root / "other.m3u"
        self.write_playlist(other, ["Other"])
        self.check(playlist=other)
        health = json.loads((self.state / "health.json").read_text())
        self.assertEqual(health["https://example.invalid/A"]["fails"], 1)

    def test_existing_default_archive_works_with_stow_symlink(self):
        target = self.root / "stowed.m3u"
        self.write_playlist(self.playlist, ["A", "Archived", "B"])
        original = self.playlist.read_text()
        self.playlist.rename(target)
        self.playlist.symlink_to(target)
        self.state.mkdir(parents=True)
        self.write_playlist(self.state / "offline.m3u", ["Archived"])
        self.assertEqual(self.names(self.sync()), ["A", "B"])
        result = self.check("--revive", "--revive-after=1")
        self.assertEqual(result["revived"], ["https://example.invalid/Archived"])
        self.assertEqual(self.names(self.playing), ["A", "Archived", "B"])
        self.assertTrue(self.playlist.is_symlink())
        self.assertEqual(target.read_text(), original)

    def test_network_guard_and_protected_channels(self):
        self.assertEqual(self.check("--prune", "--prune-after=1", dead=["A", "B"], expected=1)["pruned"], [])
        self.assertEqual(self.names(self.playing), ["A", "B", "C"])
        self.write_playlist(self.playlist, ["A [Not 24/7]", "B", "C"])
        self.assertEqual(self.check("--prune", "--prune-after=1", dead=["A [Not 24/7]"])["pruned"], [])

    def test_overlapping_run_is_rejected_before_probing(self):
        marker, release = self.root / "started", self.root / "release"
        proc = subprocess.Popen(
            [sys.executable, str(CHECK), "-p", str(self.playlist), "--prune", "--prune-after=1", "--no-retry", "--json"],
            env=dict(self.env, TV_TEST_MARKER=str(marker), TV_TEST_RELEASE=str(release), TV_TEST_DEAD='["A"]'),
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            deadline = time.monotonic() + 5
            while not marker.exists() and proc.poll() is None and time.monotonic() < deadline:
                time.sleep(0.01)
            self.assertTrue(marker.exists(), "first checker did not reach probe")
            second = subprocess.run(
                [sys.executable, str(CHECK), "-p", str(self.playlist), "--prune", "--prune-after=1", "--no-retry"],
                env=dict(self.env, TV_TEST_DEAD='["B"]'), capture_output=True, text=True, timeout=5, check=False)
            self.assertNotEqual(second.returncode, 0)
            self.assertIn("already running", second.stderr)
            # The launcher's --sync doesn't wait for a whole check.
            self.assertEqual(self.names(self.sync()), ["A", "B", "C"])
        finally:
            release.touch()
            stdout, stderr = proc.communicate(timeout=15)
        self.assertEqual(proc.returncode, 0, stderr)
        self.assertEqual(json.loads(stdout)["pruned"], ["https://example.invalid/A"])
        self.assertEqual(self.names(self.playing), ["B", "C"])

    def edit_during_probe(self, module, edit):
        original_probe = module["run_probes"]

        def edit_then_probe(*args):
            edit()
            original_probe(*args)

        module["run_probes"] = edit_then_probe

    def test_playlist_edit_during_probe_is_kept(self):
        module = self.load_checker()
        self.edit_during_probe(module, lambda: self.write_playlist(self.playlist, ["A", "B", "C", "Added"]))
        self.env["TV_TEST_DEAD"] = '["A"]'
        self.assertEqual(self.invoke(module, "--prune", "--prune-after=1"), 0)
        self.assertEqual(self.names(self.playlist), ["A", "B", "C", "Added"])
        self.assertEqual(self.names(self.playing), ["B", "C", "Added"])

    def test_playlist_edit_during_probe_only_run_still_records_health(self):
        module = self.load_checker()
        self.edit_during_probe(module, lambda: self.write_playlist(self.playlist, ["A", "B", "C", "Added"]))
        self.env["TV_TEST_DEAD"] = '["A"]'
        self.assertEqual(self.invoke(module, "--dead", "--offline"), 0)
        health = json.loads((self.state / "health.json").read_text())
        self.assertEqual(health["https://example.invalid/A"]["fails"], 1)

    def test_manual_archive_edit_during_probe_is_not_overwritten(self):
        module = self.load_checker()
        self.edit_during_probe(module, lambda: self.write_playlist(self.state / "offline.m3u", ["B"]))
        self.env["TV_TEST_DEAD"] = '["A"]'
        self.assertNotEqual(self.invoke(module, "--prune", "--prune-after=1"), 0)
        self.assertEqual(self.names(self.state / "offline.m3u"), ["B"])

    def test_failed_offline_write_leaves_the_channel_list_alone(self):
        self.sync()
        module = self.load_checker()
        write = module["atomic_write"]

        def fail_offline(path, text):
            if path.name == "offline.m3u":
                raise OSError("simulated full disk")
            write(path, text)

        module["atomic_write"] = fail_offline
        self.env["TV_TEST_DEAD"] = '["A"]'
        self.assertNotEqual(self.invoke(module, "--prune", "--prune-after=1"), 0)
        self.assertEqual(self.names(self.playing), ["A", "B", "C"])

    def test_failed_channel_list_write_is_repaired_by_the_next_sync(self):
        self.sync()
        module = self.load_checker()
        write = module["atomic_write"]

        def fail_playing(path, text):
            if path.name == "playing.m3u":
                raise OSError("simulated full disk")
            write(path, text)

        module["atomic_write"] = fail_playing
        self.env["TV_TEST_DEAD"] = '["A"]'
        self.assertNotEqual(self.invoke(module, "--prune", "--prune-after=1"), 0)
        self.assertEqual(self.names(self.state / "offline.m3u"), ["A"])
        self.sync()
        self.assertEqual(self.names(self.playing), ["B", "C"])

    def test_resolved_channels_are_probed_through_their_signed_link(self):
        source = self.root / "signed.m3u"
        source.write_text("#EXTM3U\n#EXTINF:-1,R\nhttps://example.invalid/R?token=1\n")
        self.playlist.write_text(
            f'#EXTM3U\n#EXTINF:-1 tv-resolve="{source.as_uri()}" group-title="Test",R\nhttps://example.invalid/R\n'
            f'#EXTINF:-1 tv-resolve="{source.as_uri()}" group-title="Test",S\nhttps://example.invalid/S\n')
        # The fake ffprobe fails "R" but not "R?token=1", so R is live only if it was resolved.
        channels = {c["url"]: c for c in self.check(dead=["R"])["channels"]}
        self.assertTrue(channels["https://example.invalid/R"]["live"])
        self.assertFalse(channels["https://example.invalid/S"]["live"])
        self.assertIn("no signed link", channels["https://example.invalid/S"]["detail"])


class LauncherTests(Fixture):
    def setUp(self):
        super().setUp()
        self.executable("mpv", '#!/bin/sh\nprintf "%s\\n" "$@"\n')
        self.write_playlist(self.playlist, [str(n) for n in range(1, 13)])
        # Not installed unless a test installs it, whatever this machine has.
        self.uosc = self.root / "share/mpv/scripts/uosc"
        self.fonts = self.root / "share/mpv/fonts"
        self.mpv_config = self.config.parent / "mpv"
        self.env["TV_UOSC"] = str(self.uosc)

    def launch(self, *args):
        return subprocess.run([str(TV), *args], env=self.env, capture_output=True, text=True, timeout=5, check=False)

    def launch_args(self):
        proc = self.launch()
        self.assertEqual(proc.returncode, 0, proc.stderr)
        return proc.stdout.splitlines()

    def touch(self, path):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.touch()

    def not_tv(self, args):
        """The mpv arguments other than TV's own profile and script."""
        return [a for a in args if not (a.startswith(("--include=", "--script=")) and a.endswith(("/tv/tv.conf", "/tv/tv")))]

    def package(self):
        """A copy of the launcher laid out as the omarchy-tv package installs it."""
        prefix = self.root / "usr"
        (prefix / "bin").mkdir(parents=True)
        for tool in (TV, CHECK):
            shutil.copy(tool, prefix / "bin" / tool.name)
        shutil.copytree(LUA.parent, prefix / "share/omarchy-tv/mpv")
        shutil.copytree(ROOT / "examples", prefix / "share/omarchy-tv/examples")
        return prefix

    def test_package_layout_finds_its_mpv_profile_and_your_config_wins(self):
        prefix = self.package()
        mpv = prefix / "share/omarchy-tv/mpv"

        def run():
            return subprocess.run([str(prefix / "bin/tv")], env=self.env, capture_output=True, text=True,
                                  timeout=5, check=False)

        args = run().stdout.splitlines()
        self.assertIn(f"--include={mpv}/tv.conf", args)
        self.assertIn(f"--script={mpv}/tv", args)
        self.assertIn(f"--script-opts-append=tv-check={prefix}/bin/tv-check", args)
        # A copy in your mpv config is used instead (install.sh, Stow, or your own edits).
        shutil.copytree(LUA.parent, self.mpv_config / "tv")
        self.assertIn(f"--include={self.mpv_config}/tv/tv.conf", run().stdout.splitlines())

    def test_missing_playlist_points_at_the_sample(self):
        prefix = self.package()
        self.playlist.unlink()
        proc = subprocess.run([str(prefix / "bin/tv")], env=self.env, capture_output=True, text=True,
                              timeout=5, check=False)
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn(f"playlist not found: {self.playlist}", proc.stderr)
        self.assertIn(f"cp -n {prefix}/share/omarchy-tv/examples/tv.m3u {self.playlist}", proc.stderr)

    def test_installed_uosc_is_loaded_for_tv_with_its_fonts(self):
        self.touch(self.uosc / "main.lua")
        self.touch(self.fonts / "uosc_icons.otf")
        args = self.launch_args()
        for arg in [f"--script={self.uosc}", "--osc=no", "--osd-bar=no", f"--osd-fonts-dir={self.fonts}"]:
            self.assertIn(arg, args)

    def test_uosc_autoloaded_by_mpv_config_is_not_loaded_twice(self):
        self.touch(self.uosc / "main.lua")
        self.touch(self.fonts / "uosc_icons.otf")
        for script in ["uosc.lua", "uosc/main.lua"]:
            with self.subTest(script=script):
                shutil.rmtree(self.mpv_config, ignore_errors=True)
                self.touch(self.mpv_config / "scripts" / script)
                args = self.launch_args()
                self.assertFalse([a for a in self.not_tv(args) if a.startswith(("--script=", "--osc"))], args)
                # Its icon font is missing from the mpv config, so the package's is used.
                self.assertIn(f"--osd-fonts-dir={self.fonts}", args)
        self.touch(self.mpv_config / "fonts/uosc_icons.otf")
        self.assertFalse([a for a in self.launch_args() if a.startswith("--osd-fonts-dir=")])

    def test_without_uosc_mpv_keeps_its_own_osc(self):
        args = self.launch_args()
        self.assertFalse([a for a in self.not_tv(args) if a.startswith(("--script=", "--osc", "--osd-"))], args)

    def test_bar_shows_the_playing_channel_and_nothing_once_tv_is_gone(self):
        now = self.run_dir / "tv" / "now.json"
        now.parent.mkdir(parents=True)
        now.write_text(json.dumps({"pid": os.getpid(), "text": "󰔂 3 Film"}))
        proc = self.launch("--bar")
        self.assertEqual((proc.returncode, json.loads(proc.stdout)["text"]), (0, "󰔂 3 Film"), proc.stderr)
        gone = subprocess.Popen(["true"])
        gone.wait()
        now.write_text(json.dumps({"pid": gone.pid, "text": "stale"}))
        proc = self.launch("--bar")
        self.assertEqual((proc.returncode, proc.stdout), (0, ""), proc.stderr)

    def test_ctl_checks_its_action_and_needs_a_running_tv(self):
        proc = self.launch("--ctl", "menu")
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("isn't running", proc.stderr)
        proc = self.launch("--ctl", "explode")
        self.assertIn("usage: tv --ctl", proc.stderr)

    def test_player_gets_a_control_socket_and_the_chosen_font(self):
        self.env["TV_FONT"] = "Test Mono"
        args = self.launch_args()
        sockets = [a for a in args if a.startswith("--input-ipc-server=")]
        self.assertEqual(len(sockets), 1, args)
        self.assertRegex(sockets[0], rf"^--input-ipc-server={self.run_dir}/tv/mpv-[0-9]+\.sock$")
        self.assertIn("--osd-font=Test Mono", args)

    def test_pip_opens_a_muted_corner_tv_with_its_own_socket(self):
        proc = self.launch("--pip", "3")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        args = proc.stdout.splitlines()
        for arg in ("--wayland-app-id=mpv-tv-pip", "--mute=yes", "--script-opts-append=tv-pip=yes",
                    "--playlist-start=2"):
            self.assertIn(arg, args)
        self.assertTrue([a for a in args if a.startswith(f"--input-ipc-server={self.run_dir}/tv/mpv-")], args)

    def test_pip_switches_an_open_corner_tv_instead_of_starting_another(self):
        sock = self.run_dir / "tv" / "mpv-1.sock"
        sock.parent.mkdir(parents=True)
        (sock.parent / "pip.json").write_text(json.dumps({"pid": os.getpid(), "socket": str(sock)}))
        server = socket.socket(socket.AF_UNIX)
        server.bind(str(sock))
        server.listen(1)
        self.addCleanup(server.close)
        proc = self.launch("--pip", "5")
        self.assertEqual((proc.returncode, proc.stdout), (0, ""), proc.stderr)   # mpv not started
        conn, _ = server.accept()
        with conn:
            message = json.loads(conn.recv(4096))
        self.assertEqual(message, {"command": ["script-message", "tv-play", "5"]})

    def test_swap_needs_both_tvs(self):
        self.executable("hyprctl", "#!/bin/sh\necho '[]'\n")
        proc = self.launch("--swap")
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("needs both TVs open", proc.stderr)

    def test_bar_pip_reads_the_corner_tvs_state(self):
        state = self.run_dir / "tv"
        state.mkdir(parents=True)
        (state / "pip.json").write_text(json.dumps({"pid": os.getpid(), "number": 12}))
        proc = self.launch("--bar", "--pip")
        self.assertEqual(json.loads(proc.stdout)["number"], 12, proc.stderr)
        self.assertEqual(self.launch("--bar").stdout, "")

    def test_leading_zero_numbers_are_decimal(self):
        for value, index in [("08", 7), ("09", 8), ("010", 9), ("00012", 11)]:
            with self.subTest(value=value):
                proc = self.launch(value)
                self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertEqual(proc.stderr, "")
                self.assertIn(f"--playlist-start={index}", proc.stdout.splitlines())

    def test_out_of_range_numbers_do_not_launch_player(self):
        for value in ["0", "000", "013", "999999999999999999999999999999"]:
            with self.subTest(value=value):
                proc = self.launch(value)
                self.assertNotEqual(proc.returncode, 0)
                self.assertEqual(proc.stdout, "")

    def test_pruned_channels_are_left_out_of_the_numbering(self):
        self.state.mkdir(parents=True)
        self.write_playlist(self.state / "offline.m3u", ["3"])
        proc = self.launch("3")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        lines = proc.stdout.splitlines()
        self.assertIn("--playlist=" + str(self.state / "playing.m3u"), lines)
        self.assertIn("--playlist-start=2", lines)
        self.assertEqual(self.urls(self.state / "playing.m3u")[2], "https://example.invalid/4")
        listed = self.launch("--list").stdout.splitlines()
        self.assertEqual([line.split()[-1] for line in listed], [str(n) for n in range(1, 13) if n != 3])

    def test_toggle_starts_tv_when_it_is_not_running(self):
        proc = self.launch("--toggle")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("--profile=tv", proc.stdout.splitlines())

    def test_toggle_opens_the_bar_search_or_tvs_menu_while_tv_runs(self):
        calls = self.root / "calls"
        self.executable("omarchy-shell", f'#!/bin/sh\necho "$@" >> {calls}\n')
        server = socket.socket(socket.AF_UNIX)
        self.addCleanup(server.close)
        sock = self.run_dir / "tv" / "mpv-1.sock"
        sock.parent.mkdir(parents=True)
        server.bind(str(sock))
        server.listen()
        (self.run_dir / "tv" / "now.json").write_text(json.dumps({"pid": os.getpid(), "socket": str(sock)}))
        proc = self.launch("--toggle")
        self.assertEqual((proc.returncode, proc.stdout), (0, ""), proc.stderr)
        self.assertEqual(calls.read_text(), "eyad.tv toggle\n")
        # Without the bar widget, TV's own channel menu.
        self.executable("omarchy-shell", "#!/bin/sh\nexit 1\n")
        proc = self.launch("--toggle")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        conn, _ = server.accept()
        with conn:
            self.assertIn('"tv-menu"', conn.recv(4096).decode())

    def test_mpris_copy_is_loaded_only_when_mpv_does_not_autoload_one(self):
        mpris = self.root / "mpris.so"
        mpris.touch()
        self.env["TV_MPRIS"] = str(mpris)
        args = self.launch_args()
        if Path("/etc/mpv/scripts/mpris.so").exists():
            self.assertNotIn(f"--script={mpris}", args)
        else:
            self.assertIn(f"--script={mpris}", args)
        self.touch(self.mpv_config / "scripts/mpris.so")
        self.assertNotIn(f"--script={mpris}", self.launch_args())

    def test_resume_reads_xdg_state_directory(self):
        self.state.mkdir(parents=True)
        (self.state / "last").write_text("https://example.invalid/8\n")
        proc = self.launch()
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("--playlist-start=7", proc.stdout.splitlines())


@unittest.skipUnless(shutil.which("mpv"), "mpv is needed for Lua integration tests")
class PlayerTests(Fixture):
    def setUp(self):
        super().setUp()
        self.audio = self.root / "audio.wav"
        with wave.open(str(self.audio), "wb") as output:
            output.setnchannels(1)
            output.setsampwidth(2)
            output.setframerate(8000)
            output.writeframes(bytes(1600))
        self.playlist.write_text(f"#EXTM3U\n#EXTINF:-1,Local\n{self.audio}\n")

    def play(self, options="", env=None, extra=()):
        return subprocess.run(
            ["mpv", "--no-config", "--vo=null", "--ao=null", "--msg-level=all=warn,tv=info", "--script=" + str(LUA),
             "--script-opts=tv-reload_on_eof=no" + options, "--playlist=" + str(self.playlist), *extra],
            env=env or self.env, capture_output=True, text=True, timeout=10, check=False)

    def test_channel_keys_are_bound_without_input_conf(self):
        second = self.root / "second.wav"
        shutil.copy(self.audio, second)
        self.playlist.write_text(f"#EXTM3U\n#EXTINF:-1,One\n{self.audio}\n#EXTINF:-1,Two\n{second}\n")
        probe = self.root / "probe.lua"
        probe.write_text("""
local pressed = false
mp.register_event('file-loaded', function()
    if pressed then return end
    pressed = true
    for _, b in ipairs(mp.get_property_native('input-bindings')) do
        if b.cmd:find('tv/', 1, true) then print('binding ' .. b.key .. ' ' .. b.cmd) end
    end
    mp.commandv('keypress', 'PGDWN')
end)
-- playlist-pos passes through -1 while switching, so wait for the new channel.
mp.observe_property('playlist-pos', 'number', function(_, pos)
    if pressed and pos == 1 then
        print('now at 1')
        mp.command('quit')
    end
end)
mp.add_timeout(5, function() mp.command('quit') end)
""")
        proc = self.play(extra=("--pause", "--script=" + str(probe), "--msg-level=all=warn,tv=info,probe=info"))
        self.assertEqual(proc.returncode, 0, proc.stderr)
        # "[probe] binding PGUP [nonscalable ]script-binding tv/tv-prev": mpv 0.37 has no "nonscalable".
        bound = {words[2]: words[-1] for words in map(str.split, proc.stdout.splitlines())
                 if len(words) > 3 and words[:2] == ["[probe]", "binding"]}
        for key, name in (("PGUP", "tv-prev"), ("PGDWN", "tv-next"), ("/", "tv-search"),
                          ("Shift+ENTER", "tv-search-alt"), ("-", "tv-volume-down"), ("+", "tv-volume-up"),
                          ("M", "tv-toggle-mute")):
            self.assertEqual(bound.get(key), f"tv/{name}", key)
        self.assertIn("now at 1", proc.stdout)

    def script(self, name, text):
        path = self.root / name
        path.write_text(text)
        return "--script=" + str(path)

    def open_channel_menu(self, *extra):
        """Plays the playlist and opens the channel menu the way the c key does. mpv idles
        after the short test file so the menu can open; the fake menu script quits it."""
        driver = self.script("driver.lua", "mp.register_event('file-loaded', function()\n"
                             "    mp.commandv('script-binding', 'tv/tv-channels')\nend)\n")
        proc = self.play(extra=["--idle=yes", driver, *extra])
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)

    def fake_uosc(self, out):
        """A stand-in uosc that saves the menu it is asked to open, then quits mpv."""
        return self.script("uosc.lua", "mp.register_script_message('open-menu', function(json)\n"
                           f"    local f = io.open({json.dumps(str(out))}, 'w')\n"
                           "    f:write(json) f:close() mp.command('quit')\nend)\n")

    def test_channel_menu_goes_to_uosc_by_category(self):
        second = self.root / "audio2.wav"
        shutil.copy(self.audio, second)
        self.playlist.write_text(f'#EXTM3U\n#EXTINF:-1 group-title="IPTV - News",One (1080p)\n{self.audio}\n'
                                 f'#EXTINF:-1 group-title="English - Kids",Two [Geo-blocked]\n{second}\n')
        menu = self.root / "menu.json"
        self.open_channel_menu(self.fake_uosc(menu))
        data = json.loads(menu.read_text())
        groups = [(g["title"], g["hint"], [(c["title"], c["hint"]) for c in g["items"]]) for g in data["items"]]
        self.assertEqual(groups, [
            ("↺ Recent", "1", [("One", "News  ·  1")]),
            ("News", "1", [("One", "1")]),
            ("Kids & Family", "1", [("Two", "geo-blocked  ·  2")]),
        ])
        self.assertEqual(data["selected_index"], 2)   # the playing channel's category
        self.assertEqual(data["callback"], ["tv", "menu-event"])

    def test_star_from_the_menu_marks_and_lists_the_channel(self):
        url = str(self.audio)
        self.playlist.write_text(f'#EXTM3U\n#EXTINF:-1 group-title="IPTV - News",One\n{url}\n')
        menu = self.root / "menu.json"
        event = json.dumps({"type": "key", "key": "ctrl+s", "selected_item": {"value": url}})
        driver = self.script("star.lua", "mp.register_event('file-loaded', function()\n"
                             f"    mp.commandv('script-message-to', 'tv', 'menu-event', {json.dumps(event)})\n"
                             "    mp.commandv('script-binding', 'tv/tv-channels')\nend)\n")
        proc = self.play(extra=["--idle=yes", driver, self.fake_uosc(menu)])
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertEqual((self.state / "favorites").read_text(), url + "\n")
        first = json.loads(menu.read_text())["items"][0]
        self.assertEqual((first["title"], [c["title"] for c in first["items"]]), ("★ Favorites", ["★ One"]))

    def test_now_json_is_written_while_playing_and_removed_on_quit(self):
        self.playlist.write_text(f'#EXTM3U\n#EXTINF:-1 group-title="English - Movies",Film (720p)\n{self.audio}\n')
        now = self.run_dir / "tv" / "now.json"
        probe = self.script("now.lua", "mp.register_event('file-loaded', function()\n"
                            "  mp.add_timeout(0.2, function()\n"
                            f"    local f = io.open({json.dumps(str(now))}) print('now ' .. f:read('*a')) f:close()\n"
                            "    mp.command('quit')\n  end)\nend)\n")
        proc = self.play(extra=["--idle=yes", probe, "--msg-level=all=warn,tv=info,now=info"])
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        line = next(x for x in proc.stdout.splitlines() if x.startswith("[now] now "))
        data = json.loads(line.removeprefix("[now] now "))
        self.assertEqual((data["number"], data["name"], data["category"], data["language"]),
                         (1, "Film", "Movies", "English"))
        self.assertFalse(now.exists())

    def test_guide_shows_whats_on_in_the_bar_files_and_title(self):
        now = int(time.time())
        guide = self.root / "guide.xml"
        write_guide(guide, [("f", now - 600, now + 600, "Evening <b>News</b>"), ("f", now + 600, now + 1200, "Weather")],
                    channels=[("f", "Film")])
        self.env["TV_EPG"] = str(guide)
        # Long enough to still be playing when the guide arrives.
        audio = self.root / "long.wav"
        with wave.open(str(audio), "wb") as output:
            output.setnchannels(1)
            output.setsampwidth(2)
            output.setframerate(8000)
            output.writeframes(bytes(8000 * 2 * 30))
        self.playlist.write_text(f'#EXTM3U\n#EXTINF:-1 group-title="Movies",Film (720p)\n{audio}\n')
        run = self.run_dir / "tv"
        # The guide comes in the background: wait for it to reach now.json.
        probe = self.script("guide.lua", f"""
local function read(name)
    local f = io.open({json.dumps(str(run))} .. '/' .. name)
    if not f then return '' end
    local s = f:read('*a') f:close() return s
end
local tries = 0
mp.register_event('file-loaded', function()
    local t t = mp.add_periodic_timer(0.1, function()
        tries = tries + 1
        if read('now.json'):find('programme', 1, true) or tries > 60 then
            t:kill()
            print('now ' .. read('now.json'))
            print('channels ' .. read('channels.json'))
            print('title ' .. mp.get_property('media-title'))
            mp.command('quit')
        end
    end)
end)
""")
        proc = self.play(extra=["--idle=yes", probe, "--msg-level=all=warn,tv=info,guide=info"])
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        out = {words[1]: words[2] for words in (line.split(" ", 2) for line in proc.stdout.splitlines())
               if words[0] == "[guide]" and len(words) == 3}
        data = json.loads(out["now"])
        self.assertEqual(data["programme"]["title"], "Evening <b>News</b>")
        self.assertEqual((data["programme"]["start"], data["next"]["title"]), (now - 600, "Weather"))
        self.assertEqual(json.loads(out["channels"])["channels"][0]["programme"], "Evening <b>News</b>")
        self.assertEqual(out["title"], "Film · Evening <b>News</b>")

    def test_languages_come_from_the_options_with_no_default(self):
        self.playlist.write_text(f'#EXTM3U\n#EXTINF:-1 group-title="Shahid - Drama",Show\n{self.audio}\n')
        now = self.run_dir / "tv" / "now.json"
        probe = self.script("now.lua", "mp.register_event('file-loaded', function()\n"
                            "  mp.add_timeout(0.2, function()\n"
                            f"    local f = io.open({json.dumps(str(now))}) print('now ' .. f:read('*a')) f:close()\n"
                            "    mp.command('quit')\n  end)\nend)\n")

        def language(options):
            proc = self.play(options, extra=["--idle=yes", probe, "--msg-level=all=warn,tv=info,now=info"])
            self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
            line = next(x for x in proc.stdout.splitlines() if x.startswith("[now] now "))
            return json.loads(line.removeprefix("[now] now ")).get("language")

        self.assertIsNone(language(""))
        self.assertEqual(language(",tv-default_language=Arabic"), "Arabic")
        self.assertEqual(language(",tv-languages=shahid:Arabic"), "Arabic")

    def test_channel_menu_without_uosc_opens_mpv_playlist_picker(self):
        options = subprocess.run(["mpv", "--list-options"], capture_output=True, text=True, check=False).stdout
        if "--load-select " not in options:
            self.skipTest("mpv before 0.39 has no select.lua to fall back to")
        picked = self.root / "picked"
        self.open_channel_menu("--load-select=no",
                               self.script("select.lua", "mp.add_key_binding(nil, 'select-playlist', function()\n"
                                           f"    io.open({json.dumps(str(picked))}, 'w'):close()\n"
                                           "    mp.command('quit')\nend)\n"))
        self.assertTrue(picked.exists())

    def test_mute_messages_set_rather_than_toggle(self):
        # Binding names double as script messages: a key binding named tv-mute once
        # turned "mute the other TV" into a toggle, so a second "a" unmuted it.
        probe = self.script("mute.lua", "mp.register_event('file-loaded', function()\n"
                            "  mp.commandv('script-message', 'tv-mute')\n"
                            "  mp.commandv('script-message', 'tv-mute')\n"
                            "  mp.add_timeout(0.3, function()\n"
                            "    print('mute ' .. tostring(mp.get_property_bool('mute')))\n"
                            "    mp.commandv('script-message', 'tv-unmute')\n"
                            "    mp.commandv('script-message', 'tv-unmute')\n"
                            "    mp.add_timeout(0.3, function()\n"
                            "      print('mute ' .. tostring(mp.get_property_bool('mute'))) mp.command('quit')\n"
                            "    end)\n  end)\nend)\n")
        proc = self.play(extra=["--idle=yes", probe, "--msg-level=all=warn,tv=info,mute=info"])
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        states = [x.split()[-1] for x in proc.stdout.splitlines() if x.startswith("[mute] mute ")]
        self.assertEqual(states, ["true", "false"])

    def test_corner_tv_leaves_the_main_tvs_state_alone(self):
        pip = self.run_dir / "tv" / "pip.json"
        probe = self.script("pip.lua", "mp.register_event('file-loaded', function()\n"
                            "  mp.add_timeout(0.2, function()\n"
                            f"    local f = io.open({json.dumps(str(pip))}) print('pip ' .. f:read('*a')) f:close()\n"
                            "    mp.command('quit')\n  end)\nend)\n")
        proc = self.play(",tv-pip=yes", extra=["--idle=yes", probe, "--msg-level=all=warn,tv=info,pip=info"])
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertIn("[pip] pip {", proc.stdout)
        self.assertFalse((self.state / "last").exists())
        self.assertFalse((self.state / "recent").exists())
        self.assertFalse((self.run_dir / "tv" / "now.json").exists())
        self.assertFalse(pip.exists())   # removed on quit

    def test_w_and_shift_enter_open_channels_in_the_corner_tv(self):
        # Clips long enough to still be playing when the keys arrive: the 0.1 s
        # fixture ends first and moves the playlist on.
        first, second = self.root / "one.wav", self.root / "two.wav"
        for path in (first, second):
            with wave.open(str(path), "wb") as output:
                output.setnchannels(1)
                output.setsampwidth(2)
                output.setframerate(8000)
                output.writeframes(bytes(8000 * 2 * 5))
        self.playlist.write_text(f"#EXTM3U\n#EXTINF:-1,One\n{first}\n#EXTINF:-1,Two\n{second}\n")
        calls = self.root / "calls"
        self.executable("fake-tv", f'#!/bin/sh\necho "$*" >> {calls}\n')
        event = json.dumps({"type": "activate", "value": str(second), "shift": True})
        plain = json.dumps({"type": "activate", "value": str(second), "shift": False})
        driver = self.script("corner.lua", "local done = false\n"
                             "mp.register_event('file-loaded', function()\n"
                             "  if done then return end done = true\n"
                             "  mp.commandv('keypress', 'w')\n"
                             f"  mp.commandv('script-message-to', 'tv', 'menu-event', {json.dumps(event)})\n"
                             "  mp.add_timeout(0.5, function()\n"
                             "    print('pos ' .. mp.get_property('playlist-pos'))\n"
                             f"    mp.commandv('script-message-to', 'tv', 'menu-event', {json.dumps(plain)})\n"
                             "  end)\n"
                             "  mp.add_timeout(1, function()\n"
                             "    print('pos ' .. mp.get_property('playlist-pos')) mp.command('quit')\n"
                             "  end)\nend)\n")
        proc = self.play(f",tv-launcher={self.bin / 'fake-tv'}",
                         extra=["--idle=yes", "--pause", driver, "--msg-level=all=warn,tv=info,corner=info"])
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        # w sends the playing channel (1), Shift+ENTER the row's (2); this TV stays on 1
        # until a plain ENTER plays the row here.
        self.assertEqual(sorted(calls.read_text().splitlines()), ["--pip 1", "--pip 2"])
        self.assertEqual([x.split()[-1] for x in proc.stdout.splitlines() if x.startswith("[corner] pos ")],
                         ["0", "1"])

    def test_remember_channel_uses_xdg_state(self):
        proc = self.play()
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertTrue((self.state / "last").is_file())
        self.assertEqual((self.state / "last").read_text(), str(self.audio) + "\n")
        self.assertFalse((self.home / ".local/state/tv/last").exists())

    def test_health_is_read_from_xdg_state(self):
        missing = str(self.root / "missing.wav")
        self.playlist.write_text(f"#EXTM3U\n#EXTINF:-1,Missing\n{missing}\n{self.audio}\n")
        self.state.mkdir(parents=True)
        (self.state / "health.json").write_text(json.dumps({missing: {"fails": 0}}))
        proc = self.play()
        self.assertIn("retrying once", proc.stdout + proc.stderr)
        # mpv can return 3 when an earlier playlist entry failed, even after playback succeeds.
        self.assertIn(proc.returncode, (0, 3), proc.stdout + proc.stderr)
        self.assertEqual((self.state / "last").read_text(), str(self.audio) + "\n")

    def test_resolved_channel_plays_signed_link_and_remembers_playlist_url(self):
        stale = f"{self.audio}?expired"
        source = self.root / "signed.m3u"
        source.write_text(f"#EXTM3U\n{self.audio}\n")
        self.playlist.write_text(f'#EXTM3U\n#EXTINF:-1 tv-resolve="{source.as_uri()}",Signed\n{stale}\n')
        proc = self.play()
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertEqual((self.state / "last").read_text(), stale + "\n")

    def test_empty_xdg_state_falls_back_and_explicit_script_option_wins(self):
        proc = self.play(env=dict(self.env, XDG_STATE_HOME=""))
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual((self.home / ".local/state/tv/last").read_text(), str(self.audio) + "\n")
        custom = self.root / "custom-last"
        proc = self.play(",tv-state_file=" + str(custom))
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(custom.read_text(), str(self.audio) + "\n")


class PluginTests(unittest.TestCase):
    PLUGIN = ROOT / ".config/omarchy/plugins/eyad.tv"

    def test_manifest_entry_point_exists(self):
        manifest = json.loads((self.PLUGIN / "manifest.json").read_text())
        self.assertEqual(manifest["id"], "eyad.tv")
        for entry in manifest["entryPoints"].values():
            self.assertTrue((self.PLUGIN / entry).is_file(), entry)

    def test_catalogs_cover_every_string_the_widget_uses(self):
        import re
        qml = (self.PLUGIN / "BarWidget.qml").read_text()
        used = {k for k in re.findall(r'strings\.tn?\("([^"]+)"', qml) if not k.endswith(".")}
        en = json.loads((self.PLUGIN / "i18n/en.json").read_text())
        self.assertFalse(used - set(en), "missing from en.json")
        categories = re.findall(r"\{ '([^']+)', \{", (LUA / "channels.lua").read_text()) + ["Other"]
        self.assertFalse({"category." + c for c in categories} - set(en), "categories missing from en.json")
        for catalog in sorted((self.PLUGIN / "i18n").glob("*.json")):
            with self.subTest(catalog=catalog.name):
                strings = json.loads(catalog.read_text())
                self.assertFalse(set(strings) - set(en), "keys en.json doesn't have")
                for key, value in strings.items():
                    if isinstance(value, dict):
                        self.assertIn("other", value, key)
                    for text in value.values() if isinstance(value, dict) else [value]:
                        # same %n placeholders as English (Arabic's "zero"/"one"/"two" may drop the number)
                        self.assertLessEqual(set(re.findall(r"%\d", text)),
                                             set(re.findall(r"%\d", json.dumps(en[key]))), key)

    def test_untrusted_text_is_never_rich_text(self):
        """Channel and programme names come from playlists and guides: every Text is PlainText."""
        import re
        qml = (self.PLUGIN / "BarWidget.qml").read_text()
        for block in re.findall(r"\bText \{.*?\n\s*\}", qml, re.S):
            self.assertIn("textFormat: Text.PlainText", block)


if __name__ == "__main__":
    unittest.main()
