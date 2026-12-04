# Relic Rush PDDL

`domain.pddl` 定义房间之间的移动动作。`problem.pddl` 使用默认地下城的 18 房间和 20 道双向门洞，从 `dungeon_ai` 规划到 `north_gallery`。可用 `pyperplan pddl/domain.pddl pddl/problem.pddl` 单独验证。课程样例留在项目根目录，通过 `dev/check-environment.ps1` 独立验证。

每次路线请求使用公开房间连接、AI 当前房间和从观察中选出的目标房间。动态问题写到独立临时目录，读取并验证路线后清理问题和 `.soln` 文件。Prolog 负责在门洞处移动、检查合法性，以及根据搜索结果、宝物归属和刷新事件改变目标。外部规划失败时使用本地最短路径。

`team-domain.pddl` 用于具备两名自主 AI 的阵营。动态问题声明不同的侦察员及运输者，使用已观察到的遗物房间和公开门洞。计划依次满足侦察、拾取和交付前置条件。Prolog 验证解析后的动作顺序和角色限制，逐 Tick 执行实际移动。外部调用失败时，各角色继续使用本地策略。
