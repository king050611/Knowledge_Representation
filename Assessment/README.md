# Relic Rush

Relic Rush 是玩家与 AI 的竞速寻宝游戏。八房间环形地图的墙、门洞和基地固定。每次随机开局重新分配非基地房间的内容，宝物在 `room4` 和 `room5` 的六个等距候选点中抽取，连续两局避开同一个确切坐标。

## 试玩

需要 SWI-Prolog 和带 Tkinter 的 Python。安装 Pyperplan 2.1 后，AI 通过它生成房间间路线。在 `Assessment` 目录运行以下命令。

```powershell
python -m pip install pyperplan==2.1
python play.py
```

找不到 `swipl` 时，用 `python play.py --swipl <swipl可执行文件>` 指定路径。Pyperplan 无法生成有效路线时，AI 使用本地最短路径，界面会显示实际规划方式。也可以用 `swipl -q -s main.pl -g start -t halt` 进入文字版。

方向键或 `WASD` 移动，两键同时按可斜走。点击地图也可以朝该点走一步。`E` 拾取宝物，`F` 攻击持宝者，`G` 拾取药剂，`B` 连续两轮拆挡板，`1` 使用减速药剂，`2` 使用射程药剂，空格等待。目标是在 300 Tick 内携带宝物进入自己的基地。

攻击命中时，宝物当轮掉落并以金色标记显示，持宝者随后眩晕 5 轮。视野内的挡板和药剂会显示在地图上。道具房有可拾取药剂，陷阱房的伪装药剂拾取后会造成 2 轮眩晕。背包最多两瓶，两种药剂当前均持续 3 轮。挡板阻挡移动和攻击，拆除状态随房间保留。门洞目前开放，传送门尚待接入。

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
