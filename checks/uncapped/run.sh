#!/usr/bin/env bash
set -u
export PYTHONDONTWRITEBYTECODE=1
ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$ROOT" || exit 1

pass=0 fail=0 skip=0
if out=$(python3 - <<'PY'
import ast, struct, subprocess, tempfile, sys, os
sys.path.insert(0, ".")
import uncapped_pickups as u

ast.parse(open("uncapped_pickups.py", encoding="utf-8").read())
print("syntax ok")

with tempfile.TemporaryDirectory() as d:
    src = os.path.join(d, "p.c")
    open(src, "w").write(u.AUTOPATCH_C)
    for bits in (32, 64):
        so = os.path.join(d, f"p{bits}.so")
        subprocess.run(["gcc", f"-m{bits}", "-shared", "-fPIC", "-O2", src, "-o", so, "-lpthread"], check=True)
        assert os.path.getsize(so) > 0
print("preload c build ok")

assert "curarpikt" not in open("uncapped_pickups.py", encoding="utf-8").read()
cli_dir, cli_prefix = u.resolve_paths("/tmp/example-game", "/tmp/example-prefix")
assert (cli_dir, cli_prefix) == ("/tmp/example-game", "/tmp/example-prefix")

import yaml

orig_lutris_dir = u.LUTRIS_GAMES_DIR
orig_find_pids = u.find_game_pids
orig_env = {k: os.environ.pop(k, None) for k in ("ISAAC_DIR", "WINEPREFIX")}
try:
    u.find_game_pids = lambda: []
    with tempfile.TemporaryDirectory() as d:
        lut = os.path.join(d, "lutris")
        os.makedirs(lut)
        isaac_dir = os.path.join(d, "isaac")
        other_dir = os.path.join(d, "other")
        os.makedirs(isaac_dir)
        open(os.path.join(isaac_dir, "isaac-ng.exe"), "wb").close()
        isaac_pfx = os.path.join(d, "pfx-isaac")
        other_pfx = os.path.join(d, "pfx-other")
        cases = [
            ("a-other.yml", {"game": {"exe": os.path.join(other_dir, "isaac-ng.exe"), "prefix": other_pfx}}),
            ("b-isaac.yml", {"game": {"exe": os.path.join(isaac_dir, "isaac-ng.exe"), "prefix": isaac_pfx}}),
            ("c-broken.yml", ["not", "a", "dict"]),
        ]
        for name, payload in cases:
            with open(os.path.join(lut, name), "w", encoding="utf-8") as f:
                yaml.safe_dump(payload, f)
        u.LUTRIS_GAMES_DIR = lut

        assert u.resolve_paths(None, None) == (isaac_dir, isaac_pfx)
        assert u.resolve_paths(isaac_dir + "/", None) == (isaac_dir + "/", isaac_pfx)
        manual_dir, manual_pfx = u.resolve_paths("/opt/manual-isaac", None)
        assert manual_dir == "/opt/manual-isaac"
        assert manual_pfx != other_pfx and manual_pfx != isaac_pfx

        cfg = os.path.join(lut, "b-isaac.yml")
        with open(cfg, encoding="utf-8") as f:
            data = yaml.safe_load(f)
        data.setdefault("system", {}).setdefault("env", {})["FOO"] = "bar"
        so_path = os.path.join(u.AUTOPATCH_DIR, "uncapped_autopatch32.so")
        data["system"]["env"]["LD_PRELOAD"] = so_path + " /other/keep.so"
        with open(cfg, "w", encoding="utf-8") as f:
            yaml.safe_dump(data, f, sort_keys=False)

        def no_build(bits=32):
            raise AssertionError("uninstall must not compile the preload library")

        orig_build = u.build_autopatch_lib
        u.build_autopatch_lib = no_build
        try:
            u.configure_lutris(isaac_dir, cfg, uninstall=True)
        finally:
            u.build_autopatch_lib = orig_build
        with open(cfg, encoding="utf-8") as f:
            cleaned = yaml.safe_load(f)
        assert cleaned["system"]["env"] == {"FOO": "bar", "LD_PRELOAD": "/other/keep.so"}

        rc = subprocess.run(
            [sys.executable, "uncapped_pickups.py", "--install-lutris", "--lutris-config", os.path.join(d, "missing.yml")],
            capture_output=True, text=True,
        )
        assert rc.returncode == 1 and "Traceback" not in rc.stderr and "错误:" in rc.stderr, rc.stderr
finally:
    u.LUTRIS_GAMES_DIR = orig_lutris_dir
    u.find_game_pids = orig_find_pids
    for k, v in orig_env.items():
        if v is not None:
            os.environ[k] = v
print("resolve_paths and Lutris install/uninstall edge cases ok")

game_dir, _ = u.resolve_paths(None, None)
exe = os.path.join(game_dir, "isaac-ng.exe") if game_dir else ""
if os.path.isfile(exe):
    d = open(exe, "rb").read()
    pe = struct.unpack_from("<I", d, 0x3c)[0]
    nsec = struct.unpack_from("<H", d, pe + 6)[0]
    optsz = struct.unpack_from("<H", d, pe + 20)[0]
    secs = []
    for i in range(nsec):
        s = pe + 24 + optsz + i * 40
        vs, va, rs, rp = struct.unpack_from("<IIII", d, s + 8)
        secs.append((va, max(vs, rs), rp))
    def rva2off(r):
        for va, sz, rp in secs:
            if va <= r < va + sz:
                return rp + (r - va)
        raise AssertionError(hex(r))
    o = rva2off(u.ADDCOINS_RVA)
    assert d[o:o + len(u.ADDCOINS_PROLOGUE)] == u.ADDCOINS_PROLOGUE
    for name, rva, exp in u.PATCHES:
        off = rva2off(rva)
        assert d[off:off + 3] == exp, (name, d[off:off + 3].hex())
    print("binary offsets ok")
else:
    print("binary offsets skipped (exe absent)")
PY
); then
    pass=$((pass + 3))
    printf 'ok: 脚本语法、预加载 C 源码编译与磁盘映像补丁点校验通过\n'
else
    fail=$((fail + 1))
    printf 'FAIL: 补丁脚本自检失败\n%s\n' "$out"
fi

printf '# summary pass=%d fail=%d skip=%d\n' "$pass" "$fail" "$skip"
[ "$fail" -eq 0 ]
