#!/usr/bin/env python3
"""解除《以撒的结合：忏悔+》硬币、炸弹、钥匙数量上限。

支持两种方式，均不修改 isaac-ng.exe 等原始文件：
- 直接附加运行中的 Lutris/Proton 或 Wine 进程写内存（/proc/<pid>/mem）
- `--install-lutris` 为 Lutris 配置进程内自补丁库，Lutris 启动游戏时自动生效
原理见 docs/reverse-engineering.md：将 EntityPlayer::AddCoins/AddBombs/AddKeys
中钳制到 99（硬币含深口袋 999）的 cmovge 指令替换为 3 字节 NOP，保留负数钳到 0 的逻辑。
"""
from __future__ import annotations

import argparse
import os
import subprocess
import sys

IMAGE_BASE = 0x400000
# (名称, 原 VA 换算出的 RVA, 原始字节, 校验用上下文偏移->字节)
PATCHES = [
    ("AddCoins", 0x7594B0 - IMAGE_BASE, bytes.fromhex("0f4dca")),
    ("AddBombs", 0x759567 - IMAGE_BASE, bytes.fromhex("0f4dca")),
    ("AddKeys", 0x7595D3 - IMAGE_BASE, bytes.fromhex("0f4dd6")),
]
NOP3 = b"\x90\x90\x90"
# AddCoins 函数入口特征码，用于确认内存基址确为已分析的 isaac-ng.exe
ADDCOINS_RVA = 0x759400 - IMAGE_BASE
ADDCOINS_PROLOGUE = bytes.fromhex("558bec83e4f88b550883ec0c53")

AUTOPATCH_DIR = os.path.expanduser("~/.local/share/uncapped-pickups")
LUTRIS_GAMES_DIR = os.path.expanduser("~/.local/share/lutris/games")
GAME_SUBDIRS = (
    "Games/The Binding of Isaac Rebirth",
    "Games/Binding of Isaac Repentance",
    ".local/share/Steam/steamapps/common/The Binding of Isaac Rebirth",
    ".steam/steam/steamapps/common/The Binding of Isaac Rebirth",
)


def _lutris_game_fields(config_path: str) -> tuple[str | None, str | None]:
    import yaml

    try:
        with open(config_path, encoding="utf-8") as f:
            data = yaml.safe_load(f) or {}
        if not isinstance(data, dict):
            return None, None
        game = data.get("game") or {}
        if not isinstance(game, dict):
            return None, None
        exe = game.get("exe")
        prefix = game.get("prefix")
        game_dir = os.path.dirname(os.path.realpath(os.path.expanduser(exe))) if exe else None
        return game_dir, os.path.realpath(os.path.expanduser(prefix)) if prefix else None
    except (OSError, yaml.YAMLError, ImportError):
        return None, None


def _iter_lutris_configs() -> list[str]:
    if not os.path.isdir(LUTRIS_GAMES_DIR):
        return []
    return [
        os.path.join(LUTRIS_GAMES_DIR, name)
        for name in sorted(os.listdir(LUTRIS_GAMES_DIR))
        if name.endswith(".yml")
    ]


def resolve_paths(
    game_dir: str | None,
    prefix: str | None,
    lutris_config: str | None = None,
) -> tuple[str | None, str]:
    """按命令行、环境变量、指定Lutris配置、其他Lutris配置、运行中进程、常见目录的顺序解析路径。"""
    game_dir = game_dir or os.environ.get("ISAAC_DIR")
    prefix = prefix or os.environ.get("WINEPREFIX")

    lutris_entries: list[tuple[str | None, str | None]] = []
    seen: set[str] = set()
    if lutris_config:
        seen.add(os.path.realpath(lutris_config))
        lutris_entries.append(_lutris_game_fields(lutris_config))
    for path in _iter_lutris_configs():
        if os.path.realpath(path) not in seen:
            seen.add(os.path.realpath(path))
            lutris_entries.append(_lutris_game_fields(path))

    if not game_dir:
        for lg, _ in lutris_entries:
            if lg and os.path.isfile(os.path.join(lg, "isaac-ng.exe")):
                game_dir = lg
                break
    if not prefix and game_dir:
        target_dir = os.path.realpath(game_dir)
        for lg, lp in lutris_entries:
            if lp and lg == target_dir:
                prefix = lp
                break

    if not game_dir or not prefix:
        for pid in find_game_pids():
            try:
                with open(f"/proc/{pid}/maps", encoding="utf-8", errors="ignore") as f:
                    for line in f:
                        parts = line.split(None, 5)
                        if len(parts) == 6 and parts[5].strip().lower().endswith("/isaac-ng.exe"):
                            game_dir = game_dir or os.path.dirname(parts[5].strip())
                            break
                with open(f"/proc/{pid}/environ", "rb") as f:
                    for item in f.read().split(b"\0"):
                        if item.startswith(b"WINEPREFIX=") and not prefix:
                            prefix = item.split(b"=", 1)[1].decode(errors="ignore")
            except OSError:
                continue

    if not game_dir:
        home = os.path.expanduser("~")
        for sub in GAME_SUBDIRS:
            candidate = os.path.join(home, sub)
            if os.path.isfile(os.path.join(candidate, "isaac-ng.exe")):
                game_dir = candidate
                break
    return (os.path.expanduser(game_dir) if game_dir else None), (
        os.path.expanduser(prefix) if prefix else os.path.expanduser("~/.wine")
    )

