# System Architecture

## Runtime modules

| Location | Responsibility |
| --- | --- |
| `main.pl`, `play.py` | Text and Tkinter entry points |
| `src/wealth_game.pl` | Sessions, command parsing, turn orchestration and visibility-filtered JSON |
| `src/wealth_rules.pl` | Authoritative movement proposals, loot, trading, Minotaur actions and settlement |
| `src/wealth_ai.pl` | Opponent and Minotaur scheduling, action execution and plan feedback |
| `src/wealth_knowledge.pl` | Current observations and remembered facts |
| `src/wealth_decision.pl` | Inference, utility scoring, profile parameters and risk-weighted navigation |
| `src/world_map.pl`, `src/movement.pl` | Topology, geometry packets, doorway waypoints and collision resolution |
| `src/player.pl`, `src/config.pl` | Shared input normalisation and simulation constants |
| `src/planner.pl`, `pyperplan_runner.pl` | External planner integration, plan validation and local fallback |
| `tests/`, `results/` | Regression and experiment runners, current measurements and historical data |

The older relic mode remains available for its regression suite. The wealth entry points use map geometry directly and depend on the shared movement module. The legacy `game.pl` adds its opening-room metadata, and `round_rules.pl` re-exports the same movement API for its existing callers.

## Game loop and state

```mermaid
flowchart LR
    A[Pre-turn session] --> B[Player, AI and Minotaur proposals]
    B --> C[Resolve movement]
    C --> D[Resolve extraction and interactions]
    D --> E[Apply Minotaur attack and settle]
    E --> F[Refresh supplies if still running]
    F --> G[Update AI feedback and publish view]
```

An immutable session snapshot contains each runner's position, gold, inventory, timers, shared exit, supplies, random-generator state and rival AI memory. Prolog stores timed effects as expiry ticks. It selects the session's map before processing a turn or building a view. The map selector is process-wide and the GUI protocol serves one session at a time.

## JSON and failure handling

The Tkinter client sends one newline-delimited JSON request at a time through the child process's standard streams. `new` starts a session, `view` is read-only and `turn` submits a command. An interaction selection carries the session ID, tick and option index. Prolog checks the selection on that session's map before applying it. Ordinary packets limit observations; `ai_debug` is fixed when creating a match. After a transport failure the desktop client displays an explicit disconnected state.

## External planner

The planner writes each generated problem to its own temporary directory, runs Pyperplan with a bounded wait, parses the plan and validates its action sequence before using it. Invalid or unavailable external plans fall back to local search. `pddl/domain.pddl` models room traversal, `pddl/wealth-domain.pddl` adds wealth tasks and `pddl/team-domain.pddl` supports the older team regression. [The seeded opening problem](../pddl/wealth-problem.pddl) is a runnable wealth-domain example. Course starter files and their example problems remain at the project root.
