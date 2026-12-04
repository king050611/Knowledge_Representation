# Relic Rush · 地下城财富撤离

你与 AI 从地下城两侧出发。开宝箱、拾取金币、和商人或窃贼交易，在莫诺陶洛斯追上之前带着金币前往本局的共同撤离房。比较撤离时带出的金币，较多的一方获胜。

## 启动

游戏使用 SWI-Prolog。桌面版还需要带 Tkinter 的 Python。两个命令均从 `Assessment` 目录运行。

```powershell
python play.py
swipl -q -s main.pl -g start -t halt
```

桌面版选择 18 房间地下城或 8 房间经典图，在「下局 AI」选择策略，再点「开始对局」。文字版默认使用 Greedy。用 `python play.py --seed 42 --profile dungeon` 固定开局，或加 `--ai-debug` 查看 AI 的真实知识、候选分数、计划和重规划原因。如果 SWI-Prolog 不在 PATH，用 `--swipl` 指定可执行文件。

| AI | 偏好 |
| --- | --- |
| Greedy | 搜刮高价值物资，利用收益药剂和有回报的交易 |
| Hunter | 判断何时用眩晕配合 Boss，尝试提前到达玩家的撤离路线 |
| Survivor | 选择低风险物资与路线，重视安全撤离 |
| Baseline | 旧版固定优先级，作为对照 |
| Random | 按种子在三种新策略中选择，同一个种子重复同一选择 |

安装可选的 `pyperplan==2.1` 后，桌面版可规划跨房间的买药、用药和开箱任务，失败时自动用本地 BFS。避险时可选择风险加权路径。

## 操作

| 桌面版 | 文字版 | 功能 |
| --- | --- | --- |
| WASD、方向键或点击地图 | `n`、`s`、`east`、`w` 或 `move X Y` | 沿一个轴走一步 |
| E | `interact` 或 `e` | 开宝箱、拾金、交易或确认撤离 |
| 1／3 | `use stun`／`use fortune` | 选择眩晕目标或使用收益药剂 |
| 空格 | `wait` | 原地等待 |
| 查看侧栏 | `look`、`help` | 查看状态或操作 |

单项免费交互直接执行。多项交互、付费服务和撤离需要确认。浏览和取消不推进 Tick。打开宝箱、移动和等待等行动推进一 Tick，AI 和 Boss 也会行动。文字版输入 `quit` 退出。

## 玩法

- **撤离**：每局从两个出生房以外的房间随机选出一个共同撤离房。到标记的房间内按 E 确认。确认撤离成功后，地图会显示 AI 和米诺陶洛斯的实时位置及最近行动。撤离锁定金币并移出地图，游戏会自动等待另一方撤离或到达第 300 Tick。只有撤离者参加结算。金币相同或双方均未撤离则平局。
- **物资**：撤离房开局没有地面金币或宝箱，也不参与补货。地下城开局有 10 个宝箱和 7 堆地面金币，经典小图有 3 个宝箱和 2 堆金币。宝箱房和金币房独立抽选，每房每类物资最多一份，每堆金币 1–2 枚。玩家和 AI 首次离开各自出生房后，该房变为普通房并生成一个宝箱和一处金币。每 30 Tick 为已清空且空置的物资房补货，房间只补回原有的物资类型。箱子可能给 3–8 金币、收益或眩晕药剂，或者触发吞金、眩晕陷阱。收益药剂翻倍下一次宝箱的金币奖励。
- **眩晕药剂**：按 `1` 可选对手或莫诺陶洛斯，眩晕持续 12 Tick。眩晕对手可让 Boss 继续狩猎它，眩晕 Boss 可避免当轮攻击并让它暂时停止移动。AI 也会根据当前狩猎局势选目标。文字版可输入 `use stun` 打开选择，或输入 `use stun ai` 和 `use stun boss` 直接指定。
- **商人**：3 金币购买收益药剂。NPC 可出现在任意房间，成功交易后会移到另一房间。
- **窃贼**：靠近后按 E，选择购买 30 Tick 的私有 Boss 和对手视野（2 金币），或窃取 AI 当前金币的 50%。窃取费为你当前金币的 40%，两个金额都向下取整。实际可偷取金额为 0 时交易失败，成功后窃贼换房。文字版也可输入 `buy steal`。
- **莫诺陶洛斯**：每 Tick 最多走 13 单位，比玩家的 10 单位快 30%。按路线距离选择最近的可狩猎竞争者，墙体会阻挡攻击。命中使目标至少眩晕 10 Tick，并掉落当前金币的 60%。被 Boss 击晕的角色会虚化，Boss 改追时可以穿过该角色。前一目标恢复后还有 10 Tick 保护，保护结束时 Boss 重新选择路线。

规则细节见 [游戏设计](docs/GAME_DESIGN.md)，模块和协议见 [架构说明](docs/ARCHITECTURE.md)。

## 测试

```powershell
swipl -q -f none -s tests/test_wealth.pl -g run_tests -t halt
$suites = Get-ChildItem tests/test_*.pl | ForEach-Object { '-s'; $_.FullName }
swipl -q -f none @suites -g run_tests -t halt
```

财富撤离用例覆盖交易、宝箱争抢、Boss 时序、视野隔离与撤离结算。`tests/test_wealth_ai.pl` 验证知识、策略、重规划和隐私。有 Pyperplan 时，可将 `RELIC_RUSH_TEST_PLANNER_PYTHON` 设为装有它的 Python 可执行文件，以运行真实规划测试。原夺宝的模块与测试保留供回归，`start/0` 和 `play.py` 均启动财富撤离玩法。


## AI 对照实验

```powershell
python tests/wealth_ai_trials.py --swipl (Get-Command swipl).Source --count 30 --output docs/wealth-ai-trials.json
python tests/wealth_ai_trials.py --swipl (Get-Command swipl).Source --external --first-seed 42 --count 1 --profile greedy --profile hunter --profile survivor --output docs/wealth-ai-pddl-trials.json
```

`--external` 使用当前 Python 环境中的 Pyperplan。实验统计包括撤离、持币、Boss 命中、战略分布、重规划和耗时。见 [AI 设计与验证](docs/AI_DESIGN.md)。