AUTOPATCH_C = r"""
#define _GNU_SOURCE
#include <sys/mman.h>
#include <sys/prctl.h>
#include <stdint.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>
#include <pthread.h>
#include <stdlib.h>
#include <fcntl.h>

#define ADDCOINS_RVA 0x359400UL
#define ADDCOINS_PROLOGUE_LEN 13

struct patch_site { const char *name; uint32_t rva; unsigned char orig[3]; };
static const struct patch_site SITES[3] = {
    {"AddCoins", 0x3594B0u, {0x0f, 0x4d, 0xca}},
    {"AddBombs", 0x359567u, {0x0f, 0x4d, 0xca}},
    {"AddKeys",  0x3595D3u, {0x0f, 0x4d, 0xd6}},
};
static const unsigned char PROLOGUE[ADDCOINS_PROLOGUE_LEN] = {
    0x55, 0x8b, 0xec, 0x83, 0xe4, 0xf8, 0x8b, 0x55, 0x08, 0x83, 0xec, 0x0c, 0x53
};

static void log_msg(const char *msg) {
    const char *path = getenv("UNCAPPED_AUTOPATCH_LOG");
    if (!path || !*path) return;
    int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        dprintf(fd, "[pid %d] %s\n", (int)getpid(), msg);
        close(fd);
    }
}

static uintptr_t find_image_base(void) {
    FILE *f = fopen("/proc/self/maps", "r");
    if (!f) return 0;
    char line[1024];
    uintptr_t best = 0;
    while (fgets(line, sizeof line, f)) {
        char *p = strstr(line, "/isaac-ng.exe");
        if (!p) continue;
        char *end = p + strlen("/isaac-ng.exe");
        if (*end != '\0' && *end != '\n' && *end != ' ') continue;
        char *dash = strchr(line, '-');
        if (!dash) continue;
        char *num_end = NULL;
        uintptr_t start = (uintptr_t)strtoull(line, &num_end, 16);
        if (num_end != dash) continue;
        char perms[8];
        unsigned long off = 0;
        if (sscanf(dash + 1, "%*x %7s %lx", perms, &off) != 2) continue;
        if (off != 0 || perms[0] != 'r') continue;
        if (!best || start < best) best = start;
    }
    fclose(f);
    return best;
}

static int validate_image(uintptr_t base) {
    if (!base) return 0;
    const unsigned char *img = (const unsigned char *)base;
    if (img[0] != 'M' || img[1] != 'Z') return 0;
    uint32_t pe_off;
    memcpy(&pe_off, img + 0x3c, 4);
    if (pe_off < 0x40 || pe_off > 0x1000) return 0;
    if (memcmp(img + pe_off, "PE\0\0", 4) != 0) return 0;
    if (memcmp(img + ADDCOINS_RVA, PROLOGUE, ADDCOINS_PROLOGUE_LEN) != 0) return 0;
    return 1;
}

static int patch_site(uintptr_t base, const struct patch_site *s) {
    uintptr_t addr = base + s->rva;
    long pagesz = sysconf(_SC_PAGESIZE);
    if (pagesz <= 0) pagesz = 4096;
    uintptr_t page_start = addr & ~(uintptr_t)(pagesz - 1);
    uintptr_t page_end = (addr + 3 + pagesz - 1) & ~(uintptr_t)(pagesz - 1);
    size_t span = (size_t)(page_end - page_start);
    if (mprotect((void *)page_start, span, PROT_READ | PROT_WRITE | PROT_EXEC) != 0) return -1;
    unsigned char *p = (unsigned char *)addr;
    const unsigned char nop3[3] = {0x90, 0x90, 0x90};
    int rc;
    if (memcmp(p, nop3, 3) == 0) {
        rc = 1;
    } else if (memcmp(p, s->orig, 3) == 0) {
        memcpy(p, nop3, 3);
        rc = 0;
    } else {
        rc = -1;
    }
    mprotect((void *)page_start, span, PROT_READ | PROT_EXEC);
    return rc;
}

static void *worker(void *arg) {
    (void)arg;
    for (int i = 0; i < 120; i++) {
        uintptr_t base = find_image_base();
        if (base && validate_image(base)) {
            prctl(PR_SET_PTRACER, PR_SET_PTRACER_ANY, 0, 0, 0);
            prctl(PR_SET_DUMPABLE, 1, 0, 0, 0);
            char buf[256];
            int ok = 1;
            int already = 1;
            for (int j = 0; j < 3; j++) {
                int r = patch_site(base, &SITES[j]);
                if (r < 0) ok = 0;
                if (r != 1) already = 0;
            }
            snprintf(buf, sizeof buf, "base=0x%lx autopatch=%s%s", (unsigned long)base,
                     ok ? "ok" : "failed", already ? " (already patched)" : "");
            log_msg(buf);
            return NULL;
        }
        usleep(500000);
    }
    return NULL;
}

__attribute__((constructor)) static void init_uncapped_autopatch(void) {
    pthread_t t;
    if (pthread_create(&t, NULL, worker, NULL) == 0) pthread_detach(t);
}
"""


