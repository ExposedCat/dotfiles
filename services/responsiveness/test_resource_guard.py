import importlib.machinery
import importlib.util
import tempfile
import unittest
from pathlib import Path


SCRIPT_PATH = Path(__file__).resolve().parent / "dotfiles-resource-guard"
LOADER = importlib.machinery.SourceFileLoader("dotfiles_resource_guard", str(SCRIPT_PATH))
SPEC = importlib.util.spec_from_loader("dotfiles_resource_guard", LOADER)
guard = importlib.util.module_from_spec(SPEC)
import sys
sys.modules["dotfiles_resource_guard"] = guard
LOADER.exec_module(guard)


def make_proc(
    proc_root: Path,
    pid: int,
    comm: str,
    cgroup: str,
    rss_kib: int,
    drm_clients: list[tuple[str, str, int, int]] | None = None,
    oom_adj: int = 200,
) -> None:
    pdir = proc_root / str(pid)
    (pdir / "fdinfo").mkdir(parents=True, exist_ok=True)
    (pdir / "comm").write_text(f"{comm}\n", encoding="utf-8")
    (pdir / "cgroup").write_text(f"0::{cgroup}\n", encoding="utf-8")
    (pdir / "status").write_text(f"Name:\t{comm}\nVmRSS:\t{rss_kib} kB\n", encoding="utf-8")
    (pdir / "oom_score_adj").write_text(f"{oom_adj}\n", encoding="utf-8")
    for idx, (pdev, cid, vram_kib, gtt_kib) in enumerate(drm_clients or []):
        (pdir / "fdinfo" / str(idx)).write_text(
            f"drm-pdev:\t{pdev}\n"
            f"drm-client-id:\t{cid}\n"
            f"drm-memory-vram:\t{vram_kib} KiB\n"
            f"drm-memory-gtt:\t{gtt_kib} KiB\n",
            encoding="utf-8",
        )


