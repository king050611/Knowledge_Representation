# Relic Rush

Relic Rush is a Prolog dungeon extraction game for a Knowledge Representation project. Players compete with an AI to collect gold, evade the Minotaur and reach a shared extraction point. The AI combines partial observations, logical inference and task planning.

## Requirements and setup

- SWI-Prolog. Make `swipl` available on your PATH.
- Python 3 with Tkinter for the desktop client. The text console runs directly in SWI-Prolog.
- Optional Pyperplan 2.1 for external STRIPS planning. Install it with `python -m pip install pyperplan==2.1`. The desktop client uses the same Python environment. For the console, make the `pyperplan` executable available on your PATH.

Run the following commands from the `Assessment` directory.

```console
python play.py
swipl -q -s main.pl -g start -t halt
```

In the desktop client, choose the map and AI strategy, then select **New Game**. For the same opening and strategy selection, use `python play.py --seed 42 --profile dungeon`. Add `--ai-debug` to inspect the opponent's decisions. If SWI-Prolog is installed outside your PATH, pass its executable with `--swipl`.

## Controls

| Desktop | Text console | Action |
| --- | --- | --- |
| WASD, arrow keys, or click | `n`, `s`, `east`, `w`, or `move X Y` | Move along one axis |
| E | `interact` or `e` | Open a chest, collect gold, trade, or confirm extraction |
| 1 | `use stun` | Select a Stun Potion target |
| 3 | `use fortune` | Activate a Fortune Potion |
| Space | `wait` | Advance one tick |
| Close window | `quit` | Quit |

## AI strategies

| Strategy | Focus |
| --- | --- |
| Baseline | Rule-based AI |
| Greedy | Wealth-oriented AI |
| Hunter | Tactical AI |
| Survivor | Risk-aware AI |
| Random | Seeded choice among Greedy, Hunter and Survivor |

The text console starts with Greedy. The three utility-based strategies share a decision pipeline and prioritise different factors.

## Testing and documentation

Run the main wealth tests with `swipl -q -f none -s tests/test_wealth.pl -s tests/test_wealth_ai.pl -g run_tests -t halt`. See the evaluation guide for the full suite, external planner checks and reproducible trial commands.

- [Game Design](docs/GAME_DESIGN.md) explains rules and scoring.
- [AI Decision-Making](docs/AI_DESIGN.md) describes the knowledge and planning model.
- [System Architecture](docs/ARCHITECTURE.md) explains modules, game state and the JSON protocol.
- [Testing and Evaluation](docs/TESTING_AND_EVALUATION.md) records tests, audit findings and experiments.
