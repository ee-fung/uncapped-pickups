# 硬币、炸弹、钥匙数量上限的逆向机制

## 分析对象与工具

- 分析文件：本机游戏目录下的`isaac-ng.exe`，32位x86架构PE，默认基址`0x400000`，内部链接名`isaac-ng_Submission.exe`
- 文件SHA-256：`2fe8b7b8d332f24633bcfc3f39dfed9494c74c1fb0d14b6afc54a3a9412f2002`
- 磁盘上的`isaac-ng.exe`是经过Steamless解包的版本，目录中保留了Steamless工具与未解包备份`isaac-ng.exe.bak`；分析前后该文件哈希完全一致
- 工具链：已连接的REA绑定Ghidra 12.2完成反编译与交叉引用。本机默认Java为21，不满足Ghidra 12.2对JDK 25的要求，因此把用户目录`~/.local/bin/java`软链接到`/usr/lib/jvm/java-25-openjdk/bin/java`，并把REA运行时参数`ghidra.startup_timeout_ms`调到900000完成分析

## 核心函数与字段布局

REA的`procedure_pseudo_code`与`xrefs`确认，硬币、炸弹、钥匙各自存在一个集中的`thiscall`成员函数（`ECX`为玩家对象指针，栈上传入一个整数增减量）。Lua绑定与游戏内部拾取、奖励、卡片效果等逻辑共同调用它们。

| 功能 | 函数VA | 数量字段偏移 | 正常上限 | 引用点数 |
| --- | --- | --- | --- | --- |
| 增加硬币 | `0x759400` | `+0x1368` | 99（深口袋999） | 39 |
| 增加炸弹 | `0x759500` | `+0x1364` | 99 | 21 |
| 增加钥匙 | `0x7595B0` | `+0x135C` | 99 | 23 |

其他结构特征：

- 偏移`0x13C0`是角色类型字段。对照游戏自带枚举`resources/scripts/enums.lua`，数值25（`0x19`）对应`PLAYER_BLUEBABY_B`
- 硬币上限公式中的`0x1A0`（十进制416）对应同一枚举文件中的`COLLECTIBLE_DEEP_POCKETS`（深口袋）

### 硬币`AddCoins`（`0x759400`）

REA反编译逻辑精简后如下：

```text
new_value = coins + amount
cap = 99 + (HasCollectible(416) ? 900 : 0)
coins = min(max(new_value, 0), cap)
RefreshHud(1)
```

若处于特定模式（`FUN_007CAFE0() == 3`且增量为正），函数还会先处理`+0x1344`处的计数兑换，再做上述钳制。

### 炸弹`AddBombs`（`0x759500`）

正常路径把`+0x1364`的现值加上增量，用`cmovge`在值大于等于99时替换为99，再用下一条条件传送把负数压回0，最后触发编号4的HUD刷新。

存在一个与本次修改不同的特殊分支：当角色类型为25（`PLAYER_BLUEBABY_B`）且传入增量为正时，函数改走`0x75951C`处的另一路径，把最多24个炸弹写入`+0x33C`结构并提前返回。该角色采用特殊炸弹携带机制，补丁不影响此分支。

### 钥匙`AddKeys`（`0x7595B0`）

结构最简：把`+0x135C`现值加上增量，在局部变量`[ebp-0x4]`存放上限99、`[ebp-0x8]`存放下限0，通过两次条件传送把结果钳在0到99区间后写回字段，再触发编号2的HUD刷新。

## 为什么纯Lua Mod无法解除这个上限

- 游戏Lua环境中的`AddCoins`、`AddBombs`、`AddKeys`最终调用的就是上述C++成员函数。在`0x869387`附近的Lua注册代码中，字符串`"AddCoins"`绑定的入口即`0x759400`
- 即使Lua侧包装或替换`AddCoins`方法，场景中的拾取与奖励仍然走C++直接调用。例如奖励分发代码在`0x5BFFAF`至`0x5BFFCD`连续调用三个Add函数，附近没有任何针对99的独立比较指令
- 上限值计算内嵌在机器码立即数与`cmovge`选择逻辑中，Lua API不提供改写该常量或进程内存的接口

因此可靠的非原文件修改路径是在运行时改写进程内存中的这三处`cmovge`指令。

## 精确的补丁点与指令级原理

三条函数都遵循同一种编译器代码生成模式：先把“未加上限钳制的合计值”地址和“上限常量地址”分别放入两个寄存器，再用`cmovge`在合计值大于等于上限时把寄存器切换为指向上限常量。把这条3字节`cmovge`换成等长的3字节NOP（`90 90 90`）后，寄存器始终指向合计值，而下一段把负数钳到0的`cmovg`逻辑完全保留。