def build_autopatch_lib(bits: int = 32) -> str:
    """编译进程内自补丁LD_PRELOAD库到家目录持久路径并返回其绝对路径。

    Proton（Lutris）的游戏宿主进程为32位ELF，系统Wine 11 WoW64宿主进程为64位ELF，
    按启动方式选用对应位数编译，避免动态链接器因ELFCLASS不符跳过预加载。
    """
    os.makedirs(AUTOPATCH_DIR, exist_ok=True)
    src = os.path.join(AUTOPATCH_DIR, "uncapped_autopatch.c")
    suffix = "32" if bits == 32 else "64"
    so = os.path.join(AUTOPATCH_DIR, f"uncapped_autopatch{suffix}.so")
    tmp_so = so + ".tmp"
    with open(src, "w", encoding="utf-8") as f:
        f.write(AUTOPATCH_C)
    subprocess.run(
        ["gcc", f"-m{bits}", "-shared", "-fPIC", "-O2", src, "-o", tmp_so, "-lpthread"],
        check=True,
    )
    os.chmod(tmp_so, 0o755)
    os.replace(tmp_so, so)
    return so


def find_game_pids() -> list[int]:
    pids = set()
    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        pid = int(entry)
        try:
            with open(f"/proc/{pid}/maps", encoding="utf-8", errors="ignore") as f:
                maps = f.read()
        except OSError:
            continue
        for line in maps.splitlines():
            path = line.split(None, 5)[5].strip() if len(line.split(None, 5)) == 6 else ""
            if path.lower().endswith("/isaac-ng.exe") and not path.endswith("(deleted)"):
                pids.add(pid)
                break
    return sorted(pids)


def find_image_base(pid: int, mem_fd: int) -> int:
    with open(f"/proc/{pid}/maps", encoding="utf-8", errors="ignore") as f:
        lines = f.readlines()
    candidates = []
    for line in lines:
        parts = line.split(None, 5)
        if len(parts) == 6 and parts[5].strip().lower().endswith("/isaac-ng.exe"):
            candidates.append(int(parts[0].split("-")[0], 16))
    for base in sorted(set(candidates)):
        try:
            mz = os.pread(mem_fd, 2, base)
            if mz != b"MZ":
                continue
            pe_off = int.from_bytes(os.pread(mem_fd, 4, base + 0x3C), "little")
            if os.pread(mem_fd, 4, base + pe_off) != b"PE\0\0":
                continue
            prologue = os.pread(mem_fd, len(ADDCOINS_PROLOGUE), base + ADDCOINS_RVA)
            if prologue == ADDCOINS_PROLOGUE:
                return base
        except OSError:
            continue
    raise RuntimeError(f"PID {pid} 中未找到特征匹配的 isaac-ng.exe 映像（版本可能不匹配）")


class MemAccessError(RuntimeError):
    pass


def open_process_mem(pid: int) -> int:
    try:
        return os.open(f"/proc/{pid}/mem", os.O_RDWR)
    except PermissionError as exc:
        raise MemAccessError(
            f"无权限读写 PID {pid} 的 /proc/<pid>/mem（kernel.yama.ptrace_scope=1 要求目标为子进程/后代进程）。"
            "可运行 --install-lutris 让 Lutris 启动游戏时自动打补丁。"
        ) from exc


def apply_patch(pid: int, restore: bool = False, check: bool = False) -> str:
    fd = open_process_mem(pid)
    try:
        base = find_image_base(pid, fd)
        results = []
        for name, rva, expected in PATCHES:
            addr = base + rva
            cur = os.pread(fd, 3, addr)
            if cur not in (expected, NOP3):
                raise RuntimeError(
                    f"{name} @ {hex(addr)} 字节异常：{cur.hex()}，预期 {expected.hex()} 或 {NOP3.hex()}，拒绝写入"
                )
            target = expected if restore else NOP3
            if check:
                state = "已解除" if cur == NOP3 else "原版上限中"
            else:
                if cur != target:
                    os.pwrite(fd, target, addr)
                    after = os.pread(fd, 3, addr)
                    if after != target:
                        raise RuntimeError(f"{name} 写入校验失败：{after.hex()}")
                state = "已恢复原字节" if restore else "已解除"
            results.append(f"{name}(0x{addr:x})={state}")
        return f"PID {pid} base={hex(base)}: " + ", ".join(results)
    finally:
        os.close(fd)


