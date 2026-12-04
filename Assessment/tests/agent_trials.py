"""Compare agents with public views, fixed world seeds and a separate player RNG."""

import argparse
from collections import Counter, deque
import json
from math import hypot
from pathlib import Path
import random
import subprocess
from time import perf_counter


STRATEGIES = ("random", "greedy", "tactical")


def request(engine, command, **fields):
    engine.stdin.write(json.dumps(dict(command=command, **fields)) + "\n")
    engine.stdin.flush()
    packet = json.loads(engine.stdout.readline())
    if not packet["ok"]:
        raise RuntimeError(packet["error"])
    return packet


def move(x, y):
    return {"kind": "move", "x": x, "y": y}


class Player:
    def __init__(self, strategy, seed, board):
        self.strategy = strategy
        self.rng = random.Random(seed)
        self.visited = {}
        self.centers = {}
        self.edges = {}
        self.bases = {}
        self.opening_rooms = board.get("opening_rooms", ("room4", "room5"))
        for room in board["rooms"]:
            left, top, right, bottom = room["bounds"]
            name = room["id"]
            self.centers[name] = ((left+right)/2, (top+bottom)/2)
            self.edges[name] = {}
            if room["base"] != "none":
                self.bases[room["base"]] = name
        for door in board["doors"]:
            fixed = door["fixed"]
            mid = (door["low"] + door["high"])/2
            point = (fixed, mid) if door["axis"] == "x" else (mid, fixed)
            a, b = door.get("rooms") or sorted(self.centers, key=lambda room: distance(
                point, self.centers[room]))[:2]
            self.edges[a][b] = self.edges[b][a] = (door["axis"], point)

    def advance(self, state, goal, target):
        room, (x, y) = state["room"], state["position"]
        if room == goal:
            return move(*target)
        pending = deque([(neighbor, neighbor) for neighbor in self.edges[room]])
        seen = {room}
        while pending:
            current, entry = pending.popleft()
            if current == goal:
                break
            if current not in seen:
                seen.add(current)
                pending.extend((neighbor, entry) for neighbor in self.edges[current])
        axis, (dx, dy) = self.edges[room][entry]
        ex, ey = self.centers[entry]
        if axis == "x":
            return move(x, dy) if y != dy else move(dx + (2 if ex > dx else -2), dy)
        return move(dx, y) if x != dx else move(dx, dy + (2 if ey > dy else -2))

    def room_nearest(self, point):
        x, y = point
        return min(self.centers, key=lambda room: hypot(x-self.centers[room][0],
                                                        y-self.centers[room][1]))

    def choose(self, state):
        pos = state["position"]
        self.visited[state["room"]] = state["tick"]
        if state["stun"]:
            return "wait"
        treasure = state["treasure"]
        trade = state.get("trade", {})
        intel = trade.get("intel")
        carrying = treasure.get("owner") == "player"
        owner = treasure.get("owner")
        enemies = {role["id"] for role in state.get("characters", ()) if role["side"] == "ai"}
        chasing = owner in (enemies or {"ai"})
        enemy = state.get("enemy")
        enemy_range = distance(pos, enemy) if enemy else float("inf")
        available = set(state["available"])
        ranges = state["ranges"]
        bag = state["inventory"]
        ready = state.get("pickup", {}).get("status") == "ready"
        can_attack = (chasing and not state["attack_cooldown"] and enemy_range <= ranges["attack"]
                      and state.get("attack", "none") in {"none", "ready"})
        if self.strategy == "random":
            candidates = ["wait"]
            candidates += [self.advance(state, room, self.centers[room]) for room in self.edges[state["room"]]]
            candidates.extend(sorted(available & {"open_chest", "take_coin"}))
            candidates.extend({"kind": "use", "potion": potion} for potion in sorted(set(bag)))
            if "take_item" in available and len(bag) < 2:
                candidates.append("take_item")
            if ready:
                candidates.append("take")
            if can_attack:
                candidates.append("attack")
            return self.rng.choice(candidates)
        if ready:
            return "take"
        if can_attack:
            return "attack"
        if carrying:
            home = self.bases["player"]
            return self.advance(state, home, self.centers[home])
        if chasing and enemy:
            if self.strategy == "tactical" and "stun" in bag and not state["enemy_stun"]:
                return {"kind": "use", "potion": "stun"}
            return self.advance(state, self.room_nearest(enemy), enemy)
        if treasure["kind"] == "ground":
            return self.advance(state, self.room_nearest(treasure["position"]), treasure["position"])
        if self.strategy == "tactical":
            if intel:
                return self.advance(state, intel["room"], intel["position"])
            last_rejected = any(e["kind"] == "rejected" and e.get("reason") == "intel_unavailable"
                                for e in state["events"])
            if ("thief" in trade.get("ready", ()) and trade["gold"] >= trade["intel_price"]
                    and not last_rejected and state["tick"] < 205):
                return {"kind":"buy", "product":"intel"}
            if len(bag) < 2:
                for offer in trade.get("offers", ()):
                    product = offer["product"]
                    if offer["stock"] and offer["price"] <= trade["gold"] and product not in bag:
                        return {"kind":"buy", "product":product}
            if "take_coin" in available:
                return "take_coin"
            if len(bag) < 2 and "take_item" in available:
                return "take_item"
            if len(bag) < 2 and "open_chest" in available:
                return "open_chest"
            if "teleport" in available and self.rng.random() < 0.15:
                return "teleport"
        choices = self.opening_rooms if state["tick"] < 30 else tuple(
            room for room in self.centers if room not in self.bases.values())
        room = min(choices, key=lambda candidate: (
            self.visited.get(candidate, -1), distance(pos, self.centers[candidate]), candidate))
        if room == state["room"]:
            return "wait"
        return self.advance(state, room, self.centers[room])


