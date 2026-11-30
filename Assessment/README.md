# Relic Rush

Relic Rush 是 JC4002 的双人竞速寻宝项目。Stage 2 已实现 P0 配置、八房间地图、随机或固定开局、世界查询和重置。

在 Assessment 目录运行以下命令。第一条运行架构和世界状态测试，第二条用课程样例检查 Pyperplan。

```powershell
swipl -q -s tests/test_architecture.pl -s tests/test_world.pl -g run_tests -t halt
pwsh -NoProfile -File ./dev/check-environment.ps1
```

游戏完成后用 `swipl -q -s main.pl -g start -t halt` 启动。当前的 `start/0` 会提示游戏循环待接入，并以失败状态退出。

模块职责、待定规则和分阶段验收见 [P0 架构](docs/ARCHITECTURE.md)。

Stage 2 的世界状态与边界用例全部通过。可以单独加载世界模块并用固定候选点检查初始遗物。

```powershell
swipl -q -s src/world.pl -g "initialize_world(s01), relic_state(State), writeln(State)" -t halt
```
