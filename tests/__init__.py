"""uncapped_pickups 的 unittest 测试包。"""

import sys
from pathlib import Path

# 仓库没有 .gitignore：禁用后续导入的字节码写入，并清理本包导入时已生成的缓存。
sys.dont_write_bytecode = True
_cache_dir = Path(__file__).resolve().parent / "__pycache__"
_init_cache = _cache_dir / f"__init__.{sys.implementation.cache_tag}.pyc"
try:
    _init_cache.unlink(missing_ok=True)
    _cache_dir.rmdir()
except OSError:
    pass
