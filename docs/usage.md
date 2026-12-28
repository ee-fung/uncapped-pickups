# 解除硬币、炸弹、钥匙上限：使用说明

本方案通过[uncapped_pickups.py](../uncapped_pickups.py)在游戏运行时把三处`cmovge`指令改写为NOP，解除硬币（含深口袋999）、炸弹和钥匙默认99的数量上限。磁盘上的`isaac-ng.exe`及其他原始文件不会被写入或替换。

原理与反编译依据见[逆向机制说明](reverse-engineering.md)。

## 环境依赖

- Linux桌面环境与Wine（本机验证版本为`wine-11.23`）
- Python 3（仅标准库，Lutris自动配置功能额外使用系统自带的PyYAML）和`gcc`（含`-m32`支持，用于编译进程内自补丁库）
- 游戏版本需与本机解包版`isaac-ng.exe`一致（SHA-256见逆向文档）。脚本写入前会校验函数入口特征码和三处指令原始字节，不匹配时拒绝写入

## 用法

以下命令在仓库根目录执行。游戏目录和Wine前缀默认按“命令行参数、环境变量`ISAAC_DIR`与`WINEPREFIX`、本机Lutris游戏配置、运行中的游戏进程、`~/Games`与Steam常见安装目录”的顺序自动检测，脚本内不写死用户名或本机绝对路径。自动检测不到或存在多份配置时，可用`--game-dir`、`--prefix`、`--lutris-config`参数或对应环境变量显式指定。

### 对运行中的游戏打补丁或恢复

补丁写入后无需脚本驻留，可在游戏运行时反复执行以下命令：

```bash
python3 uncapped_pickups.py            # 自动查找进程并打补丁
python3 uncapped_pickups.py --check    # 只读查看三处补丁状态
python3 uncapped_pickups.py --restore  # 恢复原字节（当前进程立即恢复99上限）
```

直接打补丁时若遇到`ptrace_scope=1`权限拒绝：普通方式启动的游戏进程由`systemd --user`收养，外部脚本无法打开其内存。可先按下方说明运行`--install-lutris`，再由Lutris启动游戏自动打补丁。

## 通过Lutris自动打补丁

仓库脚本已为当前机器的Lutris游戏配置写入自动补丁设置。平时直接在Lutris里点击启动即可，进入游戏后三处上限指令已经由进程内的自补丁库自动改成NOP，无需再手动运行补丁命令。

如果以后重装了Lutris或配置被重置，重新执行一次下面的安装命令，然后重启Lutris桌面程序使其重新读取配置：

```bash
python3 uncapped_pickups.py --install-lutris
```

它会把编译好的32位库路径`~/.local/share/uncapped-pickups/uncapped_autopatch32.so`写入该游戏Lutris配置（`~/.local/share/lutris/games/`下与`isaac-ng.exe`匹配的yml文件）的`system.env.LD_PRELOAD`，并保留原有的其他环境变量和已有`LD_PRELOAD`项。首次写入前会把原始yml备份为同目录下的`.uncapped-pickups.bak`文件。库只匹配带`AddCoins`特征码的映像并改写内存，磁盘上的游戏文件保持不变。

如需取消Lutris自动补丁（不影响其他环境变量），执行后同样重启Lutris：

```bash
python3 uncapped_pickups.py --uninstall-lutris
```

日常仍可在游戏运行时用`python3 uncapped_pickups.py --check`查看状态，或用`python3 uncapped_pickups.py --restore`在当前进程内临时恢复原上限（下次由Lutris启动还会自动打补丁）。

Lutris走的是`proton-cachyos-slr`（经`game-performance`、`umu-run`与pressure-vessel容器启动），它的游戏宿主进程是32位ELF，因此预加载库按32位编译。Lutris前缀里的`pfx`是指回上级目录的软链接，与系统Wine默认前缀共享同一套存档。每次由Lutris重新启动游戏都会自动应用补丁。

## 效果与限制

- 正常角色的硬币、炸弹、钥匙不再被99或999钳制，扣减到负数时仍会回到0
- HUD实测可正常显示三位数（例如258硬币、160炸弹、188钥匙），更大位数的排版未做长时间测试
- 堕化小蓝人（`PLAYER_BLUEBABY_B`）的正增量炸弹走另一套最多24个的特殊逻辑，不受普通上限影响也未被修改
- 补丁只在当前进程内存中生效，完全关闭游戏后，下次普通启动自然恢复原版上限
- 补丁不修改游戏文件，但本机已有的Mod配置会影响单局成就解锁与继续旧存档的兼容性
