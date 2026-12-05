# AI Decision-Making

## Knowledge and reasoning

```mermaid
flowchart LR
    A[Legal observation] --> B[Session belief]
    B --> C[Risk and opportunity inference]
    C --> D[Utility ranking]
    D --> E[Task plan]
    E --> F[Rule-checked action and feedback]
    F --> B
```

The true world contains both runners' inventories and all supply locations. The AI instead receives its own state, visible supplies, a public map and shared exit, and observable states of other actors. Paid Thief Intel reveals the opponent and Minotaur positions to its buyer for a limited time. Beliefs store observations with their ticks, for example `fact(chest(Id, Position, Status), Tick)`. A fresh room observation replaces stale contents when supplies replenish. A relocation or expired observation removes old NPC information. Unknown risk remains distinct from confirmed low risk.

Minotaur risk uses route distance, speed, reach, observed target, sighting age, room exits, the AI's protection and the amount of gold it stands to lose. Loot values account for chest probabilities, the Fortune effect and competition. Opponent gold is estimated from elapsed time, sightings and successful thefts. Combat candidates may contest known gold, use a tactical Stun Potion or intercept a plausible route to the exit. Trade candidates consider fees, bag capacity and the expected benefit. Extraction considers wealth, risk, estimated lead and return time.

## Utility and strategy profiles

The utility ranking combines expected gold `G`, information `I`, competitive value `P`, risk `R` and travel time `T`.

```text
U = wG × G + wI × I + wP × P − wR × R − wT × T
```

The five terms are scaled and capped using 8, 5, 14, 10 and 45 respectively. Low reserves increase the gold weight, carrying gold increases risk aversion and the approaching deadline increases the time penalty. Extraction can earn a profile-specific bonus based on estimated reserves and lead.

| Profile | Gold | Information | Competition | Risk | Time |
| --- | ---: | ---: | ---: | ---: | ---: |
| Greedy | 1.80 | 1.00 | 0.80 | 0.90 | 1.00 |
| Hunter | 1.35 | 0.95 | 1.80 | 1.00 | 1.00 |
| Survivor | 1.30 | 1.00 | 1.05 | 2.00 | 1.40 |

Baseline uses fixed priorities and observable tactical cues. The other profiles use the same candidate generator and change the ranking through their weights. A valid objective can persist within 0.32 utility of the top candidate. A critical threat or the extraction deadline can interrupt it.

## Planning, navigation and explanations

Prolog picks an objective and known task locations. The STRIPS problem supplies public connections, the current room and applicable task phases. An external plan can move to a Merchant, buy a Fortune Potion, use it, move to a known chest and open it. Potion ownership is an explicit precondition. The rule engine resolves actual proximity, fees, random loot and competing actions.

BFS supplies a local route when the external plan is unavailable or fails validation. Dijkstra adds danger and uncertainty costs for relevant objectives. An unavailable target, a failed prerequisite, two blocked moves, a changed objective or a critical threat can prompt replanning. Successful world events advance the corresponding task phase.

The opt-in AI Decision Panel shows the current action and remaining plan, remembered evidence, threat, candidate scores and reasons. Estimates can be wrong in a partially observed match. A good ranking or valid plan alone cannot guarantee safe extraction.