def configure_lutris(game_dir: str, config_path: str | None, uninstall: bool) -> str:
    import shutil

    import yaml

    exe = os.path.realpath(os.path.join(game_dir, "isaac-ng.exe"))
    if config_path:
        path = config_path
    else:
        paths = []
        for candidate in _iter_lutris_configs():
            lg, _ = _lutris_game_fields(candidate)
            if lg and os.path.realpath(os.path.join(lg, "isaac-ng.exe")) == exe:
                paths.append(candidate)
        if len(paths) != 1:
            raise RuntimeError(
                f"按游戏路径匹配到 {len(paths)} 份 Lutris 配置（预期 1 份），请用 --lutris-config 显式指定"
            )
        path = paths[0]
    with open(path, encoding="utf-8") as f:
        data = yaml.safe_load(f) or {}
    if not isinstance(data, dict):
        raise RuntimeError(f"Lutris 配置文件格式异常：{path}")
    system_cfg = data.setdefault("system", {})
    if not isinstance(system_cfg, dict):
        raise RuntimeError(f"Lutris 配置 system 字段格式异常：{path}")
    env_cfg = dict(system_cfg.get("env") or {})
    existing_preload = env_cfg.get("LD_PRELOAD", "")
    autopatch_dir = os.path.realpath(AUTOPATCH_DIR) + os.sep
    kept = [
        item
        for item in existing_preload.replace(":", " ").split()
        if item
        and not os.path.realpath(item).startswith(autopatch_dir)
    ]
    if uninstall:
        new_preload = " ".join(kept)
    else:
        so = build_autopatch_lib(32)
        new_preload = " ".join([so, *kept])
    if new_preload:
        env_cfg["LD_PRELOAD"] = new_preload
    else:
        env_cfg.pop("LD_PRELOAD", None)
    if env_cfg:
        system_cfg["env"] = env_cfg
    else:
        system_cfg.pop("env", None)
    if not system_cfg:
        data.pop("system", None)

    backup = path + ".uncapped-pickups.bak"
    if not os.path.exists(backup):
        shutil.copy2(path, backup)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        yaml.safe_dump(data, f, sort_keys=False, allow_unicode=True, default_flow_style=False)
    os.replace(tmp, path)
    action = "已移除 Lutris 自动补丁" if uninstall else "已启用 Lutris 自动补丁"
    return f"{action}：{path}（原配置备份：{backup}；重启 Lutris 后生效）"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--pid", type=int, help="指定游戏进程 PID（默认自动查找）")
    ap.add_argument("--install-lutris", action="store_true", help="配置 Lutris 启动该游戏时自动加载进程内补丁库")
    ap.add_argument("--uninstall-lutris", action="store_true", help="从 Lutris 配置移除本工具写入的自动补丁")
    ap.add_argument("--lutris-config", help="Lutris 游戏 yml 配置路径（默认按游戏 exe 路径自动匹配）")
    ap.add_argument("--restore", action="store_true", help="恢复原版字节（撤销补丁）")
    ap.add_argument("--check", action="store_true", help="只读取并报告当前补丁状态")
    ap.add_argument("--game-dir", default=os.environ.get("ISAAC_DIR"), help="游戏目录（默认自动检测）")
    ap.add_argument("--prefix", default=os.environ.get("WINEPREFIX"), help="Wine前缀（默认自动检测）")
    args = ap.parse_args()

    try:
        game_dir, prefix = resolve_paths(args.game_dir, args.prefix, args.lutris_config)
        if args.install_lutris or args.uninstall_lutris:
            if not game_dir:
                raise RuntimeError("未能自动检测到游戏目录，请用 --game-dir 指定")
            print(configure_lutris(game_dir, args.lutris_config, args.uninstall_lutris))
            return 0
        pids = [args.pid] if args.pid else find_game_pids()
        if not pids:
            print("未找到正在运行的 isaac-ng.exe 进程", file=sys.stderr)
            return 1
        rc = 0
        for pid in pids:
            try:
                print(apply_patch(pid, restore=args.restore, check=args.check))
            except (MemAccessError, RuntimeError, OSError) as exc:
                print(f"PID {pid} 失败: {exc}", file=sys.stderr)
                rc = 1
        return rc
    except KeyboardInterrupt:
        return 130
    except (RuntimeError, OSError, subprocess.SubprocessError) as exc:
        print(f"错误: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
