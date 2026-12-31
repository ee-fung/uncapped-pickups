"""uncapped_pickups.py 的标准库 unittest 测试套件。"""

from __future__ import annotations

import ast
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True

REPO_ROOT = Path(__file__).resolve().parent.parent
if str(REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(REPO_ROOT))

import uncapped_pickups as u

try:
    import yaml
except ImportError:
    yaml = None


def _env_without(*names: str) -> dict[str, str]:
    return {key: value for key, value in os.environ.items() if key not in names}


def _dump_yaml(path: Path, payload: object) -> None:
    with path.open("w", encoding="utf-8") as handle:
        yaml.safe_dump(payload, handle)


class TestStaticChecks(unittest.TestCase):
    def test_uncapped_pickups_syntax(self) -> None:
        source = (REPO_ROOT / "uncapped_pickups.py").read_text(encoding="utf-8")
        ast.parse(source, filename="uncapped_pickups.py")

    def test_no_hardcoded_username_or_home_path(self) -> None:
        source = (REPO_ROOT / "uncapped_pickups.py").read_text(encoding="utf-8")
        self.assertNotIn("curarpikt", source)
        self.assertNotIn("/home/", source)

    def test_autopatch_c_constants_match_python_definitions(self) -> None:
        c_source = u.AUTOPATCH_C

        match = re.search(r"#define\s+ADDCOINS_RVA\s+(0x[0-9A-Fa-f]+)UL", c_source)
        self.assertIsNotNone(match, "AUTOPATCH_C 缺少 ADDCOINS_RVA 定义")
        self.assertEqual(int(match.group(1), 16), u.ADDCOINS_RVA)

        match = re.search(r"#define\s+ADDCOINS_PROLOGUE_LEN\s+(\d+)", c_source)
        self.assertIsNotNone(match, "AUTOPATCH_C 缺少 ADDCOINS_PROLOGUE_LEN 定义")
        self.assertEqual(int(match.group(1)), len(u.ADDCOINS_PROLOGUE))

        match = re.search(r"PROLOGUE\s*\[[^\]]*\]\s*=\s*\{([^}]*)\}", c_source, re.S)
        self.assertIsNotNone(match, "AUTOPATCH_C 缺少 PROLOGUE 数组")
        prologue = bytes(int(item, 16) for item in re.findall(r"0x[0-9A-Fa-f]{2}", match.group(1)))
        self.assertEqual(prologue, u.ADDCOINS_PROLOGUE)

        match = re.search(r"SITES\s*\[[^\]]*\]\s*=\s*\{(.*?)\};", c_source, re.S)
        self.assertIsNotNone(match, "AUTOPATCH_C 缺少 SITES 数组")
        sites = [
            (
                name,
                int(rva, 16),
                bytes(int(item, 16) for item in re.findall(r"0x[0-9A-Fa-f]{2}", body)),
            )
            for name, rva, body in re.findall(
                r'\{\s*"([^"]+)"\s*,\s*(0x[0-9A-Fa-f]+)u\s*,\s*\{([^}]*)\}\s*\}',
                match.group(1),
            )
        ]
        self.assertEqual(sites, u.PATCHES)


class TestPreloadLibrary(unittest.TestCase):
    def _require_compiler(self, bits: int) -> None:
        gcc = shutil.which("gcc")
        if not gcc:
            self.skipTest("gcc 不可用，跳过 LD_PRELOAD 预加载库编译测试")
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp) / "probe.c"
            output = Path(tmp) / f"probe{bits}.so"
            source.write_text("int main(void) { return 0; }\n", encoding="utf-8")
            proc = subprocess.run(
                [gcc, f"-m{bits}", "-shared", "-fPIC", "-O2", str(source), "-o", str(output), "-lpthread"],
                capture_output=True,
                text=True,
            )
        if proc.returncode != 0:
            lines = proc.stderr.strip().splitlines()
            detail = lines[-1] if lines else f"exit={proc.returncode}"
            self.skipTest(f"gcc -m{bits} 无法编译共享库（缺少 {bits} 位开发库或 multilib）：{detail}")

    def _assert_build(self, bits: int) -> None:
        self._require_compiler(bits)
        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(u, "AUTOPATCH_DIR", tmp):
            so = u.build_autopatch_lib(bits)
            so_path = Path(so)
            self.assertEqual(so_path, Path(tmp) / f"uncapped_autopatch{bits}.so")
            self.assertTrue(so_path.is_file())
            self.assertGreater(so_path.stat().st_size, 0)
            self.assertTrue(os.access(so_path, os.X_OK))
            self.assertEqual(
                (Path(tmp) / "uncapped_autopatch.c").read_text(encoding="utf-8"),
                u.AUTOPATCH_C,
            )
            self.assertFalse((Path(tmp) / f"uncapped_autopatch{bits}.so.tmp").exists())

    def test_build_autopatch_lib_32(self) -> None:
        self._assert_build(32)

    def test_build_autopatch_lib_64(self) -> None:
        self._assert_build(64)