| 目标 | 虚拟地址VA | 相对映像基址RVA | 原字节 | 补丁字节 | 对应指令 |
| --- | --- | --- | --- | --- | --- |
| 硬币 | `0x7594B0` | `0x3594B0` | `0F 4D CA` | `90 90 90` | `cmovge ecx, edx` |
| 炸弹 | `0x759567` | `0x359567` | `0F 4D CA` | `90 90 90` | `cmovge ecx, edx` |
| 钥匙 | `0x7595D3` | `0x3595D3` | `0F 4D D6` | `90 90 90` | `cmovge edx, esi` |

效果与边界说明：

- 正常模式下的硬币、炸弹、钥匙字段是32位有符号整数，解除`cmovge`后数值不再被99或999拦截，负值依然钳到0
- 原版自带深口袋999的三位数HUD渲染实测正常；实测到258时HUD左上角三个数字图标与排版均无重叠
- 运行时补丁只作用于本机当前进程；堕化小蓝人的特殊炸弹分支不在本次解除范围内

## REA证据索引

- 概览证据：`ev_ccdb4c589ccf0a55ab7c8d6f28aa0199bcdb0b6dc9cd15f664125b9be245ce0e`，映像基址`0x400000`，`.text`段范围`0x401000`至`0xB18000`
- 批量反编译证据：`ev_83a4464f6db38fc675b7d863ac20cecefcd53ee2618637087e31f9c6667f7dd5`，包含`0x759400`、`0x759500`、`0x7595B0`完整伪代码
- 交叉引用证据：硬币为`ev_ed7ea8a25841d8f4a9fbed93af93f103731874a17968e4ff8c424835749b8af7`，炸弹为`ev_ce6436bc83501b88a7294b99f5c752ff995bf3293f93708ff95f70a2fb43eb92`，钥匙为`ev_fe4c0699477a30aaf337fda4093d8fa8cabe008b361b4d0bb2962132f27434d7`

## 实测验证记录

验证时使用一个临时Lua测试Mod，在每次进入地牢第120帧后每隔300帧执行一次加40的硬币、炸弹、钥匙操作，并用`Isaac.DebugString`输出`GetNumCoins`等接口读数。测试Mod在验证完成后已从游戏目录删除，`options.ini`已逐字节还原。

基线组（未打补丁的同一进程，连续观察3个周期）：

```text
UNCAPPED_TICK 1 before=98,0,28 after=99,40,68
UNCAPPED_TICK 2 before=99,40,68 after=99,80,99
UNCAPPED_TICK 3 before=99,80,99 after=99,99,99
```

实验组A：在该进程仍运行时热写入三处NOP，游戏未重启。

```text
UNCAPPED_TICK 4 before=99,99,99 after=139,139,139
UNCAPPED_TICK 5 before=139,139,139 after=179,179,179
```

此时窗口截图左上角HUD显示`179 / 179 / 179`。

实验组B：由当时交付脚本的`--launch`参数（现已移除）全新启动并自动打补丁的进程，映像ASLR基址为`0x240000`，补丁在菜单阶段前已写入。

```text
UNCAPPED_TICK 1 before=98,0,28 after=138,40,68
UNCAPPED_TICK 2 before=138,40,68 after=178,80,108
UNCAPPED_TICK 3 before=178,80,108 after=218,120,148
UNCAPPED_TICK 4 before=218,120,148 after=258,160,188
```

此时窗口截图左上角HUD显示`258 / 160 / 188`。此外用`--restore`恢复三处原字节、再重新打补丁和`--check`查询均返回预期结果，全程磁盘上`isaac-ng.exe`的SHA-256保持为上述原值。

## 决策轨迹

- 环境排障：REA初始因Java 21拒绝启动Ghidra。把用户本地`~/.local/bin/java`指向JDK 25后重新打开目标通过准入，随后把启动超时调到900000毫秒，避免330秒超时中断自动分析
- 权限排障：内核`kernel.yama.ptrace_scope`为1，而Wine进程被`systemd --user`（PID 1073）作为孤儿进程收养，启动脚本无法以祖先身份打开`/proc/<pid>/mem`
- 方案收敛：纯Lua方案因C++层钳制被排除，修改磁盘exe违反不碰原文件约束被排除。采用进程内`LD_PRELOAD`微库（C编写）在映像加载后直接改写三处NOP并开放`PR_SET_PTRACER_ANY`权限
- Lutris自补丁排障：Lutris经Proton启动的`isaac-ng.exe`宿主进程为32位ELF，最初编译为64位的预加载库被动态链接器以`wrong ELF class`跳过；改为`-m32`编译后自动补丁生效。而系统Wine 11的WoW64宿主进程是64位ELF，当时`--launch`路径（现已移除）改用`-m64`编译的库后同样实测通过。Lutris自动配置通过在该游戏yml的`system.env.LD_PRELOAD`写入32位库路径实现
