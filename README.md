# Uncapped Pickups

解除硬币、炸弹和钥匙的数量上限，并忽略Deep Pockets把硬币上限提高到999的效果。目标版本：The Binding of Isaac: Repentance+ v1.9.7.17 Build 22843891。

## 原理

原版上限写死在原生代码里，Lua模组无法直接修改。这个模组用间接方案：

- 在模组状态中保存硬币、炸弹和钥匙的真实数量，并用ModData跨存档保存
- 99以内保持原生数量；超过99后只把真实数量的前缀写入原生字段，避免触发原版99或999的钳制
- 在HUD原生数字右侧补画剩余位数
- 商店期间按商品最高价把原生硬币临时补到20到99，楼层出口期间补到20，保证购买和街机生成逻辑正常
- 处理2 of Clubs、2 of Diamonds、2 of Spades和Bombs are Keys药丸对数量的改变，并按帧结算，兼容原生回调先于或晚于模组回调的顺序

Deep Pockets不再改变真实上限；它只影响HUD前缀宽度，用于对齐原版三位数字布局。

## 安装

把整个目录复制到游戏的mods目录，启用后开始或继续一局即可。模组入口是[main.lua](main.lua)，元数据是[metadata.xml](metadata.xml)，HUD数字资源位于resources/gfx/ui目录。

## 行为与限制

- 真实硬币、炸弹和钥匙均无游戏内上限，内部安全上限为999999999
- 主要支持单人模式的主玩家，不追踪多人模式中的其他玩家
- 99以内Money = Power、Greed’s Gullet等按原生计数的道具保持正常；超过99后它们按HUD前缀读取原生硬币数，额外加成不保证与真实总数一致
- 原生一次性增加超过当前剩余空间（例如A Dollar一次加100）或一次性扣除超过可见前缀时，只能看到钳制后的变化，真实总数会有少量误差；这是Lua无法拦截原生AddCoins/AddBombs/AddKeys请求的限制
- Keeper与Tainted Keeper把硬币当作生命值时可能出现异常
- 暂停时不会显示HUD补画数字
- 若需要稳定且改动更小的方案，可以把[main.lua](main.lua)里的MAX_COUNT改为999，退化为999上限模式

## 检查

运行`bash checks/mod/run.sh`。模组的Lua桩测试在[test_mod.lua](checks/mod/test_mod.lua)，入口脚本是[run.sh](checks/mod/run.sh)。

## 许可

本项目采用MIT许可，见[LICENSE](LICENSE)。
