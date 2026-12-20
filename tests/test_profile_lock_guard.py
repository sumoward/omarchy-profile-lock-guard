"""Unit and integration tests for omarchy-profile-lock-guard."""

from __future__ import annotations

import errno
import importlib.machinery
import importlib.util
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parent.parent
SCRIPT_PATH = REPO_ROOT / "omarchy-profile-lock-guard"


def load_module():
    loader = importlib.machinery.SourceFileLoader("omarchy_profile_lock_guard", str(SCRIPT_PATH))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    assert spec is not None
    module = importlib.util.module_from_spec(spec)
    sys.modules[loader.name] = module
    loader.exec_module(module)
    return module


plg = load_module()


class ParseLockTargetTests(unittest.TestCase):
    def test_standard_hostname(self) -> None:
        self.assertEqual(plg.parse_lock_target("oldhost-10880"), ("oldhost", 10880))

    def test_hyphenated_hostname(self) -> None:
        self.assertEqual(plg.parse_lock_target("my-old-vm-01-4242"), ("my-old-vm-01", 4242))

    def test_invalid_targets(self) -> None:
        for bad in ("", "nohyphen", "-123", "host-", "host-abc", "host-0"):
            self.assertIsNone(plg.parse_lock_target(bad), f"Expected None for {bad!r}")