class ResourceGuardTests(unittest.TestCase):
    def test_cgroup_tier_classification(self) -> None:
        self.assertEqual(guard.classify_cgroup("/system.slice/systemd-oomd.service"), guard.Tier.PROTECTED)
        self.assertEqual(
            guard.classify_cgroup("/user.slice/user-1000.slice/user@1000.service/session.slice/wayland-wm@hyprland.desktop.service"),
            guard.Tier.PROTECTED,
        )
        self.assertEqual(
            guard.classify_cgroup("/user.slice/user-1000.slice/user@1000.service/app.slice/oo7-daemon.service"),
            guard.Tier.PROTECTED,
        )
        self.assertEqual(
            guard.classify_cgroup("/user.slice/user-1000.slice/user@1000.service/app.slice/app-graphical.slice/app-flatpak-org.telegram.desktop.scope"),
            guard.Tier.TIER2,
        )
        self.assertEqual(
            guard.classify_cgroup("/user.slice/user-1000.slice/user@1000.service/user.slice/libpod-dev.scope/container"),
            guard.Tier.TIER1,
        )
        self.assertEqual(
            guard.classify_cgroup("/user.slice/user-1000.slice/user@1000.service/app.slice/flatpak-session-helper.service"),
            guard.Tier.TIER1,
        )
        self.assertEqual(
            guard.classify_cgroup("/user.slice/user-1000.slice/user@1000.service/waytubertest.slice/run-1.scope"),
            guard.Tier.TIER1,
        )

    def test_gtt_exhaustion_kills_low_rss_gpu_hog_not_telegram_or_chrome(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            proc_root = Path(tmp)
            make_proc(
                proc_root,
                4172,
                "Hyprland",
                "/user.slice/user-1000.slice/user@1000.service/session.slice/wayland-wm@hyprland.desktop.service",
                rss_kib=150 * 1024,
                drm_clients=[("0000:03:00.0", "1", 400 * 1024, 300 * 1024)],
            )
            make_proc(
                proc_root,
                80163,
                "Telegram",
                "/user.slice/user-1000.slice/user@1000.service/app.slice/app-graphical.slice/app-flatpak-org.telegram.desktop.scope",
                rss_kib=750 * 1024,
                drm_clients=[("0000:03:00.0", "2", 100 * 1024, 50 * 1024)],
            )
            make_proc(
                proc_root,
                875053,
                "chrome",
                "/user.slice/user-1000.slice/user@1000.service/app.slice/local-infra-lampac.service/container",
                rss_kib=16,
            )
            make_proc(
                proc_root,
                16509,
                "bench",
                "/user.slice/user-1000.slice/user@1000.service/user.slice/libpod-dev.scope/container",
                rss_kib=82 * 1024,
                drm_clients=[
                    ("0000:03:00.0", "9", 1024 * 1024, 12 * 1024 * 1024),
                    ("0000:03:00.0", "9", 1024 * 1024, 12 * 1024 * 1024),
                ],
            )

            mem = guard.MemInfo(total=32 * guard.GIB, available=4 * guard.GIB, swap_total=16 * guard.GIB, swap_free=14 * guard.GIB)
            cards = [guard.GpuCard("card1", vram_total=16 * guard.GIB, vram_used=14 * guard.GIB, gtt_total=16 * guard.GIB, gtt_used=13 * guard.GIB)]
            event = guard.evaluate_pressure(mem, cards)
            self.assertIsNotNone(event)
            self.assertEqual(event.kind, "gtt")
            self.assertFalse(event.allow_tier2)

            procs = guard.scan_processes(proc_root, self_pid=999999)
            victim = guard.select_victim(event, procs)
            self.assertIsNotNone(victim)
            self.assertEqual(victim.pid, 16509)
            self.assertEqual(victim.gtt_bytes, 12 * guard.GIB)

    def test_heavy_game_in_graphical_slice_not_killed_for_high_vram(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            proc_root = Path(tmp)
            make_proc(
                proc_root,
                50000,
                "game.exe",
                "/user.slice/user-1000.slice/user@1000.service/app.slice/app-graphical.slice/game.scope",
                rss_kib=10 * 1024 * 1024,
                drm_clients=[("0000:03:00.0", "5", 15500 * 1024, 2500 * 1024)],
            )
            mem = guard.MemInfo(total=32 * guard.GIB, available=12 * guard.GIB, swap_total=16 * guard.GIB, swap_free=16 * guard.GIB)
            cards = [guard.GpuCard("card1", vram_total=16 * guard.GIB, vram_used=15700 * guard.MIB, gtt_total=6 * guard.GIB, gtt_used=2500 * guard.MIB)]
            event = guard.evaluate_pressure(mem, cards)
            self.assertIsNotNone(event)
            self.assertEqual(event.kind, "vram")
            self.assertFalse(event.allow_tier2)

            procs = guard.scan_processes(proc_root, self_pid=999999)
            self.assertIsNone(guard.select_victim(event, procs))

    def test_combined_gtt_and_ram_squeeze_fires_before_gtt_full(self) -> None:
        mem = guard.MemInfo(total=32 * guard.GIB, available=4000 * guard.MIB, swap_total=32 * guard.GIB, swap_free=28 * guard.GIB)
        cards = [guard.GpuCard("card1", vram_total=16 * guard.GIB, vram_used=12 * guard.GIB, gtt_total=16 * guard.GIB, gtt_used=7 * guard.GIB)]
        event = guard.evaluate_pressure(mem, cards)
        self.assertIsNotNone(event)
        self.assertEqual(event.kind, "gtt")
        self.assertFalse(event.allow_tier2)

    def test_tier2_fallback_only_fires_on_critical_emergency_and_spares_session(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            proc_root = Path(tmp)
            make_proc(
                proc_root,
                4172,
                "Hyprland",
                "/user.slice/user-1000.slice/user@1000.service/session.slice/wayland-wm@hyprland.desktop.service",
                rss_kib=400 * 1024,
                drm_clients=[("0000:03:00.0", "1", 400 * 1024, 200 * 1024)],
            )
            make_proc(
                proc_root,
                55000,
                "runaway-browser",
                "/user.slice/user-1000.slice/user@1000.service/app.slice/app-graphical.slice/browser.scope",
                rss_kib=20 * 1024 * 1024,
            )
            mem_warn = guard.MemInfo(total=32 * guard.GIB, available=2500 * guard.MIB, swap_total=16 * guard.GIB, swap_free=10 * guard.GIB)
            event_warn = guard.evaluate_pressure(mem_warn, [])
            self.assertIsNotNone(event_warn)
            self.assertFalse(event_warn.allow_tier2)
            procs = guard.scan_processes(proc_root, self_pid=999999)
            self.assertIsNone(guard.select_victim(event_warn, procs))

            mem_crit = guard.MemInfo(total=32 * guard.GIB, available=1000 * guard.MIB, swap_total=16 * guard.GIB, swap_free=10 * guard.GIB)
            event_crit = guard.evaluate_pressure(mem_crit, [])
            self.assertIsNotNone(event_crit)
            self.assertTrue(event_crit.allow_tier2)
            victim = guard.select_victim(event_crit, procs)
            self.assertIsNotNone(victim)
            self.assertEqual(victim.pid, 55000)

    def test_housekeeping_protects_session_and_contains_rogue_slice(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            proc_root = root / "proc"
            cg_root = root / "cgroup"
            user_svc = cg_root / "user.slice/user-1000.slice/user@1000.service"
            session = user_svc / "session.slice/wayland-wm@hyprland.desktop.service"
            workload = user_svc / "user.slice/libpod-dev.scope"
            rogue = user_svc / "waytubertest.slice"
            for d in (session, workload, rogue):
                d.mkdir(parents=True, exist_ok=True)
            (session / "cgroup.procs").write_text("4172\n", encoding="utf-8")
            (workload / "cgroup.procs").write_text("16509\n", encoding="utf-8")
            (rogue / "cgroup.procs").write_text("88888\n", encoding="utf-8")
            for f in ("cpuset.cpus", "memory.high", "memory.max", "memory.swap.max", "dmem.max"):
                (rogue / f).write_text("max\n", encoding="utf-8")

            make_proc(proc_root, 4172, "Hyprland", "/user.slice/user-1000.slice/user@1000.service/session.slice/wayland-wm@hyprland.desktop.service", 100, oom_adj=200)
            make_proc(proc_root, 16509, "bench", "/user.slice/user-1000.slice/user@1000.service/user.slice/libpod-dev.scope", 100, oom_adj=200)
            make_proc(proc_root, 88888, "rogue", "/user.slice/user-1000.slice/user@1000.service/waytubertest.slice", 100, oom_adj=200)

            guard.enforce_housekeeping(
                proc_root=proc_root,
                cgroup_root=cg_root,
                workload_cpus="1-5,7-11",
                dmem_regions={"drm/0000:03:00.0/vram": 16 * guard.GIB},
                mem_total=32 * guard.GIB,
            )

            self.assertEqual((proc_root / "4172/oom_score_adj").read_text(encoding="utf-8").strip(), "-500")
            self.assertEqual((proc_root / "16509/oom_score_adj").read_text(encoding="utf-8").strip(), "500")
            self.assertEqual((proc_root / "88888/oom_score_adj").read_text(encoding="utf-8").strip(), "500")
            self.assertEqual((rogue / "cpuset.cpus").read_text(encoding="utf-8").strip(), "1-5,7-11")
            self.assertEqual((rogue / "memory.max").read_text(encoding="utf-8").strip(), str(16 * guard.GIB))
            self.assertEqual((rogue / "dmem.max").read_text(encoding="utf-8").strip(), f"drm/0000:03:00.0/vram {12 * guard.GIB}")


if __name__ == "__main__":
    unittest.main()