def distance(a, b):
    return hypot(a[0]-b[0], a[1]-b[1])


def trials(engine, strategy, seeds, external, profile, audit, match_options):
    total = Counter()
    actions = Counter()
    observed_totals = Counter()
    openings = {}
    longest_same_victim_streak = 0
    started = perf_counter()
    for seed in seeds:
        state = request(engine, "new", seed=seed, profile=profile, **match_options)
        player = Player(strategy, seed, state["map"])
        streak = 0
        while state["status"] == "running":
            action = player.choose(state)
            state = request(engine, "turn", action=action)
            trace = request(engine, "view", mode="shared")["ai"]["trace"]
            kind = trace["action"]["kind"]
            if kind != "move":
                actions[trace["action"].get("potion", kind)] += 1
            moved = distance(trace["from"], trace["to"]) > 0.001
            total["moves"] += kind == "move"
            total["effective_moves"] += kind == "move" and moved
            total["teleports"] += kind == "teleport"
            total["successful_teleports"] += kind == "teleport" and moved
            rejected = sum(e["kind"] == "rejected" for e in trace["events"])
            total["ai_rejected"] += rejected
            total["player_rejected"] += sum(e["kind"] == "rejected" for e in state["events"])
            stalled = bool(rejected) or (kind == "move" and not moved)
            streak = streak+1 if stalled else 0
            total["repeated_failures"] += streak > 1
            total["longest_failure_streak"] = max(total["longest_failure_streak"], streak)
            total["route_plans"] += trace["replanned"]
            total["planner_fallbacks"] += external and trace["replanned"] and state["engine"] == "local"
            for event in state["events"]:
                if event["kind"] in {"picked", "dropped"}:
                    total[event["kind"]] += 1
        total[state["winner"] or "draw"] += 1
        total["ticks"] += state["tick"]
        if audit:
            observed = request(engine, "audit")
            openings[seed] = observed.pop("opening")
            longest_same_victim_streak = max(longest_same_victim_streak, observed.pop("same_victim_streak"))
            observed_totals.update({key: value for key, value in observed.items() if key != "ok"})
    result = dict(counts=total, tactics=actions, audit=observed_totals, seconds=round(perf_counter()-started, 3))
    if audit:
        result.update(openings=openings, longest_same_victim_streak=longest_same_victim_streak)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--swipl", default="swipl")
    parser.add_argument("--planner-python")
    parser.add_argument("--seeds", type=int, default=30)
    parser.add_argument("--profile", choices=("classic", "dungeon"), default="dungeon")
    parser.add_argument("--audit", action="store_true")
    parser.add_argument("--match-mode", choices=("classic", "challenge", "team"), default="classic")
    parser.add_argument("--teammate", choices=("seeker", "hunter", "runner"), default="seeker")
    parser.add_argument("--enemy-strategies", nargs=2, choices=("seeker", "hunter", "runner"))
    parser.add_argument("--without-coordination", action="store_true")
    parser.add_argument("--player-strategy", choices=STRATEGIES,
                        help="Run one opponent strategy instead of all three")
    args = parser.parse_args()
    if args.seeds < 1:
        parser.error("--seeds must be positive")
    if args.enemy_strategies and args.match_mode == "classic":
        parser.error("--enemy-strategies requires challenge or team")
    options = dict(match_mode=args.match_mode, teammate=args.teammate,
                   coordination=not args.without_coordination)
    if args.enemy_strategies:
        options["enemy_strategies"] = args.enemy_strategies
    command = [args.swipl, "-q", "-f", "none", "-s", "src/ui_bridge.pl", "-g", "serve", "-t", "halt"]
    if args.audit:
        command[5] = "tests/agent_audit.pl"
        command[7] = "serve_audit"
    if args.planner_python:
        command.extend(["--", args.planner_python])
    with subprocess.Popen(command, cwd=args.project, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          encoding="utf-8") as engine:
        try:
            for strategy in (args.player_strategy,) if args.player_strategy else STRATEGIES:
                stats = trials(engine, strategy, range(1,args.seeds+1),
                               bool(args.planner_python), args.profile, args.audit, options)
                print(json.dumps(dict(strategy=strategy, **stats), sort_keys=True), flush=True)
        finally:
            engine.stdin.close()


if __name__ == "__main__":
    main()
