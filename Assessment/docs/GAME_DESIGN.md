# Game Design

## Objective and characters

You and the rival AI start with 1 gold each. The Merchant sells Fortune Potions, the Thief offers paid services, and the Minotaur hunts both competitors. The Merchant and Thief are neutral. Competitors can hinder one another with Stun Potions and contest supplies.

## Map and time

Classic has eight rooms and Dungeon has eighteen. The game randomly chooses a shared extraction room outside the two spawn rooms. A move, wait or submitted interaction advances one tick. Merely viewing or cancelling an interaction leaves the tick unchanged.

Each runner can move up to 10 units along one axis per tick. Walls constrain movement and interactions. Doorways connect adjacent rooms. When both competitors contest the same item on one tick, the player has priority on odd ticks and the AI on even ticks.

## Supplies

Dungeon starts with ten chests and seven gold piles. Classic starts with three chests and two piles. Initial piles contain 1–2 gold. A spawn room becomes an ordinary supply room once its occupant leaves for the first time and receives one chest and one gold pile. Every 30 ticks, assigned rooms without remaining supplies or an active runner or Minotaur restock their original supply types. The extraction room is excluded from placement and restocking.

| Chest outcome | Chance | Effect |
| --- | ---: | --- |
| Gold | 50% | Receive 3–8 gold. |
| Potion | 30% | Receive a Fortune or Stun Potion with equal probability. A full two-slot inventory leaves 1 gold instead. |
| Gold trap | 10% | Lose 30% of current gold, rounded down, with a minimum loss of 1 when carrying gold. |
| Stun trap | 10% | Become stunned for 6 ticks, subject to stun immunity. |

Collect ground gold or open a chest within 10 units and with a clear line of sight. A Fortune Potion doubles the next gold chest reward. The bonus remains active until that reward and does not stack.

## Potions and trading

A Stun Potion targets either the opponent or the Minotaur across the map and lasts 12 ticks. The opponent must still be in the dungeon and can resist during stun immunity. A potion that stuns the Minotaur stops its attack that tick and its movement during the stun.

- The Merchant charges 3 gold for a Fortune Potion.
- The Thief charges 2 gold for 30 ticks of private location information about the opponent and Minotaur.
- The Thief can transfer 50% of the opponent's gold and charge 40% of the buyer's pre-trade gold. Both amounts round down. The trade fails if the opponent has extracted or the transfer would be zero.

Each successful trade relocates that NPC to a different room.

## Minotaur

The Minotaur moves up to 13 units per tick. It compares routes through doorways to choose between eligible runners. It can hit within 11 units along a clear line of sight, stun the victim for at least 10 ticks and cause them to drop 60% of their gold, rounded down. It can pass through that victim while they are phased by its hit and can switch to another eligible target. The victim gains a further 10 ticks of Minotaur protection after recovering. When both runners are ineligible the Minotaur waits.

## Extraction and scoring

Leave your spawn room, enter the shared extraction room and press E or use the console interaction menu. Extraction resolves before trading and Minotaur attacks, locks your gold and removes you from the competition. Spectator Mode then reveals the remaining runner and Minotaur activity. The match finishes when both runners extract or tick 300 ends. A sole extracted runner wins. If both extract the larger gold total wins. Equal totals or two unsuccessful extractions result in a draw.