class NetworkFsDetectionTests(unittest.TestCase):
    def test_detects_longest_matching_mount(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            mounts = Path(tmp) / "mounts"
            local_dir = Path(tmp) / "local" / "chrome"
            nfs_dir = Path(tmp) / "nfs_home" / "chrome"
            local_dir.mkdir(parents=True)
            nfs_dir.mkdir(parents=True)

            resolved_tmp = Path(tmp).resolve()
            gluster_dir = Path(tmp) / "gluster_home" / "chrome"
            gluster_dir.mkdir(parents=True)
            mounts.write_text(
                f"/dev/sda1 / ext4 rw 0 0\n"
                f"nas:/export/home {resolved_tmp}/nfs_home nfs4 rw 0 0\n"
                f"vol1:/home {resolved_tmp}/gluster_home fuse.glusterfs rw 0 0\n",
                encoding="utf-8",
            )
            self.assertFalse(plg.is_path_on_network_fs(local_dir, mounts_file=mounts))
            self.assertTrue(plg.is_path_on_network_fs(nfs_dir, mounts_file=mounts))
            self.assertTrue(plg.is_path_on_network_fs(gluster_dir, mounts_file=mounts))


class ScanAndUnlockTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.home = self.root / "home"
        self.xdg_config = self.home / ".config"
        self.xdg_state = self.home / ".local" / "state"
        self.xdg_config.mkdir(parents=True)
        self.xdg_state.mkdir(parents=True)
        self.mounts = self.root / "mounts"
        self.mounts.write_text("/dev/sda1 / ext4 rw 0 0\n", encoding="utf-8")

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def _make_profile(
        self,
        rel_path: str,
        lock_target: str,
        *,
        base: Path | None = None,
        add_dangling_socket: bool = True,
        add_cookie: bool = True,
    ) -> Path:
        root = base if base is not None else self.xdg_config
        pdir = root / rel_path
        pdir.mkdir(parents=True, exist_ok=True)
        os.symlink(lock_target, pdir / "SingletonLock")
        if add_dangling_socket:
            os.symlink("/tmp/nonexistent-chromium-sock/SingletonSocket", pdir / "SingletonSocket")
        if add_cookie:
            os.symlink("1234567890", pdir / "SingletonCookie")
        return pdir

    def test_discovers_level1_level2_flatpak_and_extra_dirs(self) -> None:
        chrome = self._make_profile("google-chrome", "old-laptop-10880")
        brave = self._make_profile("BraveSoftware/Brave-Browser", "old-laptop-2222")
        flatpak = self._make_profile(
            ".var/app/com.google.Chrome/config/google-chrome",
            "cloned-vm-3333",
            base=self.home,
        )
        extra = self._make_profile("custom-browser", "restored-host-4444", base=self.root / "extra")

        # Local-host lock must NOT be flagged
        self._make_profile("chromium", "current-host-9999")

        # Regular file named SingletonLock must NOT be flagged
        reg_dir = self.xdg_config / "not-a-symlink"
        reg_dir.mkdir()
        (reg_dir / "SingletonLock").write_text("old-laptop-111", encoding="utf-8")

        stale = plg.scan_profiles(
            xdg_config=self.xdg_config,
            home=self.home,
            include_flatpak=True,
            extra_dirs=[str(extra)],
            current_host="current-host",
            mounts_file=self.mounts,
        )
        found_dirs = {item.profile_dir for item in stale}
        self.assertEqual(found_dirs, {str(chrome), str(brave), str(flatpak), str(extra)})

        by_dir = {item.profile_dir: item for item in stale}
        self.assertEqual(by_dir[str(chrome)].app_name, "Google Chrome")
        self.assertEqual(by_dir[str(brave)].app_name, "Brave")
        self.assertEqual(by_dir[str(chrome)].lock_host, "old-laptop")
        self.assertEqual(by_dir[str(chrome)].lock_pid, 10880)

    def test_ignores_live_flatpak_app_even_with_unreachable_sandbox_socket(self) -> None:
        flatpak = self._make_profile(
            ".var/app/com.google.Chrome/config/google-chrome",
            "old-host-3333",
            base=self.home,
        )
        rt = self.root / "runtime"
        inst = rt / ".flatpak" / "12345"
        inst.mkdir(parents=True)
        (inst / "info").write_text("[Application]\nname=com.google.Chrome\n", encoding="utf-8")
        (inst / "bwrapinfo.json").write_text(json.dumps({"child-pid": os.getpid()}), encoding="utf-8")

        with mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": str(rt)}, clear=False):
            with mock.patch.object(plg.shutil, "which", return_value=None):
                stale = plg.scan_profiles(
                    xdg_config=self.xdg_config,
                    home=self.home,
                    include_flatpak=True,
                    current_host="current-host",
                    mounts_file=self.mounts,
                )
        self.assertEqual(stale, [])
        self.assertTrue(os.path.islink(flatpak / "SingletonLock"))

        # Leftover instance metadata with a dead child-pid must NOT hide a stale lock.
        (inst / "bwrapinfo.json").write_text(json.dumps({"child-pid": 2147483647}), encoding="utf-8")
        with mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": str(rt)}, clear=False):
            with mock.patch.object(plg.shutil, "which", return_value=None):
                stale_after = plg.scan_profiles(
                    xdg_config=self.xdg_config,
                    home=self.home,
                    include_flatpak=True,
                    current_host="current-host",
                    mounts_file=self.mounts,
                )
        self.assertEqual(len(stale_after), 1)
        self.assertEqual(stale_after[0].profile_dir, str(flatpak))

    def test_ignores_live_unix_socket(self) -> None:
        chrome = self._make_profile(
            "google-chrome",
            "old-laptop-10880",
            add_dangling_socket=False,
        )
        sock_file = self.root / "live.sock"
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        try:
            srv.bind(str(sock_file))
            srv.listen(1)
            os.symlink(str(sock_file), chrome / "SingletonSocket")

            self.assertTrue(plg.is_singleton_socket_live(chrome))
            stale = plg.scan_profiles(
                xdg_config=self.xdg_config,
                home=self.home,
                current_host="current-host",
                mounts_file=self.mounts,
            )
            self.assertEqual(stale, [])

            res = plg.unlock_profile(
                chrome,
                mode="remove",
                current_host="current-host",
                xdg_config=self.xdg_config,
                home=self.home,
                mounts_file=self.mounts,
            )
            self.assertFalse(res["ok"])
            self.assertTrue(os.path.islink(chrome / "SingletonLock"))
        finally:
            srv.close()

    def test_unlock_is_report_only_and_never_modifies_singleton_symlinks(self) -> None:
        chrome = self._make_profile("google-chrome", "old-laptop-10880")
        keep_file = chrome / "Preferences"
        keep_file.write_text("{}", encoding="utf-8")

        for mode in ("report", "remove", "repoint"):
            res = plg.unlock_profile(
                chrome,
                mode=mode,
                current_host="current-host",
                xdg_config=self.xdg_config,
                home=self.home,
                mounts_file=self.mounts,
            )
            self.assertTrue(res["ok"])
            self.assertTrue(res["report_only"])
            self.assertTrue(res["dry_run"])
            self.assertEqual(res["mode"], "report")
            self.assertEqual(set(res["affected_files"]), {"SingletonLock", "SingletonSocket", "SingletonCookie"})
            self.assertIn("rm -f --", res["manual_command"])
            self.assertEqual(os.readlink(chrome / "SingletonLock"), "old-laptop-10880")
            for name in plg.SINGLETON_FILES:
                self.assertTrue(os.path.islink(chrome / name))
        self.assertTrue(keep_file.exists())

    def test_unlock_blocks_network_fs_unless_forced(self) -> None:
        chrome = self._make_profile("google-chrome", "old-laptop-10880")
        nfs_mounts = self.root / "nfs_mounts"
        nfs_mounts.write_text(f"nas:/home {self.home.resolve()} nfs4 rw 0 0\n", encoding="utf-8")

        blocked = plg.unlock_profile(
            chrome,
            mode="report",
            allow_shared_fs=False,
            current_host="current-host",
            xdg_config=self.xdg_config,
            home=self.home,
            mounts_file=nfs_mounts,
        )
        self.assertFalse(blocked["ok"])
        self.assertIn("network filesystem", blocked["reason"])
        self.assertTrue(os.path.islink(chrome / "SingletonLock"))

        forced = plg.unlock_profile(
            chrome,
            mode="report",
            allow_shared_fs=True,
            current_host="current-host",
            xdg_config=self.xdg_config,
            home=self.home,
            mounts_file=nfs_mounts,
        )
        self.assertTrue(forced["ok"])
        self.assertTrue(forced["report_only"])
        self.assertIn("rm -f --", forced["manual_command"])
        # Still report-only: never removes symlinks on disk.
        self.assertTrue(os.path.islink(chrome / "SingletonLock"))

    def test_unreadable_mounts_file_fails_safe_and_blocks_unlock(self) -> None:
        chrome = self._make_profile("google-chrome", "old-laptop-10880")
        missing_mounts = self.root / "does-not-exist-mounts"

        self.assertTrue(plg.is_path_on_network_fs(chrome, mounts_file=missing_mounts))
        blocked = plg.unlock_profile(
            chrome,
            mode="remove",
            allow_shared_fs=False,
            current_host="current-host",
            xdg_config=self.xdg_config,
            home=self.home,
            mounts_file=missing_mounts,
        )
        self.assertFalse(blocked["ok"])
        self.assertTrue(os.path.islink(chrome / "SingletonLock"))

    def test_inaccessible_socket_metadata_is_treated_as_live_and_skipped(self) -> None:
        chrome = self._make_profile("google-chrome", "old-laptop-10880")

        def fail_stat(path: str, *args, **kwargs):
            raise PermissionError(errno.EACCES, "Permission denied", path)

        with mock.patch.object(plg.os, "stat", side_effect=fail_stat):
            self.assertTrue(plg.is_singleton_socket_live(chrome))
            res = plg.unlock_profile(
                chrome,
                mode="remove",
                current_host="current-host",
                xdg_config=self.xdg_config,
                home=self.home,
                mounts_file=self.mounts,
            )
            self.assertFalse(res["ok"])
            self.assertTrue(os.path.islink(chrome / "SingletonLock"))

    def test_unlock_skips_when_lock_replaced_during_inspection(self) -> None:
        chrome = self._make_profile("google-chrome", "old-laptop-10880")
        lock_path = chrome / "SingletonLock"
        real_inspect = plg.inspect_lock

        def racing_inspect(*args, **kwargs):
            stale = real_inspect(*args, **kwargs)
            # Simulate a newly started local browser replacing SingletonLock right after inspection.
            tmp = chrome / ".new-lock"
            os.symlink("current-host-4242", tmp)
            os.replace(tmp, lock_path)
            return stale

        with mock.patch.object(plg, "inspect_lock", side_effect=racing_inspect):
            res = plg.unlock_profile(
                chrome,
                mode="report",
                current_host="current-host",
                xdg_config=self.xdg_config,
                home=self.home,
                mounts_file=self.mounts,
            )
            self.assertFalse(res["ok"])
            self.assertTrue(res["report_only"])
            self.assertEqual(os.readlink(lock_path), "current-host-4242")
            self.assertTrue(os.path.islink(chrome / "SingletonSocket"))
            self.assertTrue(os.path.islink(chrome / "SingletonCookie"))


class CliAndServiceTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.env = os.environ.copy()
        self.env["HOME"] = str(self.root / "home")
        self.env["XDG_CONFIG_HOME"] = str(self.root / "home" / ".config")
        self.env["XDG_STATE_HOME"] = str(self.root / "home" / ".local" / "state")
        Path(self.env["XDG_CONFIG_HOME"]).mkdir(parents=True)
        Path(self.env["XDG_STATE_HOME"]).mkdir(parents=True)

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def _run_cli(self, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(SCRIPT_PATH), *args],
            env=self.env,
            capture_output=True,
            text=True,
            check=False,
        )

    def test_status_scan_and_report_only_unlock_cli_roundtrip(self) -> None:
        chrome = Path(self.env["XDG_CONFIG_HOME"]) / "google-chrome"
        chrome.mkdir(parents=True)
        os.symlink("different-old-host-7777", chrome / "SingletonLock")

        st = self._run_cli("status", "--json")
        self.assertEqual(st.returncode, 0, st.stderr)
        data = json.loads(st.stdout)
        self.assertEqual(data["mode"], "alert")
        self.assertEqual(data["stale_count"], 1)
        self.assertEqual(data["stale_locks"][0]["lock_host"], "different-old-host")
        self.assertIn("rm -f --", data["stale_locks"][0]["manual_command"])

        ul = self._run_cli("unlock", "--all", "--json")
        self.assertEqual(ul.returncode, 0, ul.stderr)
        ul_data = json.loads(ul.stdout)
        self.assertTrue(ul_data["report_only"])
        self.assertEqual(ul_data["unlocked"], 0)
        self.assertEqual(len(ul_data["results"]), 1)
        self.assertIn("rm -f --", ul_data["results"][0]["manual_command"])
        # Symlink must remain untouched on disk.
        self.assertTrue(os.path.islink(chrome / "SingletonLock"))

    def test_set_config_toggle_persists_and_rejects_destructive_modes(self) -> None:
        r1 = self._run_cli("set-config", "notify", "toggle")
        self.assertEqual(r1.returncode, 0, r1.stderr)
        st = self._run_cli("status", "--json")
        self.assertFalse(json.loads(st.stdout)["notify"])

        r2 = self._run_cli("set-config", "auto_unlock", "true")
        self.assertEqual(r2.returncode, 2)

        r3 = self._run_cli("set-config", "unlock_mode", "repoint")
        self.assertEqual(r3.returncode, 2)

        r4 = self._run_cli("set-config", "unlock_mode", "report")
        self.assertEqual(r4.returncode, 0, r4.stderr)
        st2 = self._run_cli("status", "--json")
        self.assertEqual(json.loads(st2.stdout)["unlock_mode"], "report")
        self.assertFalse(json.loads(st2.stdout)["auto_unlock"])

    def test_build_service_unit_quotes_spaced_paths(self) -> None:
        unit = plg.build_service_unit(Path("/home/my user/bin/omarchy-profile-lock-guard"))
        self.assertIn('ExecStart="/home/my user/bin/omarchy-profile-lock-guard" watch', unit)

    def test_install_service_enable_stops_standalone_daemon_first(self) -> None:
        events: list[str] = []

        def fake_stop() -> None:
            events.append("stop-standalone")

        def fake_run(cmd, **_kwargs):
            events.append(" ".join(cmd))
            if "is-active" in cmd:
                return subprocess.CompletedProcess(cmd, 3)
            return subprocess.CompletedProcess(cmd, 0)

        with mock.patch.dict(os.environ, self.env, clear=False):
            with mock.patch.object(plg.shutil, "which", return_value="/usr/bin/systemctl"):
                with mock.patch.object(plg, "_stop_standalone_daemon", side_effect=fake_stop):
                    with mock.patch.object(plg.subprocess, "run", side_effect=fake_run):
                        rc = plg.main(["install-service", "--enable"])
                        self.assertEqual(rc, 0)

        self.assertIn("stop-standalone", events)
        enable_idx = next(i for i, e in enumerate(events) if "enable --now" in e)
        self.assertLess(events.index("stop-standalone"), enable_idx)

    def test_install_and_uninstall_service_respects_ownership_and_failed_stop(self) -> None:
        with mock.patch.dict(os.environ, self.env, clear=False):
            unit_path = plg.get_service_path()
            unit_path.parent.mkdir(parents=True, exist_ok=True)
            unit_path.write_text("[Unit]\nDescription=User owned\n", encoding="utf-8")

            # Refuse to overwrite unmanaged unit
            rc = plg.main(["install-service"])
            self.assertEqual(rc, 1)

            # Refuse to remove unmanaged unit
            rc = plg.main(["uninstall-service"])
            self.assertEqual(rc, 1)
            self.assertTrue(unit_path.exists())

            unit_path.unlink()

            # Install managed unit cleanly (mocking systemctl absent)
            with mock.patch.object(plg.shutil, "which", return_value=None):
                rc = plg.main(["install-service"])
                self.assertEqual(rc, 0)
                self.assertTrue(plg.is_service_installed())

            # Failed systemctl disable --now must preserve the unit file
            failed_proc = subprocess.CompletedProcess(["systemctl"], 1)
            with mock.patch.object(plg.shutil, "which", return_value="/usr/bin/systemctl"):
                with mock.patch.object(plg.subprocess, "run", return_value=failed_proc):
                    rc = plg.main(["uninstall-service"])
                    self.assertEqual(rc, 1)
                    self.assertTrue(unit_path.exists())

            # Successful uninstall removes managed unit
            ok_proc = subprocess.CompletedProcess(["systemctl"], 0)
            with mock.patch.object(plg.shutil, "which", return_value="/usr/bin/systemctl"):
                with mock.patch.object(plg.subprocess, "run", return_value=ok_proc):
                    rc = plg.main(["uninstall-service"])
                    self.assertEqual(rc, 0)
                    self.assertFalse(unit_path.exists())

    def test_scan_notify_spawns_detached_helper_that_survives_exit(self) -> None:
        chrome = Path(self.env["XDG_CONFIG_HOME"]) / "google-chrome"
        chrome.mkdir(parents=True)
        os.symlink("old-host-8888", chrome / "SingletonLock")

        spawned: list[list[str]] = []

        def fake_popen(cmd, **_kwargs):
            spawned.append(list(cmd))
            return mock.MagicMock()

        with mock.patch.dict(os.environ, self.env, clear=False):
            with mock.patch.object(plg.subprocess, "Popen", side_effect=fake_popen):
                rc = plg.main(["scan", "--notify", "--json"])
                self.assertEqual(rc, 0)

        self.assertEqual(len(spawned), 1)
        self.assertIn("notify-lock", spawned[0])
        self.assertIn(str(chrome), spawned[0])

    def test_notification_is_report_only_and_never_unlinks_profile(self) -> None:
        chrome = Path(self.env["XDG_CONFIG_HOME"]) / "google-chrome"
        chrome.mkdir(parents=True)
        os.symlink("old-host-5555", chrome / "SingletonLock")

        lock = plg.StaleLock(
            profile_dir=str(chrome),
            app_name="Google Chrome",
            lock_target="old-host-5555",
            lock_host="old-host",
            lock_pid=5555,
            current_host=socket.gethostname(),
            shared_fs=False,
            singleton_files=["SingletonLock"],
        )

        seen_cmds: list[list[str]] = []

        def fake_run(cmd, **_kwargs):
            seen_cmds.append(list(cmd))
            return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")

        with mock.patch.object(plg.shutil, "which", side_effect=lambda name: f"/usr/bin/{name}" if name == "notify-send" else None):
            with mock.patch.object(plg.subprocess, "run", side_effect=fake_run):
                plg._handle_notification_action(lock, mode="remove")

        self.assertTrue(os.path.islink(chrome / "SingletonLock"))
        self.assertEqual(len(seen_cmds), 1)
        self.assertFalse(any(arg.startswith("--action=") for arg in seen_cmds[0]))
        self.assertIn("rm -f --", seen_cmds[0][-1])

    def test_shared_fs_omits_manual_command_in_report_and_notification(self) -> None:
        chrome = Path(self.env["XDG_CONFIG_HOME"]) / "google-chrome"
        chrome.mkdir(parents=True)
        os.symlink("desktop-host-5555", chrome / "SingletonLock")

        lock = plg.StaleLock(
            profile_dir=str(chrome),
            app_name="Google Chrome",
            lock_target="desktop-host-5555",
            lock_host="desktop-host",
            lock_pid=5555,
            current_host=socket.gethostname(),
            shared_fs=True,
            singleton_files=["SingletonLock"],
        )
        self.assertIsNone(lock.to_dict()["manual_command"])

        seen_cmds: list[list[str]] = []

        def fake_run(cmd, **_kwargs):
            seen_cmds.append(list(cmd))
            return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")

        with mock.patch.object(plg.shutil, "which", side_effect=lambda name: f"/usr/bin/{name}" if name == "notify-send" else None):
            with mock.patch.object(plg.subprocess, "run", side_effect=fake_run):
                plg._handle_notification_action(lock)

        self.assertEqual(len(seen_cmds), 1)
        self.assertNotIn("rm -f --", seen_cmds[0][-1])
        self.assertIn("desktop-host", seen_cmds[0][-1])

    def test_install_service_enable_restarts_already_active_service(self) -> None:
        calls: list[list[str]] = []

        def fake_run(cmd, **_kwargs):
            calls.append(list(cmd))
            return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")

        with mock.patch.dict(os.environ, self.env, clear=False):
            with mock.patch.object(plg.shutil, "which", return_value="/usr/bin/systemctl"):
                with mock.patch.object(plg, "is_service_active", return_value=True):
                    with mock.patch.object(plg.subprocess, "run", side_effect=fake_run):
                        rc = plg.cmd_install_service(plg.argparse.Namespace(enable=True, program=None))
                        self.assertEqual(rc, 0)

        self.assertIn(["systemctl", "--user", "daemon-reload"], calls)
        self.assertIn(["systemctl", "--user", "enable", plg.SERVICE_NAME], calls)
        self.assertIn(["systemctl", "--user", "restart", plg.SERVICE_NAME], calls)

    def test_install_service_rejects_missing_program_without_touching_unit(self) -> None:
        unit_path = Path(self.env["XDG_CONFIG_HOME"]) / "systemd" / "user" / plg.SERVICE_NAME
        with mock.patch.dict(os.environ, self.env, clear=False):
            rc = plg.cmd_install_service(
                plg.argparse.Namespace(enable=True, program="/nonexistent/omarchy-profile-lock-guard")
            )
            self.assertEqual(rc, 1)
            self.assertFalse(unit_path.exists())


if __name__ == "__main__":
    unittest.main()
