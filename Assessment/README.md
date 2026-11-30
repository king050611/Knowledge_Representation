# Relic Rush

Relic Rush 是 JC4002 的双人竞速寻宝项目。当前工程骨架包含 SWI-Prolog 入口、七个 P0 模块、课程规划器接入点和架构检查。游戏规则与 PDDL 模型是小组的实现任务。

在 Assessment 目录运行下面的命令。第一条加载模块并检查入口和规划文件路径。第二条用课程样例检查 Pyperplan。

```powershell
swipl -q -s tests/test_architecture.pl -g run_tests -t halt
pwsh -NoProfile -File ./dev/check-environment.ps1
```

游戏完成后用 `swipl -q -s main.pl -g start -t halt` 启动。当前的 `start/0` 会提示游戏循环待接入，并以失败状态退出。

模块职责、待定规则和分阶段验收见 [P0 架构](docs/ARCHITECTURE.md)。

本轮从 [P0 规则确认稿](docs/GAME_DESIGN.md) 开始。小组完成世界状态和测试后，按架构文档中的 W01–W12 验收。世界状态测试只需要 SWI-Prolog。
