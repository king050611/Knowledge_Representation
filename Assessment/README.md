# Relic Rush

Relic Rush 是玩家与 AI 的竞速寻宝游戏。八房间环形地图的墙、门洞和基地固定。每次随机开局重新分配非基地房间的内容，宝物在 `room4` 和 `room5` 的六个等距候选点中抽取，连续两局避开同一个确切坐标。

## 试玩

需要 SWI-Prolog 和带 Tkinter 的 Python。安装 Pyperplan 2.1 后，AI 通过它生成房间间路线。在 `Assessment` 目录运行以下命令。

```powershell
python -m pip install pyperplan==2.1
python play.py
```

找不到 `swipl` 时，用 `python play.py --swipl <swipl可执行文件>` 指定路径。Pyperplan 无法生成有效路线时，AI 使用本地最短路径，界面会显示实际规划方式。也可以用 `swipl -q -s main.pl -g start -t halt` 进入文字版。

点击窗口上方的「双视角」或按 `V`，即可在同一局中观察双方位置和已看见的物件。右侧显示 AI 的目标、本轮动作、实际移动结果和房间路线。切换视角不消耗 Tick，也不改变 AI 的观察范围。可用 `python play.py --shared` 直接打开双视角。

方向键或 `WASD` 上下左右移动。按住多个方向时，优先使用最后按下的键。点击地图或宝物金标可朝目标走一步。地图上虚线标出攻击半径，蓝色实线标出拾取半径。`E` 拾取宝物，`F` 攻击持宝者，`G` 拾取药剂，`B` 连续两轮拆挡板，`1` 使用眩晕药剂，`2` 使用射程药剂，空格等待。目标是在 300 Tick 内携带宝物进入自己的基地。

进入房间后，你和 AI 都能看见该房间中的宝物、物件和对手。普通攻击和拾取的半径均为 6，两圈重合。射程药剂可将攻击半径提高到 8，持续 3 Tick。攻击命中时，宝物当轮掉落并以金色标记显示，持宝者获得 5 Tick 眩晕。眩晕药剂全图生效，为对手增加 12 Tick 眩晕。药剂和攻击分别消耗一个行动，效果加到结算时剩余的眩晕时间上。陷阱房的伪装药剂拾取后会造成 2 Tick 眩晕，背包最多装两瓶药剂。未拾取的药剂在开局和随空房换位时随机选取室内位置。挡板阻挡移动和攻击，拆除状态随房间保留。门洞目前开放，传送门尚待接入。

## 验证

```powershell
swipl -q -s tests/test_architecture.pl -s tests/test_world.pl -s tests/test_round.pl -g run_tests -t halt
```

模块职责、待定规则和分阶段验收见 [P0 架构](docs/ARCHITECTURE.md)。

可以单独加载世界模块并用固定候选点检查初始宝物。

```powershell
swipl -q -s src/world.pl -g "initialize_world(s01), relic_state(State), writeln(State)" -t halt
```

可以单独触发一次空置非基地房间的换位，查看各组内容的来源、去向以及遗物搬迁前后的坐标。

```powershell
swipl -q -s src/world.pl -g "initialize_world(s01), relic_state(Before), shuffle_room_contents(Moves), relic_state(After), writeln(Before), writeln(Moves), writeln(After)" -t halt
```
