#!/usr/bin/env bash
set -u
ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$ROOT" || exit 1

if ! python3 - <<'PY'
import struct
import xml.etree.ElementTree as ET
root = ET.parse("metadata.xml").getroot()
assert root.tag == "metadata"
assert root.findtext("name") == "Uncapped Pickups"
png = open("resources/gfx/ui/font-numbers.png", "rb").read()
assert png[:8] == b"\x89PNG\r\n\x1a\n"
assert struct.unpack(">II", png[16:24]) == (110, 12)
anm = open("resources/gfx/ui/hudpickupnumbers.anm2", encoding="utf-8").read()
assert "font-numbers.png" in anm and 'Animation Name="+"' in anm
assert open("README.md", encoding="utf-8").read().startswith("# Uncapped Pickups")
PY
then
    printf 'FAIL: metadata 或 HUD 资源无效\n'
    printf '# summary pass=0 fail=1\n'
    exit 1
fi

lua checks/mod/test_mod.lua
