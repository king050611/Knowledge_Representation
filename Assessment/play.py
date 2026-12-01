"""Relic Rush desktop client. SWI-Prolog owns the game rules and match state."""

import argparse
import importlib.util
import json
from math import hypot
import os
from pathlib import Path
from queue import Empty, Queue
import shutil
import subprocess
import sys
from threading import Thread
import tkinter as tk
from tkinter import messagebox


ROOT = Path(__file__).resolve().parent
BACKGROUND = "#101620"
PANEL = "#182231"
FLOOR = "#232f40"
WALL = "#627388"
TEXT = "#eef5fc"
MUTED = "#a5b6c9"
PLAYER = "#64ead4"
RIVAL = "#ff8c86"
RELIC = "#ffcf6e"
POTION = "#9bc7ff"
BARRIER = "#e39a62"
FONT = "Microsoft YaHei UI" if os.name == "nt" else "TkDefaultFont"
MOVEMENT_KEYS = {"w": (0,-1), "up": (0,-1), "s": (0,1), "down": (0,1),
                 "a": (-1,0), "left": (-1,0), "d": (1,0), "right": (1,0)}


class Engine:
    def __init__(self, swipl):
        command = [swipl, "-q", "-f", "none", "-s", str(ROOT / "src" / "ui_bridge.pl"),
                   "-g", "serve", "-t", "halt"]
        if importlib.util.find_spec("pyperplan") is not None:
            interpreter = Path(sys.executable)
            if interpreter.stem.lower() == "pythonw":
                interpreter = interpreter.with_name("python.exe")
            command += ["--", str(interpreter)]
        self.process = subprocess.Popen(
            command, cwd=ROOT, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            text=True, encoding="utf-8", bufsize=1,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
        self.outgoing = Queue()
        self.incoming = Queue()
        Thread(target=self._work, daemon=True).start()

    def _work(self):
        try:
            while (request := self.outgoing.get()) is not None:
                self.process.stdin.write(json.dumps(request, separators=(",", ":")) + "\n")
                self.process.stdin.flush()
                line = self.process.stdout.readline()
                if not line:
                    raise RuntimeError("Prolog 进程已退出。")
                self.incoming.put(json.loads(line))
        except (OSError, ValueError, RuntimeError) as error:
            self.incoming.put({"ok": False, "error": str(error)})

    def request(self, payload):
        self.outgoing.put(payload)

    def close(self):
        self.outgoing.put(None)
        if self.process.poll() is None:
            self.process.terminate()
        self.process.wait(timeout=4)


class Board(tk.Canvas):
    def __init__(self, parent, on_click):
        super().__init__(parent, bg=BACKGROUND, highlightthickness=0)
        self.state = None
        self.board = None
        self.radius = 7
        self.origin = (0, 0)
        self.map_origin = (0, 0)
        self.scale = 1
        self.bind("<Configure>", lambda _: self.redraw())
        self.bind("<Button-1>", lambda event: on_click(self.to_world(event.x, event.y)))

    def to_world(self, x, y):
        left, top = self.origin
        map_left, map_top = self.map_origin
        return [round(map_left+(x-left)/self.scale, 1), round(map_top+(y-top)/self.scale, 1)]

    def point(self, x, y):
        left, top = self.origin
        map_left, map_top = self.map_origin
        return left+(x-map_left)*self.scale, top+(y-map_top)*self.scale

    def show(self, state):
        self.state = state
        self.board = state.get("map", self.board)
        self.radius = state.get("radius", self.radius)
        self.redraw()

    def redraw(self):
        self.delete("all")
        if self.board is None:
            return
        width, height = self.winfo_width(), self.winfo_height()
        self.map_origin = (min(room["bounds"][0] for room in self.board["rooms"]),
                           min(room["bounds"][1] for room in self.board["rooms"]))
        map_width = max(room["bounds"][2] for room in self.board["rooms"])-self.map_origin[0]
        map_height = max(room["bounds"][3] for room in self.board["rooms"])-self.map_origin[1]
        self.scale = min(max(10, width-34)/map_width, max(10, height-34)/map_height)
        self.origin = ((width-map_width*self.scale)/2, (height-map_height*self.scale)/2)
        for room in self.board["rooms"]:
            l, t, r, b = room["bounds"]
            x0, y0 = self.point(l, t)
            x1, y1 = self.point(r, b)
            own = room["base"] == "player"
            enemy = room["base"] == "ai"
            fill = "#193c40" if own else "#472f39" if enemy else FLOOR
            self.create_rectangle(x0, y0, x1, y1, fill=fill, outline=WALL, width=2)
            label = "你的基地" if own else "AI 基地" if enemy else room["id"].replace("room", "房间 ")
            self.create_text((x0+x1)/2, y0+18, text=label, fill=TEXT if own or enemy else MUTED,
                             font=(FONT, 10, "bold"))
            type_name = {"item": "道具房", "trap": "陷阱房", "normal": "普通房"}.get(
                self.state["types"].get(room["id"]))
            if type_name and not own and not enemy:
                self.create_text((x0+x1)/2, y0+38, text=type_name, fill=MUTED, font=(FONT, 9))
        for door in self.board["doors"]:
            d, lo, hi = door["fixed"], door["low"], door["high"]
            begin, end = ((d, lo), (d, hi)) if door["axis"] == "x" else ((lo, d), (hi, d))
            self.create_line(*self.point(*begin), *self.point(*end), fill="#80aeb6", width=4)
        px, py = self.point(*self.state["position"])
        radius = self.radius*self.scale
        self.create_oval(px-radius, py-radius, px+radius, py+radius,
                         outline=PLAYER, width=1, dash=(3, 3))
        for fixture in self.state.get("fixtures", ()):
            self.fixture(fixture)
        treasure = self.state["treasure"]
        carrier = treasure.get("owner")
        if self.state.get("enemy") is not None:
            self.token(self.state["enemy"], RIVAL, "AI", carrier == "ai", self.state.get("enemy_stun", 0))
        self.token(self.state["position"], PLAYER, "你", carrier == "player", self.state["stun"])
        if treasure["kind"] == "ground":
            self.ground_treasure(treasure["position"])
        if self.state["status"] != "running":
            self.result(width/2, height/2)

    def diamond(self, x, y, size, tag=""):
        self.create_polygon(x, y-size, x+size, y, x, y+size, x-size, y,
                            fill=RELIC, outline=BACKGROUND, width=2, tags=(tag,) if tag else ())

    def ground_treasure(self, position):
        x, y = self.point(*position)
        actors = [self.state["position"], self.state.get("enemy")]
        overlaps = any(actor is not None and hypot(x-self.point(*actor)[0], y-self.point(*actor)[1]) < 17
                       for actor in actors)
        if overlaps:
            self.create_oval(x-13, y-13, x+13, y+13, outline=RELIC, width=2, tags=("floor_treasure",))
            self.create_line(x+9, y-9, x+20, y-20, fill=RELIC, width=2, tags=("floor_treasure",))
            self.diamond(x+24, y-24, 8, "floor_treasure")
        else:
            self.diamond(x, y, 9, "floor_treasure")

    def fixture(self, fixture):
        x, y = self.point(*fixture["position"])
        if fixture["kind"] == "barrier":
            size = max(8, fixture["radius"]*self.scale)
            self.create_oval(x-size, y-size, x+size, y+size, fill="#60402f", outline=BARRIER,
                             width=2, tags=("barricade",))
            self.create_line(x-size*.6, y+size*.6, x+size*.6, y-size*.6, fill=BARRIER,
                             width=2, tags=("barricade",))
        else:
            self.create_rectangle(x-6, y-7, x+6, y+7, fill="#365070", outline=POTION,
                                  width=2, tags=("potion",))
            self.create_text(x, y, text="?", fill=TEXT, font=(FONT, 8, "bold"), tags=("potion",))

    def token(self, xy, color, label, carried, stun=0):
        x, y = self.point(*xy)
        self.create_oval(x-10, y-10, x+10, y+10, fill=color, outline=BACKGROUND, width=2)
        self.create_text(x, y, fill=BACKGROUND, text=label, font=(FONT, 8, "bold"))
        if carried:
            self.diamond(x+9, y-10, 5)
        if stun:
            self.create_text(x, y+20, fill=color, text=f"眩晕 {stun}", font=(FONT, 9, "bold"))

    def result(self, x, y):
        if self.state["status"] == "draw":
            title, color = "超时平局", RELIC
        elif self.state["winner"] == "player":
            title, color = "你赢了", PLAYER
        else:
            title, color = "AI 赢了", RIVAL
        self.create_rectangle(x-113, y-32, x+113, y+32, fill=BACKGROUND, outline=color, width=2)
        self.create_text(x, y, text=title, fill=color, font=(FONT, 19, "bold"))


class GameWindow:
    def __init__(self, window, engine):
        self.window = window
        self.engine = engine
        self.state = None
        self.busy = False
        self.running = True
        self.max_ticks = None
        self.held_keys = set()
        self.pending_keys = set()
        self.move_timer = None
        window.title("Relic Rush · 夺宝竞速")
        window.configure(bg=BACKGROUND)
        window.geometry("1030x770")
        window.minsize(764, 592)
        header = tk.Frame(window, bg=BACKGROUND)
        header.pack(fill="x", padx=22, pady=(14, 0))
        tk.Label(header, text="RELIC RUSH", bg=BACKGROUND, fg=TEXT,
                 font=(FONT, 20, "bold")).pack(side="left")
        self.tick = tk.Label(header, text="", bg=BACKGROUND, fg=MUTED, font=(FONT, 12))
        self.tick.pack(side="right")
        main = tk.Frame(window, bg=BACKGROUND)
        main.pack(fill="both", expand=True, padx=15, pady=(8, 15))
        self.board = Board(main, self.go_to)
        self.board.pack(side="left", fill="both", expand=True)
        sidebar = tk.Frame(main, bg=PANEL, width=234, padx=14, pady=15)
        sidebar.pack(side="right", fill="y", padx=(6, 0))
        sidebar.pack_propagate(False)
        self.title = self.label(sidebar, "寻找宝物", TEXT, 15, True)
        self.title.pack(anchor="w")
        self.detail = self.label(sidebar, "", MUTED)
        self.detail.pack(anchor="w", pady=(4, 10))
        self.label(sidebar, "方向键 / WASD，两键同时按可斜走", MUTED, 9).pack(anchor="w")
        self.label(sidebar, "点击地图也可朝目标走一步", MUTED, 9).pack(anchor="w")
        controls = tk.Frame(sidebar, bg=PANEL)
        controls.pack(fill="x", pady=(10, 9))
        self.take_button = self.button(controls, "拾取宝物 E", lambda: self.turn("take"))
        self.attack_button = self.button(controls, "攻击 F", lambda: self.turn("attack"))
        self.collect_button = self.button(controls, "拾取药剂 G", lambda: self.turn("take_item"))
        self.break_button = self.button(controls, "拆挡板 B · 连续两轮", lambda: self.turn("break"))
        self.wait_button = self.button(controls, "等待 空格", lambda: self.turn("wait"))
        self.action_buttons = (self.take_button, self.attack_button, self.collect_button,
                               self.break_button, self.wait_button)
        for button in self.action_buttons:
            button.pack(fill="x", pady=2)
        inventory = tk.Frame(sidebar, bg=PANEL)
        inventory.pack(fill="x", pady=(0, 8))
        self.potion_buttons = {}
        for kind, name in (("slow", "1 减速"), ("reach", "2 射程")):
            button = self.button(inventory, name, lambda kind=kind: self.use_potion(kind))
            button.pack(side="left", expand=True, fill="x", padx=2)
            self.potion_buttons[kind] = (button, name)
        self.new_button = self.button(sidebar, "重新开局", self.new, primary=True)
        self.new_button.pack(fill="x")
        self.engine_label = self.label(sidebar, "", MUTED, 10)
        self.engine_label.pack(anchor="w", pady=(12, 8))
        self.history = tk.Listbox(sidebar, bg=PANEL, fg=TEXT, borderwidth=0,
                                  highlightthickness=0, font=(FONT, 9), activestyle="none")
        self.history.pack(fill="both", expand=True)
        window.bind("<KeyPress>", self.on_key)
        window.bind("<KeyRelease>", self.on_key_release)
        window.bind("<FocusOut>", self.clear_keys)
        window.protocol("WM_DELETE_WINDOW", self.close)
        window.after(30, self.poll)
        self.new()

    @staticmethod
    def label(parent, text, color, size=11, bold=False):
        return tk.Label(parent, bg=PANEL, fg=color, text=text, anchor="w",
                        font=(FONT, size, "bold" if bold else "normal"))

    @staticmethod
    def button(parent, text, action, primary=False):
        return tk.Button(parent, text=text, command=action, relief="flat", bd=0, pady=5,
                         bg=PLAYER if primary else FLOOR, fg=BACKGROUND if primary else TEXT,
                         activebackground=PLAYER, activeforeground=BACKGROUND,
                         disabledforeground=MUTED, font=(FONT, 10, "bold"))

    def log(self, text):
        self.history.insert(0, text)
        if self.history.size() > 60:
            self.history.delete(60, tk.END)

    def new(self):
        if not self.busy:
            self.clear_keys()
            self.history.delete(0, tk.END)
            self.send({"command": "new"})

    def turn(self, action):
        if self.state and self.state["status"] == "running" and not self.busy:
            self.send({"command": "turn", "action": action})

    def go_to(self, goal):
        self.turn({"kind": "move", "x": goal[0], "y": goal[1]})

    def use_potion(self, kind):
        self.turn({"kind": "use", "potion": kind})

    def on_key(self, event):
        key = event.keysym.lower()
        if key in MOVEMENT_KEYS:
            if key not in self.held_keys:
                self.held_keys.add(key)
                self.pending_keys.add(key)
                if self.move_timer is None:
                    self.move_timer = self.window.after(55, self.repeat_move)
            return "break"
        actions = {"e": "take", "f": "attack", "g": "take_item", "b": "break", "space": "wait"}
        if key in actions:
            self.turn(actions[key])
            return "break"
        if key in {"1", "2"}:
            self.use_potion({"1": "slow", "2": "reach"}[key])
            return "break"
        return None

    def on_key_release(self, event):
        self.held_keys.discard(event.keysym.lower())

    def clear_keys(self, _event=None):
        self.held_keys.clear()
        self.pending_keys.clear()

    def repeat_move(self):
        self.move_timer = None
        if not self.busy:
            vectors = {MOVEMENT_KEYS[key] for key in self.held_keys | self.pending_keys}
            self.pending_keys.clear()
            x = sum(dx for dx, _ in vectors)
            y = sum(dy for _, dy in vectors)
            direction = ("n" if y < 0 else "s" if y > 0 else "") + ("w" if x < 0 else "e" if x > 0 else "")
            if direction:
                self.turn({"kind": "direction", "direction": direction})
        if self.running and (self.held_keys or self.pending_keys):
            self.move_timer = self.window.after(120, self.repeat_move)

    def send(self, request):
        self.busy = True
        self.sync_buttons()
        self.engine.request(request)

    def poll(self):
        try:
            response = self.engine.incoming.get_nowait()
        except Empty:
            pass
        else:
            self.busy = False
            if response.get("ok"):
                self.refresh(response)
            else:
                self.log(response.get("error", "连接失败"))
                if self.state is None:
                    self.title.config(text="启动失败")
            self.sync_buttons()
        if self.running:
            self.window.after(30, self.poll)

    def sync_buttons(self):
        active = self.state is not None and self.state["status"] == "running" and not self.busy
        for button in self.action_buttons:
            button.config(state="normal" if active else "disabled")
        bag = self.state.get("inventory", []) if self.state else []
        for kind, (button, name) in self.potion_buttons.items():
            count = bag.count(kind)
            button.config(text=f"{name} ×{count}", state="normal" if active and count else "disabled")
        self.new_button.config(state="disabled" if self.busy else "normal")

    def refresh(self, state):
        self.state = state
        self.board.show(state)
        self.max_ticks = state.get("max_ticks", self.max_ticks)
        self.tick.config(text=f"Tick {state['tick']} / {self.max_ticks}")
        treasure = state["treasure"]
        titles = {"ground": "发现宝物", "unknown": "寻找宝物"}
        title = titles.get(treasure["kind"], "你携带宝物" if treasure.get("owner") == "player" else "AI 携带宝物")
        if state["status"] == "draw":
            title = "超时平局"
        elif state["status"] == "won":
            title = "你赢了" if state["winner"] == "player" else "AI 赢了"
        self.title.config(text=title)
        coordinates = "，".join(f"{coordinate:.1f}" for coordinate in state["position"])
        effects = []
        for field, label in (("stun", "眩晕"), ("slow", "减速"), ("reach", "射程+")):
            if state.get(field):
                effects.append(f"{label} {state[field]}")
        status_text = "\n" + " · ".join(effects) if effects else ""
        self.detail.config(text=f"{state['room']} · {coordinates}{status_text}", justify="left")
        engine = {"pddl": "Pyperplan", "local": "本地路径规划", "ready": "待规划"}.get(state["engine"], state["engine"])
        self.engine_label.config(text=f"AI · {engine}")
        for event in state["events"]:
            self.log(event_message(event))

    def close(self):
        self.running = False
        self.engine.close()
        self.window.destroy()


def event_message(event):
    kind = event["kind"]
    who = "你" if event.get("actor") == "player" else "AI"
    if kind == "refreshed":
        return "空房发生换位"
    if kind == "picked":
        return f"{who}取得宝物"
    if kind == "dropped":
        return f"{who}被击中，宝物已落地"
    if kind == "won":
        return f"{who}带回了宝物"
    if kind == "trapped":
        return "触发伪装药剂陷阱"
    if kind == "breaking":
        return "正在拆挡板，再按一次 B"
    if kind == "broke":
        return "挡板已拆除"
    if kind in {"item_taken", "used"}:
        potion = {"slow": "减速药剂", "reach": "射程药剂"}[event["potion"]]
        return ("已拾取" if kind == "item_taken" else "已使用") + potion
    return {"wall": "路线受墙体阻挡", "collision": "移动发生冲突", "stunned": "眩晕中",
            "barrier": "挡板阻挡 · 可绕行或用 B 拆除", "no_item": "靠近药剂再拾取",
            "no_barrier": "靠近挡板再拆除", "bag_full": "药剂背包已满",
            "no_potion": "没有这类药剂", "no_visible_target": "可见范围内没有减速目标",
            "no_relic": "附近没有可拾取的宝物", "no_target": "攻击范围内没有可命中的持宝者"}.get(
                event.get("reason"), "动作无效")


def find_swipl(explicit):
    if explicit:
        return explicit
    candidate = os.environ.get("RELIC_RUSH_SWIPL") or shutil.which("swipl")
    if candidate:
        return candidate
    if os.name == "nt":
        path = Path(os.environ.get("ProgramFiles", "C:/Program Files")) / "swipl/bin/swipl.exe"
        if path.is_file():
            return str(path)
    raise FileNotFoundError("找不到 SWI-Prolog。请安装后使用 --swipl 指定 swipl 的路径。")


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--swipl", help="Path to the SWI-Prolog executable")
    parsed = args.parse_args()
    window = tk.Tk()
    try:
        engine = Engine(find_swipl(parsed.swipl))
    except OSError as error:
        window.withdraw()
        messagebox.showerror("Relic Rush", str(error), parent=window)
        window.destroy()
        return 1
    GameWindow(window, engine)
    window.mainloop()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