class TestResolvePathsBasic(unittest.TestCase):
    def test_cli_paths_take_precedence_over_env(self) -> None:
        env = _env_without("ISAAC_DIR", "WINEPREFIX")
        env["ISAAC_DIR"] = "/tmp/env-game"
        env["WINEPREFIX"] = "/tmp/env-prefix"
        with tempfile.TemporaryDirectory() as tmp, \
                mock.patch.object(u, "LUTRIS_GAMES_DIR", os.path.join(tmp, "lutris")), \
                mock.patch.object(u, "find_game_pids", return_value=[]), \
                mock.patch.dict(os.environ, env, clear=True):
            self.assertEqual(
                u.resolve_paths("/tmp/example-game", "/tmp/example-prefix"),
                ("/tmp/example-game", "/tmp/example-prefix"),
            )

    def test_env_paths_used_when_cli_missing(self) -> None:
        env = _env_without("ISAAC_DIR", "WINEPREFIX")
        env["ISAAC_DIR"] = "/tmp/example-game"
        env["WINEPREFIX"] = "/tmp/example-prefix"
        with tempfile.TemporaryDirectory() as tmp, \
                mock.patch.object(u, "LUTRIS_GAMES_DIR", os.path.join(tmp, "lutris")), \
                mock.patch.object(u, "find_game_pids", return_value=[]), \
                mock.patch.dict(os.environ, env, clear=True):
            self.assertEqual(
                u.resolve_paths(None, None),
                ("/tmp/example-game", "/tmp/example-prefix"),
            )


