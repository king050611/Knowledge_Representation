"""Compare profiles against the same scripted opponent on matched seeds."""

import argparse
import json
import os
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import shutil
import statistics
import subprocess
import sys


PROFILES = ("baseline", "greedy", "hunter", "survivor")


def run_profile(swipl, profile, options):
    worker = Path(__file__).with_suffix(".pl").resolve()
    command = [swipl, "-q", "-f", str(worker), "--", options.map,
               str(options.first_seed), str(options.count), profile]
    if options.external:
        command.append(sys.executable)
    output = subprocess.run(command, check=True, capture_output=True, text=True)
    rows = [json.loads(line) for line in output.stdout.splitlines()]
    if len(rows) != options.count:
        raise RuntimeError(f"{profile}: expected {options.count} matches, received {len(rows)}")
    return rows


def summarize(rows):
    count = len(rows)
    extracted = sum(row["extracted"] for row in rows)
    gold = [row["gold"] for row in rows if row["extracted"]]
    totals = {key: sum(row[key] for row in rows) for key in
              ("turns", "decision_ms", "plans", "planning_ms", "external", "pddl")}
    averages = {key: statistics.mean(row[key] for row in rows) for key in
                ("hits", "loss", "attacks", "stuns", "trades", "rooms", "switches",
                 "replans", "tick")}
    return {
        "matches": count,
        "win_rate": sum(row["winner"] == "ai" for row in rows) / count,
        "draw_rate": sum(row["winner"] == "draw" for row in rows) / count,
        "extraction_rate": extracted / count,
        "non_extraction_rate": 1 - extracted / count,
        "average_extracted_gold": statistics.mean(gold) if gold else None,
        "average_per_match": averages,
        "goal_ticks": {goal: sum(row["goals"][goal] for row in rows) for goal in rows[0]["goals"]},
        "planning_attempts": totals["external"],
        "pddl_success_rate": totals["pddl"] / totals["external"] if totals["external"] else None,
        "mean_decision_cpu_ms_per_turn": totals["decision_ms"] / totals["turns"],
        "mean_planning_wall_ms_per_task_plan": (
            totals["planning_ms"] / totals["plans"] if totals["plans"] else None
        ),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--swipl", default=os.getenv("RELIC_RUSH_SWIPL") or shutil.which("swipl"))
    parser.add_argument("--map", choices=("classic", "dungeon"), default="dungeon")
    parser.add_argument("--first-seed", type=int, default=1)
    parser.add_argument("--count", type=int, default=30)
    parser.add_argument("--profile", action="append", choices=PROFILES)
    parser.add_argument("--external", action="store_true", help="Use Pyperplan in this Python environment")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if not args.swipl or args.count < 1:
        parser.error("set --swipl to the SWI-Prolog executable and use a positive --count")
    if args.external:
        import importlib.util

        if importlib.util.find_spec("pyperplan") is None:
            parser.error("--external requires Pyperplan in this Python environment")
    profiles = args.profile or PROFILES
    with ThreadPoolExecutor(max_workers=len(profiles)) as pool:
        pending = {profile: pool.submit(run_profile, args.swipl, profile, args) for profile in profiles}
        matches = {profile: task.result() for profile, task in pending.items()}
    report = {
        "map": args.map, "first_seed": args.first_seed, "external": args.external,
        "opponent": "visible nearest loot; return at 12 gold or tick 185",
        "summary": {profile: summarize(rows) for profile, rows in matches.items()},
        "matches": matches,
    }
    if args.output:
        args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(report["summary"], indent=2))
    else:
        print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
