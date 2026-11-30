# Relic Rush PDDL

`domain.pddl` 和 `problem.pddl` 是项目规划模型的预留位置。课程样例留在项目根目录，通过 `dev/check-environment.ps1` 独立验证。

`src/config.pl` 根据源文件位置解析这两个路径。保留一份初始规划问题用于复现默认计划，游戏中生成的问题写到各次规划独立的临时目录。每次问题生成只使用 AI 的知识快照，动态问题及其 `.soln` 文件随该次规划一并清理。
