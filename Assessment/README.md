# Relic Rush

## Game Overview — 游戏介绍

你和一名 AI 从环形遗迹两侧的基地同时出发，争夺全图唯一的遗物。沿门洞探索房间，找到遗物后靠近拾取，再带回自己的基地。对方先带回遗物就会获胜。第 300 Tick 仍无人交付时判平局，第 300 Tick 的合法交付仍然有效。

## Quick Start — 快速开始

以下命令在 Windows PowerShell 中输入。打开仓库根目录 `Knowledge_Representation` 后执行第一行。终端已在 `Assessment` 时，从第二行开始。

```powershell
Set-Location ./Assessment
swipl --version
python --version
python -m tkinter
```

- 两种游戏界面都需要 SWI-Prolog。安装后重新打开终端，检查 `swipl --version`。安装包见 [SWI-Prolog 官方下载](https://www.swi-prolog.org/download/stable)。
- 桌面版需要 Python 3.8 或更新版本，且同一个解释器必须带 Tkinter。`python -m tkinter` 应打开 Tcl/Tk 测试窗口，看到版本后关闭即可。安装入口和检查方法见 [Python 下载](https://www.python.org/downloads/windows/)及 [Tkinter 文档](https://docs.python.org/3/library/tkinter.html)。
- Pyperplan 供 AI 执行外部 PDDL 路线规划，可选。没有它时，两种界面的 AI 都能使用内置的最短路线。只玩文字版且使用内置规划时，只需 SWI-Prolog。

### 安装并检查外部规划器（可选）

用启动桌面版的同一个 Python 安装 Pyperplan。最后一行使用当前 PowerShell 执行已有的环境脚本，检查 SWI-Prolog 能否调用规划器并读回课程样例的计划。安装及入口说明见 [Pyperplan 2.1](https://pypi.org/project/pyperplan/2.1/)。

```powershell
python -m pip install pyperplan==2.1
python -m pyperplan --help
Get-Command swipl, pyperplan
./dev/check-environment.ps1
```

环境脚本和文字版都需要能找到独立的 `pyperplan` 可执行程序。若 Python 模块可以使用，但脚本找不到可执行程序，可用脚本的 `-PyperplanPath` 指向该 Python 环境中 `Scripts` 下的 `pyperplan.exe`。同理可用 `-SwiplPath` 指向 `swipl.exe`。脚本成功时会输出以 `PASS:` 开头的消息。

### 启动、重开与退出

**桌面版**

```powershell
python play.py
```

窗口打开后自动开局。点击「重新开局」可回到 Tick 0，关闭窗口即可退出。可用 `python play.py --shared` 直接进入双视角，或用 `python play.py --shared --seed 42` 重复同一随机开局。若 `swipl` 不在 PATH，可把 `python play.py --swipl "<swipl.exe 的完整路径>"` 中的占位符换成自己的安装路径，保留引号。

**文字版**

```powershell
swipl -q -s main.pl -g start -t halt
```

出现 `> ` 提示符后，输入 `help` 查看操作。输入 `quit` 会退出，游戏结束时也会自动回到 PowerShell。重开时重新执行上面的启动命令。

也可以先在 PowerShell 中执行 `swipl -q -s main.pl`，再在 SWI-Prolog 的 `?-` 提示符下输入 `start.`。游戏结束或输入 `quit` 后回到 `?-`，可再次输入 `start.` 开局，或输入 `halt.` 退出 Prolog。只有这里的 Prolog 查询带结尾句号，进入游戏后的 `>` 提示符下直接输入游戏命令。

## Game Rules — 游戏规则

### 行动与移动

- 开局是 Tick 0。每次行动（包括等待或被规则拒绝的行动）推进一 Tick，AI 同时选择一个行动。查看界面、切换视角、文字版的 `help` 和 `look` 不推进时间。双方行动冲突时，奇数 Tick 优先判玩家，偶数 Tick 优先判 AI。
- 玩家在 `room2` 的 `(50,150)` 出生，AI 在 `room7` 的 `(250,150)` 出生。坐标以地图左上为原点，X 向右、Y 向下增加。
- 每 Tick 只能沿一个轴移动，空手最多 10 单位，持宝最多 9 单位。地图点击或 `move X Y` 只走一步，两轴都有距离时优先尝试偏差较大的轴。过房间边界要穿过开放门洞。墙、挡板或角色碰撞可能让移动停下或缩短，移动过程中两名角色须至少相距 1 单位。

### 观察、夺宝与终局

- 角色进入房间后能看见房内任何距离的对手、遗物和物件。隔房时，通常只能透过门洞看见 7 单位内且没有墙体遮挡的目标。活动挡板可在中心 11 单位内被看见，挡板本身不遮挡观察。
- 遗物开局从 `room4` 和 `room5` 的六个候选点中抽取，双方从各自基地到两个候选房间都至少经过两道门。同一游戏进程内随机重开会避开上一局的起点。进入视野后才会发现本局的隐藏遗物。
- 站在地面遗物 6 单位内、未眩晕且直线没有地图墙体时可以拾取。挡板会阻挡角色靠近，但拾取距离内的直线判定只检查地图墙体。持宝后，位置向对手公开，移动上限降为 9。
- 只能攻击对方持宝者。普通射程 6，射程药剂生效时为 8。攻击按行动前的位置判定，路径须避开墙和活动挡板。命中会取消持宝者本轮移动，让遗物在其附近的安全地面落下，并加上 5 Tick 眩晕。掉落坐标双方可见，双方都可重新拾取。
- 已经持宝时，从基地外合法走入自己的基地会自动交付。该次交付优先于同 Tick 的有效攻击与超时判定。在对方基地不会交付。结果为 `won(player)`（玩家获胜）、`won(ai)`（AI 获胜）或 `draw`（平局），终局后不再推进 Tick。

### 房间、药剂与挡板

| 房型 | 玩法 |
| --- | --- |
| 基地 | 两侧基地固定，玩家在己方基地交付。 |
| 普通房 | 开局遗物所在模板没有药剂。遗物也可能在其他房型内被击落。 |
| 道具房 | 一瓶眩晕药剂或射程药剂，靠近至 6 单位且没有墙体遮挡时尝试拾取。 |
| 陷阱房 | 房型和药剂外观与道具房相同。拾取伪装药剂会消耗它，并使你的剩余眩晕至少为 2 Tick。 |

- 背包可装两瓶真药剂。使用眩晕药剂可给对手增加 12 Tick 眩晕，全图有效。射程药剂使接下来的 3 Tick 攻击范围升到 8，拾取范围仍是 6。眩晕期间无法移动、拾取、攻击、用药或拆挡板，每个行动 Tick 会推进效果倒计时。
- 活动挡板阻挡移动和攻击。可绕行，也可在离挡板中心 7 单位内且直线无墙时，连续两 Tick 对同一块挡板执行拆除。等待、走动或其他行动会中断进度。
- 开局随机分配六个非基地房间的内容，其中含 1 组普通房、3 组道具房、2 组陷阱房。两组内容带有预置挡板。对局仍在运行时，每到第 30、60、…、270 Tick 结算后，双方都没站在里面的非基地房间会整体交换内容。地面遗物与挡板保留房内相对坐标，已拆挡板持续保持拆除，未拾取药剂重新选点。已公开的掉落坐标会一起更新，旧房型观察会清空。地图墙、门洞和基地位置固定。

### V2.0 地下城行动

- **防御**（`Q` / `guard`）占一轮，抵挡本轮的普通攻击，随后冷却 3 Tick。护盾药剂（`3` / `use shield`）在接下来的 3 Tick 内挡一次攻击。护盾被消耗后结束，重新使用只刷新时长。陷阱和眩晕药剂照常作用。
- **鉴定**（`I` / `inspect`）识别 6 单位内最近的未知药剂。洞察药剂（`4` / `use detection`）鉴定当前房间里的药剂。结果只进入执行者的知识，房间刷新后旧鉴定会失效。
- **开启宝箱**（`C` / `open_chest`）需要在未开的宝箱 6 单位内且直线无墙。成功后掉出一瓶药剂，下一轮可拾取。双方争抢遵循奇数轮玩家、偶数轮 AI 优先。打开状态会随房间内容保留。
- **传送**（`T` / `teleport`）使用 6 单位内最近的活动入口。配对端点必须活动，出口必须安全且在基地外。持宝可传送，交付仍需合法走进己方基地；行动前遭到有效命中时仍会被打断。
- 随机和种子对局每 15 Tick 以 40% 概率在无人非基地房检查一次事件，可能出现补给、宝箱或已有传送门的开关状态变化。全局消息只报告地下城发生变化，进房后才能看见具体变化。原有 30 Tick 换位仍然执行。

## Map Guide — 地图指南

每格为 100 × 100 单位。`---` 和 `|` 表示有门洞相通，中心 `#` 和地图外不可进入。六间探索房开局及刷新后的房型随内容变化，进房确认当前房型。

```text
                 X 向右增加 →
         0          100          200          300
    0       [room1]------[room4]------[room8]
               |                         |
  100       [room2]       #####       [room7]
            玩家基地       #####        AI 基地
               |                         |
  200       [room3]------[room5]------[room6]
  300
        ↓ Y 向下增加
```

| 双向连接 | 门线 | 可通行范围（含端点） |
| --- | --- | --- |
| `room1` ↔ `room2` | y = 100 | x = 40–60 |
| `room2` ↔ `room3` | y = 200 | x = 40–60 |
| `room1` ↔ `room4` | x = 100 | y = 40–60 |
| `room4` ↔ `room8` | x = 200 | y = 40–60 |
| `room3` ↔ `room5` | x = 100 | y = 240–260 |
| `room5` ↔ `room6` | x = 200 | y = 240–260 |
| `room6` ↔ `room7` | y = 200 | x = 240–260 |
| `room7` ↔ `room8` | y = 100 | x = 240–260 |

竖向门线上的点归中列房间，横向门线上的点归上方房间。例如 `(50,100)` 属于 `room1`，携宝回 `room2` 时还要向南跨过这条门线。地图外边界、房角及门洞以外的墙线都不能站立。

## Command Reference — 完整命令指南

### 文字版的 `>` 提示符

命令名和药剂名不区分大小写。输入一条命令后按 Enter，参数用空格分隔。`move` 的参数是全图绝对坐标，可用整数或小数。命令末尾不加句号。格式错误、未知输入和失败行动会让 AI 走一轮，玩家收到 `rejected(player, ...)`。

| 命令 | 参数 | 功能 | 是否消耗 Tick | 使用示例 |
| --- | --- | --- | --- | --- |
| `n` / `s` / `e` / `w` | 无 | 向北（上）、南（下）、东（右）、西（左）走一步 | 是 | `n` |
| `move` | `X Y` | 朝地图坐标移动一步 | 是 | `move 50 95` |
| `take` | 无 | 尝试拾取附近的遗物 | 是 | `take` |
| `attack` | 无 | 攻击射程内且路径畅通的对方持宝者 | 是 | `attack` |
| `take_item` | 无 | 尝试拾取 6 单位内最近的可达药剂 | 是 | `take_item` |
| `use` | `stun`、`reach`、`shield` 或 `detection` | 使用背包中指定的药剂 | 是 | `use shield` |
| `break` | 无 | 拆除附近的挡板，需要连续两次 | 是 | `break` |
| `guard` | 无 | 抵挡本轮普通攻击 | 是 | `guard` |
| `inspect` | 无 | 鉴定附近的未知药剂 | 是 | `inspect` |
| `open_chest` | 无 | 开附近的未开宝箱 | 是 | `open_chest` |
| `teleport` | 无 | 从附近活动端点传送一次 | 是 | `teleport` |
| `wait` | 无 | 原地等待，AI 照常行动 | 是 | `wait` |
| `look` | 无 | 查看 Tick、坐标、遗物、对方位置、背包和效果 | 否 | `look` |
| `help` | 无 | 显示文字版命令 | 否 | `help` |
| `quit` | 无 | 离开当前游戏循环 | 否 | `quit` |

### 桌面版窗口

| 命令 | 参数 | 功能 | 是否消耗 Tick | 使用示例 |
| --- | --- | --- | --- | --- |
| 方向键或 `W A S D` | 方向 | 上左下右移动。按住可重复，多个方向同时按住时优先后按的键 | 每步 1 | 短按 `W` |
| 点击地图或金色遗物标记 | 地图目标 | 向目标走一步 | 是 | 点击门洞另一侧 |
| `E` / 拾取宝物 | 无 | 尝试拾取地面遗物 | 是 | 提示「按 E 拾取」时按 `E` |
| `F` / 攻击 | 无 | 攻击对方持宝者 | 是 | 对方在虚线圈内时按 `F` |
| `G` / 拾取药剂 | 无 | 尝试拾取附近药剂 | 是 | 靠近药剂后按 `G` |
| `B` / 拆挡板 | 无 | 连续两次拆除同一挡板 | 每次 1 | 等第一轮反馈后再按 `B` |
| `1` / 全图眩晕 | 无 | 使用一瓶眩晕药剂 | 是 | 持有药剂时按 `1` |
| `2` / 射程 | 无 | 使用一瓶射程药剂 | 是 | 持有药剂时按 `2` |
| `3` / 护盾 | 无 | 使用一瓶护盾药剂 | 是 | 持有药剂时按 `3` |
| `4` / 洞察 | 无 | 鉴定当前房间里的药剂 | 是 | 持有药剂时按 `4` |
| `Q` / 防御 | 无 | 防御本轮普通攻击 | 是 | 按 `Q` |
| `I` / 鉴定 | 无 | 鉴定近处的未知药剂 | 是 | 靠近问号图标按 `I` |
| `C` / 开宝箱 | 无 | 开近处的未开宝箱 | 是 | 靠近棕色宝箱按 `C` |
| `T` / 传送 | 无 | 通过附近的活动端点传送一次 | 是 | 靠近紫环按 `T` |
| 空格 / 等待 | 无 | 原地等待 | 是 | 按 Space |
| `V` / 双视角、玩家视角 | 无 | 切换当前观察视角 | 否 | 按 `V` 查看 AI 路线 |
| 查看地图与侧栏 | 无 | 地图、状态、药剂数量和事件随对局更新 | 否 | 查看按钮上的 `×0` 或 `×1` |
| 重新开局 | 无 | 开一局随机新游戏 | 否，新局回到 Tick 0 | 点击「重新开局」 |
| 关闭窗口 | 无 | 正常退出桌面版 | 否 | 点击窗口关闭按钮 |

### 启动与会话

| 命令 | 参数 | 功能 | 是否消耗 Tick | 使用示例 |
| --- | --- | --- | --- | --- |
| PowerShell `python play.py` | 可选 `--shared`、`--swipl`、`--seed`；`--help` 显示参数 | 打开桌面版并自动开局 | 否 | `python play.py --shared --seed 42` |
| PowerShell `swipl` | `-q -s main.pl -g start -t halt` | 启动文字版，结束后退出进程。重运行可开新局 | 否 | `swipl -q -s main.pl -g start -t halt` |
| Prolog `start.` | 无，已加载 `main.pl` | 从 `?-` 进入文字游戏，也可重开 | 否 | `start.` |
| Prolog `halt.` | 无，在 `?-` 输入 | 退出 Prolog 进程 | 否 | `halt.` |

## Gameplay Tutorial — 新手游玩教程

以下是按当前地图和规则设计的练习步骤。开局遗物位置、道具和 AI 行动会变化，因此后半程需要看当局反馈。

1. **开局并看帮助。** 执行快速开始的任一启动命令。桌面版右侧列出按键，文字版在 `>` 输入 `help`。先确认 Tick 仍为 0。
2. **确认位置并看地图。** 文字版输入 `look`，或查看桌面侧栏和地图。初始房间为 `room2`，坐标 `(50,150)`。文字版的 `treasure=unknown` 和 `enemy=none` 表示当前没有观察到遗物和对手。文字玩家可对照上面的 ASCII 地图。
3. **先走一步。** 短按一次 `W` 或在文字版输入 `n`。按规则会从 `(50,150)` 走到 `(50,140)`，推进一个 Tick。接下来输入 `look` 或在侧栏读数，确认位置。桌面长按会继续走，要停在这里就短按。
4. **穿门探索。** 保持 `x=50` 向北穿过 `y=100` 的门进入 `room1`。文字版可逐次输入 `move 50 95`，直到抵达 `(50,95)`。再沿 `x=50` 接近 `y=50`，沿着 `y=50` 向右可过门进入 `room4`。也可从基地出发沿 `x=50` 南下，经 `room3` 转往 `room5`。撞墙就先与门洞对齐，遇到挡板就绕开或拆除。
5. **读观察反馈。** 桌面版金标是地面遗物，蓝色药剂的真假在拾取前未知。文字版用 `look` 查看，`ground(position(X,Y),seen)` 表示看见遗物，`public` 表示公开掉落。看到空房换位提示后按新视图搜房。双视角能看到 AI 已发现的信息，跨墙和拾取限制照旧。
6. **进入拾取范围。** 朝金标重复短步靠近，等蓝色拾取圈覆盖目标或侧栏提示「按 E 拾取」，再按 `E`。文字版用 `move X Y` 接近目标后输入 `take`。成功会有取得宝物的提示，文字版会出现 `picked(player)` 和 `treasure=carried(player)`。若提示 `no_relic`，先看 AI 是否已拿走，再检查距离与墙体。若提示 `stunned`，等待倒计时结束。
7. **带宝回家。** 原路或沿另一侧门洞回 `room2`，每步现在最多 9 单位。沿上侧返程时可朝门内的 `(50,110)` 移动，沿南侧则可朝 `(50,190)` 移动。合法跨入基地即交付，无需再按键。被击落后先看公开落点。眩晕可以用空格或 `wait` 经过，AI 在此期间仍会行动。
8. **看结局。** 桌面版显示「你赢了」「AI 赢了」或「超时平局」。文字版最后一行的 `status` 对应胜者或平局。需要再试时按快速开始的重开方法操作。

## AI Behaviour — AI 行为说明

AI 使用自己的观察，优先搜索、争夺遗物及交付。它会在有明确时间优势时拦截，防御近处的对手，或短暂接近补给和已知传送门。目标失效或动作连续失败时会重新评估。地面遗物一旦被发现，补给让位给夺宝或交付。

跨房路线由 Pyperplan 规划并校验。规划器缺失、失败或返回无效路线时改用本地 BFS。按 `V` 可看到实际行动理由、规划方式和路线。地图虚线标示过期房间情报，切换视角不消耗 Tick。

## Troubleshooting — 常见问题

带 **建议排查** 的步骤依据入口和错误处理代码整理。可先用环境脚本区分依赖或路径问题。

| 现象 | 原因与检查 | 处理方法 |
| --- | --- | --- |
| 找不到 SWI-Prolog | `Get-Command swipl` 找不到应用，或者桌面提示找不到 SWI-Prolog | **建议排查**。确认安装后重开 PowerShell，或给桌面版传 `--swipl` 并先用该完整路径运行 `--version`。 |
| 找不到 Python 或 Tkinter | 查看 `Get-Command python`、`python --version`，用 `python -m tkinter` 检查组件 | 本地已验证，切换到已有且附带 Tkinter 的解释器后可打开并关闭 Tk 窗口。若无可用解释器，可按快速开始安装 Python 的 Tcl/Tk 组件。 |
| 找不到 Pyperplan | `python -m pyperplan --help` 检查模块，`Get-Command pyperplan` 检查脚本入口 | **建议排查**。在启动桌面版的 Python 环境中安装。环境脚本可传 `-PyperplanPath`。只想试玩时可使用本地路线。 |
| PDDL 路径或规划异常 | 在 `Assessment` 运行 `Resolve-Path ./pddl/domain.pddl, ./pddl/problem.pddl`。游戏域按源码位置解析，开局问题是手动测试样例 | 两个项目文件已确认存在。**建议排查**。如果缺文件，确认项目副本包含 `pddl` 目录。单独调用规划器时传入该目录的 PDDL 文件。 |
| 启动失败 | 检查终端错误或窗口右侧事件，确认 `main.pl`、`play.py` 和 `src/ui_bridge.pl` 来自同一项目目录 | **建议排查**。先用文字入口检查 Prolog，再检查 Python/Tkinter 及 `--swipl` 参数。 |
| 输入没响应或格式错误 | 确认是 PowerShell、`?-` 还是游戏 `>`。桌面上一轮尚未返回时会暂缓接收操作 | **建议排查**。文字版用 `help`、`move 50 95`，先按 Enter。不要在 `>` 输入 `start.` 或 `move(50,95).`。桌面让游戏窗口获得焦点，等上一轮完成后再按键。 |
| 无法移动 | `wall` 为墙，`barrier` 为挡板，`collision` 为角色冲突，`stunned` 为眩晕 | **建议排查**。对齐门洞、绕挡板或连续拆除、与对手错开位置，或等待眩晕结束。移动距离缩短时看实际坐标。 |
| 看见遗物却拿不到 | 检查是否仍在地面、直线距离是否 ≤6、是否隔墙或眩晕 | **建议排查**。先靠近到拾取圈内并保证直线畅通，再按 `E` 或输入 `take`。 |
| AI 显示本地路径规划 | Pyperplan 缺失或没有返回有效路线，或最近一次路线用了本地规划 | **建议排查**。运行环境脚本及项目 PDDL 样例，按 `V` 查看真实目标和动作。本地最短路线仍可用于对局。 |
| 游戏结束后按键无效 | 终局停止接受游戏行动 | **建议排查**。桌面点「重新开局」，文字版重新运行启动命令；若回到 `?-`，输入 `start.`。 |

## Testing — 测试方法

所有命令从 `Assessment` 执行。四套 Prolog 测试只需要 SWI-Prolog。外部规划器实测使用环境脚本。

| 检查范围 | 现有文件或入口 |
| --- | --- |
| 环境与课程规划样例 | `./dev/check-environment.ps1` |
| 架构、入口与 PDDL 路径 | `tests/test_architecture.pl` |
| 坐标、初始化与世界换位 | `tests/test_world.pl` |
| 回合、设施、知识观察与 AI 行为 | `tests/test_round.pl`，包含隐蔽遗物、跨房视线和 AI 用药等用例 |
| 新动作、事件、种子与战术 | `tests/test_v2.pl` |
| 三类公开观察对手的种子实验 | `python -B tests/agent_trials.py --seeds 30` |

```powershell
swipl -q -s tests/test_architecture.pl -g run_tests -t halt
swipl -q -s tests/test_world.pl -g run_tests -t halt
swipl -q -s tests/test_round.pl -g run_tests -t halt
swipl -q -s tests/test_v2.pl -g run_tests -t halt
swipl -q -s tests/test_architecture.pl -s tests/test_world.pl -s tests/test_round.pl -s tests/test_v2.pl -g run_tests -t halt
```

可独立检查内置路线。下面的查询应给出从 `room7` 经 `room6` 到 `room5` 的 `local` 路线。

```powershell
swipl -q -s src/planner.pl -g "plan_route(none, room7, room5, Route, Engine), writeln(Engine-Route)" -t halt
```

已配置 Pyperplan 时，可运行项目的固定示例问题。Pyperplan 会在问题文件旁生成 `pddl/problem.pddl.soln`。

```powershell
python -m pyperplan pddl/domain.pddl pddl/problem.pddl
```

## Project Structure — 项目结构

```text
Assessment/
├── play.py                 桌面版启动入口、操作和画面
├── main.pl                 文字版入口
├── src/
│   ├── game.pl             开局、游戏循环和每 Tick 调度
│   ├── player.pl           文字命令解析和玩家动作转换
│   ├── ui_bridge.pl        桌面版与 Prolog 之间的消息接口
│   ├── config.pl           移速、距离、Tick 和 PDDL 路径配置
│   ├── world_map.pl        房间、墙、门洞、基地和位置判定
│   ├── room_contents.pl    开局房型、遗物候选点和内容换位
│   ├── world.pl            保存并更新真实对局状态
│   ├── round_rules.pl      结算双方移动、拾取、攻击和交付
│   ├── facilities.pl      药剂、挡板和安全掉落位置
│   ├── knowledge_base.pl  为双方生成各自观察
│   ├── room_events.pl      选择空房随机事件并生成待提交的内容
│   ├── tactics.pl          按观察和目标给可选战术评分
│   ├── adversary.pl       AI 选目标并决定本轮动作
│   └── planner.pl         PDDL 路线调用、校验和本地后备规划
├── pddl/                   游戏规划域和固定开局示例
├── tests/                  架构、世界状态和回合测试
├── dev/                    运行环境检查
├── docs/                   开发文档
└── pyperplan_runner.pl     课程规划样例的调用与计划读取
```

实现细节和设计背景见 [ARCHITECTURE.md](docs/ARCHITECTURE.md)、[GAME_DESIGN.md](docs/GAME_DESIGN.md) 和 [PDDL 说明](pddl/README.md)。实际游玩以本页记录的当前实现为准。

## Current Limitations — 当前限制

- 门洞始终开放。尚无开关门、机关、冲刺、临场放置挡板、主动丢弃遗物或生命值系统。
- 文字版通过 `help` 和 `look` 查询。地图、设施标记、双视角和 AI 路线显示由桌面版提供。文字版重开需回到入口，输入无效文本会推进一 Tick。
- 外部 PDDL 和 BFS 都只规划固定门洞；传送、挡板和交互由 Prolog 局部决策处理。刷新会使路线缓存失效，遇到移动阻挡也会重新择路，但局部规则无法保证所有局面都能脱离争抢或堵门。
- `--seed` 固定随机开局和事件，复现还需使用同一规划后端和行动序列。macOS 和 Linux 的完整运行尚待实测。
