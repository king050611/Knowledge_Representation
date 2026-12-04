# Relic Rush · 地下城财富撤离

你与 AI 从地下城两侧出发。开宝箱、拾取金币、和商人或窃贼交易，在莫诺陶洛斯追上之前带着金币回到己方撤离点。比较撤离时带出的金币，较多的一方获胜。

## 启动

游戏使用 SWI-Prolog。桌面版还需要带 Tkinter 的 Python。两个命令均从 `Assessment` 目录运行。

```powershell
python play.py
swipl -q -s main.pl -g start -t halt
```

桌面版选择 18 房间地下城或 8 房间经典图，再点「开始对局」。可用 `python play.py --seed 42 --profile dungeon` 固定开局。如果 SWI-Prolog 不在 PATH，用 `--swipl` 指定可执行文件。可选的 Pyperplan 延用已有的房间路线规划，缺失或失败时自动使用本地最短路径。

## 操作

| 桌面版 | 文字版 | 功能 |
| --- | --- | --- |
| WASD、方向键或点击地图 | `n`、`s`、`east`、`w` 或 `move X Y` | 沿一个轴走一步 |
| E | `interact` 或 `e` | 开宝箱、拾金、交易或确认撤离 |
| F | `attack` | 攻击射程内、无墙阻挡的 AI |
| 1／2／3 | `use stun`／`use reach`／`use fortune` | 使用眩晕、射程或收益药剂 |
| 空格 | `wait` | 原地等待 |
| 查看侧栏 | `look`、`help` | 查看状态或操作 |

单项免费交互直接执行。多项交互、付费服务和撤离需要确认。浏览和取消不推进 Tick。打开宝箱、移动和等待等行动推进一 Tick，AI 和 Boss 也会行动。文字版输入 `quit` 退出。

## 玩法

- **撤离**：离开过己方基地后，回到自己的撤离点按 E 确认。撤离锁定金币并移出地图，游戏会自动等待另一方撤离或到达第 300 Tick。只有撤离者参加结算。金币相同或双方均未撤离则平局。
- **物资**：每个非基地房间有一处 1–2 枚地面金币和至少一个宝箱，随机一半的房间会多一个宝箱。箱子可能给 3–8 金币、三种药剂之一，或者触发吞金、眩晕陷阱。收益药剂翻倍下一次宝箱的金币奖励。
- **商人**：3 金币购买收益药剂。NPC 可出现在任意房间，成功交易后会移到另一房间。
- **窃贼**：靠近后按 E，选择购买 30 Tick 的私有 Boss 和对手视野（2 金币），或窃取 AI 当前金币的 50%。窃取费为你当前金币的 40%，两个金额都向下取整。实际可偷取金额为 0 时交易失败，成功后窃贼换房。文字版也可输入 `buy steal`。
- **莫诺陶洛斯**：按路线距离选择最近的可狩猎竞争者，墙体会阻挡攻击。命中使目标至少眩晕 10 Tick，并掉落当前金币的 60%。Boss 随后改追另一名可狩猎角色。前一目标恢复后还有 10 Tick 保护，保护结束时 Boss 重新选择路线。

规则细节见 [游戏设计](docs/GAME_DESIGN.md)，模块和协议见 [架构说明](docs/ARCHITECTURE.md)。

## 测试

```powershell
swipl -q -f none -s tests/test_wealth.pl -g run_tests -t halt
$suites = Get-ChildItem tests/test_*.pl | ForEach-Object { '-s'; $_.FullName }
swipl -q -f none @suites -g run_tests -t halt
```

财富撤离用例覆盖交易、宝箱争抢、Boss 时序、视野隔离与撤离结算。原夺宝的模块与测试保留供回归，`start/0` 和 `play.py` 均启动财富撤离玩法。