@unittest.skipIf(yaml is None, "PyYAML 不可用，跳过 Lutris 配置相关测试")
class TestLutrisSupport(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.lutris_dir = self.root / "lutris"
        self.lutris_dir.mkdir()
        self.isaac_dir = self.root / "isaac"
        self.isaac_dir.mkdir()
        (self.isaac_dir / "isaac-ng.exe").write_bytes(b"")
        self.other_dir = self.root / "other"
        self.other_dir.mkdir()
        self.isaac_prefix = self.root / "pfx-isaac"
        self.other_prefix = self.root / "pfx-other"
        _dump_yaml(
            self.lutris_dir / "a-other.yml",
            {"game": {"exe": str(self.other_dir / "isaac-ng.exe"), "prefix": str(self.other_prefix)}},
        )
        self.isaac_cfg = self.lutris_dir / "b-isaac.yml"
        _dump_yaml(
            self.isaac_cfg,
            {"game": {"exe": str(self.isaac_dir / "isaac-ng.exe"), "prefix": str(self.isaac_prefix)}},
        )
        _dump_yaml(self.lutris_dir / "c-broken.yml", ["not", "a", "dict"])

        for patcher in (
            mock.patch.object(u, "LUTRIS_GAMES_DIR", str(self.lutris_dir)),
            mock.patch.object(u, "find_game_pids", return_value=[]),
            mock.patch.dict(os.environ, _env_without("ISAAC_DIR", "WINEPREFIX"), clear=True),
        ):
            patcher.start()
            self.addCleanup(patcher.stop)

    def test_resolve_paths_from_lutris_configs(self) -> None:
        real_isaac_dir = os.path.realpath(self.isaac_dir)
        real_isaac_prefix = os.path.realpath(self.isaac_prefix)
        self.assertEqual(u.resolve_paths(None, None), (real_isaac_dir, real_isaac_prefix))
        self.assertEqual(
            u.resolve_paths(f"{self.isaac_dir}/", None),
            (f"{self.isaac_dir}/", real_isaac_prefix),
        )
        manual_dir, manual_prefix = u.resolve_paths("/opt/manual-isaac", None)
        self.assertEqual(manual_dir, "/opt/manual-isaac")
        self.assertNotEqual(manual_prefix, os.path.realpath(self.other_prefix))
        self.assertNotEqual(manual_prefix, real_isaac_prefix)
        self.assertEqual(manual_prefix, os.path.expanduser("~/.wine"))

    def test_uninstall_lutris_keeps_unrelated_env(self) -> None:
        preload = f"{os.path.join(u.AUTOPATCH_DIR, 'uncapped_autopatch32.so')} /other/keep.so"
        data = {
            "game": {"exe": str(self.isaac_dir / "isaac-ng.exe"), "prefix": str(self.isaac_prefix)},
            "system": {"env": {"FOO": "bar", "LD_PRELOAD": preload}},
        }
        _dump_yaml(self.isaac_cfg, data)

        with mock.patch.object(
            u,
            "build_autopatch_lib",
            side_effect=AssertionError("uninstall must not compile the preload library"),
        ):
            u.configure_lutris(str(self.isaac_dir), str(self.isaac_cfg), uninstall=True)

        with self.isaac_cfg.open(encoding="utf-8") as handle:
            cleaned = yaml.safe_load(handle)
        self.assertEqual(cleaned["system"]["env"], {"FOO": "bar", "LD_PRELOAD": "/other/keep.so"})

        backup = Path(str(self.isaac_cfg) + ".uncapped-pickups.bak")
        self.assertTrue(backup.is_file())
        with backup.open(encoding="utf-8") as handle:
            backup_data = yaml.safe_load(handle)
        self.assertEqual(backup_data["system"]["env"]["LD_PRELOAD"], preload)

    def test_install_lutris_sets_preload_and_creates_backup(self) -> None:
        data = {
            "game": {"exe": str(self.isaac_dir / "isaac-ng.exe"), "prefix": str(self.isaac_prefix)},
            "system": {"env": {"FOO": "bar", "LD_PRELOAD": "/other/keep.so"}},
        }
        _dump_yaml(self.isaac_cfg, data)
        original_text = self.isaac_cfg.read_text(encoding="utf-8")
        fake_so = str(self.root / "uncapped_autopatch32.so")

        with mock.patch.object(u, "build_autopatch_lib", return_value=fake_so) as build:
            u.configure_lutris(str(self.isaac_dir), str(self.isaac_cfg), uninstall=False)

        build.assert_called_once_with(32)
        with self.isaac_cfg.open(encoding="utf-8") as handle:
            updated = yaml.safe_load(handle)
        self.assertEqual(
            updated["system"]["env"],
            {"FOO": "bar", "LD_PRELOAD": f"{fake_so} /other/keep.so"},
        )
        backup = Path(str(self.isaac_cfg) + ".uncapped-pickups.bak")
        self.assertTrue(backup.is_file())
        self.assertEqual(backup.read_text(encoding="utf-8"), original_text)

    def test_cli_missing_lutris_config_reports_error_without_traceback(self) -> None:
        missing = self.root / "missing.yml"
        temp_home = self.root / "home"
        temp_home.mkdir()
        env = _env_without("ISAAC_DIR", "WINEPREFIX")
        env["HOME"] = str(temp_home)
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        with tempfile.TemporaryDirectory() as cwd:
            proc = subprocess.run(
                [
                    sys.executable,
                    str(REPO_ROOT / "uncapped_pickups.py"),
                    "--install-lutris",
                    "--game-dir",
                    str(self.isaac_dir),
                    "--prefix",
                    str(self.isaac_prefix),
                    "--lutris-config",
                    str(missing),
                ],
                cwd=cwd,
                env=env,
                capture_output=True,
                text=True,
            )
        self.assertEqual(proc.returncode, 1, proc.stderr)
        self.assertNotIn("Traceback", proc.stderr)
        self.assertIn("错误:", proc.stderr)


class TestGameImage(unittest.TestCase):
    def _rva_to_offset(self, sections: list[tuple[int, int, int]], rva: int) -> int:
        for va, size, raw_offset in sections:
            if va <= rva < va + size:
                return raw_offset + (rva - va)
        self.fail(f"RVA {hex(rva)} 不在任何 PE 节区内")

    def test_disk_image_patch_points(self) -> None:
        game_dir, _ = u.resolve_paths(None, None)
        exe = os.path.join(game_dir, "isaac-ng.exe") if game_dir else ""
        if not os.path.isfile(exe):
            self.skipTest(f"未找到游戏映像 isaac-ng.exe（解析路径：{exe or '无'}），跳过磁盘映像补丁点校验")

        data = Path(exe).read_bytes()
        try:
            pe = struct.unpack_from("<I", data, 0x3C)[0]
            nsec = struct.unpack_from("<H", data, pe + 6)[0]
            opt_size = struct.unpack_from("<H", data, pe + 20)[0]
            sections = []
            for index in range(nsec):
                section = pe + 24 + opt_size + index * 40
                vsize, va, raw_size, raw_offset = struct.unpack_from("<IIII", data, section + 8)
                sections.append((va, max(vsize, raw_size), raw_offset))
        except struct.error as exc:
            self.fail(f"PE 头解析失败：{exc}")

        offset = self._rva_to_offset(sections, u.ADDCOINS_RVA)
        self.assertEqual(
            data[offset:offset + len(u.ADDCOINS_PROLOGUE)],
            u.ADDCOINS_PROLOGUE,
            "AddCoins 函数入口特征码不匹配",
        )
        for name, rva, expected in u.PATCHES:
            offset = self._rva_to_offset(sections, rva)
            self.assertEqual(
                data[offset:offset + 3],
                expected,
                f"{name} 补丁点原始字节不匹配：{data[offset:offset + 3].hex()}",
            )


if __name__ == "__main__":
    unittest.main()
