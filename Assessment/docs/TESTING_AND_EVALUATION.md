# Testing and Evaluation

## Test environment

Verification used Windows x64, SWI-Prolog 11.0.1, Python 3.13.7 for local trials, and Python 3.12.8 with Tkinter and Pyperplan 2.1 for desktop and external planner checks.

From the Assessment directory in PowerShell, run the full suite with the following commands.

```powershell
$suites = Get-ChildItem tests/test_*.pl | ForEach-Object { '-s'; $_.FullName }
swipl -q -f none @suites -g run_tests -t halt
```

Set `RELIC_RUSH_TEST_PLANNER_PYTHON` to the executable of a Python environment containing Pyperplan to enable both external solver integration tests. Fallback tests run without Pyperplan. A solver can also run the [seeded opening problem](../pddl/wealth-problem.pddl) against the [wealth domain](../pddl/wealth-domain.pddl). This sample was generated for the first Greedy objective on Dungeon with seed 42. Pyperplan returned a move from the AI spawn into East Gate followed by exploration.

## Regression coverage and audit

The full suite passed 178 reported test entries with both external solver integrations enabled. The suite includes topology, travel and collision, refresh, effects, trading, extraction, knowledge, utility, plan execution and visibility checks. The desktop smoke test started Hunter, rendered the English map and decision panel at the minimum window size, and simulated loss of the Prolog process. Python syntax checks and a text-console start and turn also passed.

| Priority | Finding | Resolution |
| --- | --- | --- |
| P0 on process failure | After a child-process failure, the desktop accepted another command and waited indefinitely. | The transport reports a terminal error, and the window disables gameplay controls and stops automatic turns. Reopening the app starts a new connection. |
| P1 | A valid extraction action could be rejected when a second session switched the active map. | Interaction validation activates the requesting session's map. A regression test submits the original interaction after switching maps. |
| P1 | Changing only private opponent timers changed Baseline's action. | Baseline uses visible cues and lets the rule engine determine whether the proposed stun takes effect. |
| P2 | Wealth startup loaded old gameplay modules for map packets and movement. | Wealth startup uses shared topology and movement directly. The older mode still exercises these modules in regression. |

## Footprint

Physical line counts include comments and blank lines. The Prolog source count excludes the original starter file. The new shared movement module adds a small interface while removing the legacy engine from the wealth startup path. Existing legacy tests still use their original modules.

| Category | Before | After |
| --- | ---: | ---: |
| Prolog source | 25 files / 4,591 lines | 26 files / 4,598 lines |
| Python GUI | 766 lines | 789 lines |
| Project PDDL | 4 files / 139 lines | 5 files / 186 lines |
| Test scripts | 13 files / 2,755 lines | 13 files / 2,777 lines |
| Markdown documents | 5 | 5 |
| Trial JSON | 2 files | 4 files |

## Experimental method and results

Run the same experiment scripts from the Assessment directory.

```powershell
python tests/wealth_ai_trials.py --swipl (Get-Command swipl).Source --count 30 --output results/wealth-ai-trials.json
python tests/wealth_ai_trials.py --swipl (Get-Command swipl).Source --external --first-seed 42 --count 1 --profile greedy --profile hunter --profile survivor --output results/wealth-ai-pddl-trials.json
```

The current results were measured in the refactored working tree based on Git commit `5644fd3`. All profiles used Dungeon with the shared exit, sparse supplies, periodic restocking and 13-unit Minotaur movement. The scripted opponent seeks nearby visible supplies and returns to the exit at 12 gold or tick 185. The main cohort uses seeds 1–30 for each profile and the local planner. Mean extracted gold only includes successful extractions.

| Profile | Matches | Wins | Extraction | Mean extracted gold | Minotaur hits per match | Replans per match |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Baseline | 30 | 86.7% | 100.0% | 15.57 | 2.57 | 0.00 |
| Greedy | 30 | 30.0% | 80.0% | 9.42 | 4.73 | 43.73 |
| Hunter | 30 | 30.0% | 76.7% | 8.87 | 5.27 | 41.03 |
| Survivor | 30 | 40.0% | 93.3% | 8.32 | 4.23 | 30.80 |

Baseline won more often in this cohort. Its legacy route cache uses a different planning mechanism, so the task replan count covers only the three utility profiles. Mean decision CPU time ranged from 1.77 to 5.14 ms per tick in the local cohort.

The separate external cohort used seed 42. All 115 external task plans passed validation across three matches. Average planning wall time was 253–264 ms per task for the three profiles. This cohort is too small for comparing match outcomes. Planning validity measures a legal plan for a snapshot; extraction also depends on events during execution. The local trials test one opponent policy on one map.

[Current local trials](../results/wealth-ai-trials.json) and [external trials](../results/wealth-ai-pddl-trials.json) include each match, goal distribution, switches, timings and replanning. [Historical local trials](../results/history/wealth-ai-trials.json) and [historical external trials](../results/history/wealth-ai-pddl-trials.json) used the earlier individual-exit rules and are retained for provenance.
