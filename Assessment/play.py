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


def launch_with_tk():
    configured = os.environ.get("RELIC_RUSH_PYTHON")
    candidates = [Path(configured)] if configured else []
    if os.name == "nt" and (conda := shutil.which("conda")):
        candidates.extend(
            parent / "python.exe" for parent in Path(conda).resolve().parents
            if (parent / "conda-meta").is_dir()
        )
    current = Path(sys.executable).resolve()
    for candidate in candidates:
        if not candidate.is_file() or candidate.resolve() == current:
            continue
        try:
            probe = subprocess.run([str(candidate), "-c", "import tkinter"],
                                   capture_output=True, timeout=8,
                                   creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        except (OSError, subprocess.TimeoutExpired):
            continue
        if probe.returncode == 0:
            return subprocess.call([str(candidate), str(Path(__file__).resolve()), *sys.argv[1:]])
    print("当前 Python 缺少 Tkinter。请使用带 Tcl/Tk 的 Python，"
          "或将 RELIC_RUSH_PYTHON 设为可用的 python.exe 路径。", file=sys.stderr)
    return 1


try:
    import tkinter as tk
    from tkinter import messagebox
except ImportError:
    if __name__ != "__main__":
        raise
    raise SystemExit(launch_with_tk())


ROOT = Path(__file__).resolve().parent
BACKGROUND = "#101620"
PANEL = "#182231"
FLOOR = "#232f40"
WALL = "#627388"
TEXT = "#eef5fc"
MUTED = "#a5b6c9"
PLAYER = "#64ead4"
RIVAL = "#ff8c86"
ALLY = "#8bd7bd"
RELIC = "#ffcf6e"
POTION = "#9bc7ff"
PICKUP_RANGE = "#86dcff"
FONT = "Microsoft YaHei UI" if os.name == "nt" else "TkDefaultFont"
MOVEMENT_KEYS = {"w": "n", "up": "n", "s": "s", "down": "s",
                 "a": "w", "left": "w", "d": "e", "right": "e"}
POTIONS = {"stun": "眩晕", "reach": "射程", "unknown": "未知"}
ACTION_KEYS = {"f": "attack", "space": "wait"}
ACTION_NAMES = {"take": "拾取宝物", "attack": "攻击", "take_item": "拾取药剂",
                "wait": "等待", "use": "使用药剂", "open_chest": "开启宝箱",
                "teleport": "使用传送门", "buy": "购买", "take_coin": "拾取金币", "private": "私人行动"}
POTION_KEYS = {"1": "stun", "2": "reach"}
MAP_LABELS = {"dungeon": "地下城 · 18 房", "classic": "经典图 · 8 房"}
MATCH_LABELS = {"classic": "Classic · 1 对 1", "challenge": "Challenge · 1 对 2", "team": "Team · 2 对 2"}
STRATEGIES = {"seeker": ("Seeker", "信息增益 · 探索、搜集金币和情报"),
              "hunter": ("Hunter", "预计到达时间 · 预测撤离路线并拦截"),
              "runner": ("Runner", "风险加权 Dijkstra · 优先走安全路线交付")}
TASK_LABELS = {"search": "探索", "intercept": "拦截", "pursue": "追击", "deliver": "交付",
               "collect": "夺宝", "supply": "补给", "support": "支援", "portal": "传送",
               "stunned": "眩晕", "interact": "交互", "wait": "等待", "takeover": "接替探索",
               "team_move": "协作移动", "team_explore": "侦察", "team_take": "按计划夺宝",
               "team_wait": "等待队友"}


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
        self.origin = (0, 0)
        self.map_origin = (0, 0)
        self.scale = 1
        self.bind("<Configure>", lambda _: self.redraw())
        self.bind("<Button-1>", lambda event: on_click(self.click_target(event.x, event.y)))

    def click_target(self, x, y):
        for item in self.find_overlapping(x-3, y-3, x+3, y+3):
            if "floor_treasure" in self.gettags(item):
                return self.state["treasure"]["position"]
        return self.to_world(x, y)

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
        ai_room = self.state.get("ai", {}).get("room")
        for room in self.board["rooms"]:
            l, t, r, b = room["bounds"]
            x0, y0 = self.point(l, t)
            x1, y1 = self.point(r, b)
            own = room["base"] == "player"
            enemy = room["base"] == "ai"
            room_type = self.state["types"].get(room["id"])
            stale = room["id"] in self.state.get("stale", ())
            fill = "#193c40" if own else "#472f39" if enemy else {
                "item": "#2c3544", "normal": "#282e36"}.get(room_type, "#151a21")
            observed_by_player = room["id"] == self.state["room"]
            observed_by_ai = room["id"] == ai_room
            outline = PLAYER if observed_by_player else RIVAL if observed_by_ai else WALL
            self.create_rectangle(x0, y0, x1, y1, fill=fill, outline=outline, width=2)
            if room_type or own or enemy:
                for row in range(1, 5):
                    seam = y0 + row*(y1-y0)/5
                    self.create_line(x0+2, seam, x1-2, seam, fill="#20252d")
                    offset = (.27 if row % 2 else .62)*(x1-x0)
                    self.create_line(x0+offset, seam, x0+offset, seam+(y1-y0)/5-2, fill="#20252d")
            elif stale:
                self.create_rectangle(x0+5, y0+5, x1-5, y1-5, outline=MUTED, dash=(3,5))
            label = "你的基地" if own else "AI 基地" if enemy else room["id"].replace("room", "房间 ")
            self.create_text((x0+x1)/2, y0+18, text=label, fill=TEXT if own or enemy else MUTED,
                             font=(FONT, 10, "bold"))
            type_name = {"item": "道具房", "trap": "陷阱房", "normal": "普通房"}.get(
                room_type)
            if type_name and not own and not enemy:
                self.create_text((x0+x1)/2, y0+38, text=type_name, fill=MUTED, font=(FONT, 9))
            elif stale and not own and not enemy:
                self.create_text((x0+x1)/2, y0+38, text="情报过期", fill=MUTED, font=(FONT, 9))
        for door in self.board["doors"]:
            d, lo, hi = door["fixed"], door["low"], door["high"]
            begin, end = ((d, lo), (d, hi)) if door["axis"] == "x" else ((lo, d), (hi, d))
            self.create_line(*self.point(*begin), *self.point(*end), fill="#80aeb6", width=4)
        trace = self.state.get("ai", {}).get("trace")
        if trace and trace["from"] != trace["to"]:
            self.create_line(*self.point(*trace["from"]), *self.point(*trace["to"]),
                             fill=RIVAL, dash=(4, 3), width=2, arrow=tk.LAST, tags=("ai_step",))
        player_ranges = self.state["ranges"]
        ai_ranges = self.state.get("ai", {}).get("ranges")
        enemy = self.state.get("enemy")
        if self.state["status"] == "running":
            self.range_rings(self.state["position"], player_ranges, PLAYER, "player")
            if ai_ranges and enemy is not None:
                self.range_rings(enemy, ai_ranges, RIVAL, "ai")
        for fixture in self.state.get("fixtures", ()):
            self.fixture(fixture)
        trade = self.state.get("trade", {})
        for npc in trade.get("npcs", ()):
            x, y = self.point(*npc["position"])
            label = "商人" if npc["kind"] == "merchant" else "窃贼"
            self.create_oval(x-8,y-8,x+8,y+8,fill="#2d584e",outline="#91daa9",width=2)
            self.create_text(x,y-16,text=label,fill=TEXT,font=(FONT,9,"bold"))
        intel = trade.get("intel")
        if intel and self.state["treasure"]["kind"] == "unknown":
            x, y = self.point(*intel["position"])
            self.create_oval(x-10,y-10,x+10,y+10,outline=RELIC,dash=(2,3),width=2)
            self.create_text(x,y-18,text="私有情报",fill=RELIC,font=(FONT,9))
        treasure = self.state["treasure"]
        carrier = treasure.get("owner")
        if "characters" in self.state:
            for role in self.state["characters"]:
                if role["id"] != "player" and role["position"] is not None:
                    label = STRATEGIES[role["strategy"]][0]
                    color = ALLY if role["side"] == "player" else RIVAL
                    self.token(role["position"], color, label, carrier == role["id"],
                               role["stun"], role["id"] + "_token", None)
        elif enemy is not None:
            self.token(enemy, RIVAL, "AI", carrier == "ai", self.state.get("enemy_stun", 0),
                       "ai_token", ai_ranges)
        self.token(self.state["position"], PLAYER, "你", carrier == "player", self.state["stun"],
                   "player_token", player_ranges)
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
            self.create_oval(x-3, y-3, x+3, y+3, fill=RELIC, outline=BACKGROUND, tags=("floor_treasure",))
            self.create_line(x+3, y-3, x+20, y-20, fill=RELIC, width=2, tags=("floor_treasure",))
            self.diamond(x+24, y-24, 8, "floor_treasure")
        else:
            self.create_oval(x-14, y-14, x+14, y+14, outline="#816738", width=2)
            self.diamond(x, y, 9, "floor_treasure")

    def fixture(self, fixture):
        x, y = self.point(*fixture["position"])
        if fixture["kind"] == "chest":
            closed = fixture["state"] == "closed"
            self.create_rectangle(x-9, y-5, x+9, y+6, fill="#694329", outline="#e6ae66", width=2)
            self.create_arc(x-9, y-12, x+9, y+1, start=0, extent=180, style=tk.ARC,
                            outline="#e6ae66" if closed else "#8b745b", width=2)
            if closed:
                self.create_rectangle(x-2, y-4, x+2, y+1, fill=RELIC, outline="")
        elif fixture["kind"] == "portal":
            color = "#ad92ff" if fixture["state"] == "active" else "#6e677e"
            self.create_oval(x-9, y-12, x+9, y+12, outline=color, width=3)
            self.create_oval(x-4, y-7, x+4, y+7, outline=color, width=1)
        elif fixture["kind"] == "potion":
            self.create_rectangle(x-6, y-7, x+6, y+7, fill="#365070", outline=POTION,
                                  width=2, tags=("potion",))
            potion = fixture.get("potion", "unknown")
            label = "?" if potion == "unknown" else POTIONS.get(potion, "?")[0]
            self.create_text(x, y, text=label, fill=TEXT, font=(FONT, 8, "bold"), tags=("potion",))
        elif fixture["kind"] == "coin":
            self.create_oval(x-6,y-6,x+6,y+6,fill=RELIC,outline="#a97838",width=2)

    def range_rings(self, xy, ranges, color, tag):
        x, y = self.point(*xy)
        attack = ranges["attack"]*self.scale
        pickup = ranges["pickup"]*self.scale
        pickup_width = 3 if attack == pickup else 1.5
        self.create_oval(x-pickup, y-pickup, x+pickup, y+pickup, outline=PICKUP_RANGE, width=pickup_width,
                         tags=(f"{tag}_pickup_range",))
        self.create_oval(x-attack, y-attack, x+attack, y+attack, outline=color, dash=(4, 3), width=2,
                         tags=(f"{tag}_attack_range",))

    def token(self, xy, color, label, carried, stun, tag, ranges):
        x, y = self.point(*xy)
        size = min(5, max(1, ranges["pickup"]*self.scale-1.5)) if ranges else 4
        label_x = x+max(8, ranges["attack"]*self.scale if ranges else 0)+4
        self.create_oval(x-size, y-size, x+size, y+size, fill=color, outline="", tags=(tag,))
        self.create_text(label_x, y, anchor="w", fill=color, text=label, font=(FONT, 9, "bold"))
        if carried:
            self.diamond(label_x+3, y-13, 5)
        if stun:
            self.create_text(label_x, y+14, anchor="w", fill=color, text=f"眩晕 {stun}", font=(FONT, 9, "bold"))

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
    def __init__(self, window, engine, mode="player", seed=None, profile="dungeon"):
        self.window = window
        self.engine = engine
        self.state = None
        self.busy = False
        self.running = True
        self.max_ticks = None
        self.mode = mode
        self.seed = seed
        self.map_choice = tk.StringVar(window, value=MAP_LABELS[profile])
        self.match_choice = tk.StringVar(window, value=MATCH_LABELS["classic"])
        self.partner_choice = tk.StringVar(window, value="Seeker")
        self.held_keys = {}
        self.pending_direction = None
        self.move_timer = None
        self.interact_held = False
        self.interaction_menu = None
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
        self.mode_button = self.button(header, "双视角 V", self.toggle_mode)
        self.mode_button.pack(side="right", padx=(0, 16), ipadx=8)
        self.profile_menu = tk.OptionMenu(header, self.map_choice, *MAP_LABELS.values())
        self.profile_menu.config(bg=PANEL, fg=TEXT, relief="flat", highlightthickness=0,
                                 activebackground=FLOOR, activeforeground=TEXT, font=(FONT, 10))
        self.profile_menu.pack(side="left", padx=(12, 4))
        self.label(header, "下局地图", MUTED, 9).pack(side="left")
        main = tk.Frame(window, bg=BACKGROUND)
        main.pack(fill="both", expand=True, padx=15, pady=(8, 15))
        self.board = Board(main, self.go_to)
        self.board.pack(side="left", fill="both", expand=True)
        sidebar_panel = tk.Frame(main, bg=PANEL)
        sidebar_panel.pack(side="right", fill="y", padx=(6, 0))
        footer = tk.Frame(sidebar_panel, bg=PANEL, padx=8, pady=8)
        footer.pack(side="bottom", fill="x")
        self.new_button = self.button(footer, "开始对局", self.new, primary=True)
        self.new_button.pack(side="left", fill="x", expand=True, padx=(0, 4))
        self.interact_button = self.button(footer, "交互 E", self.interact)
        self.interact_button.pack(side="right", fill="x", expand=True, padx=(4, 0))

        self.sidebar_scroll = tk.Canvas(sidebar_panel, bg=PANEL, width=234, height=1,
                                        highlightthickness=0, yscrollincrement=16)
        scrollbar = tk.Scrollbar(sidebar_panel, orient="vertical", command=self.sidebar_scroll.yview)
        self.sidebar_scroll.configure(yscrollcommand=scrollbar.set)
        scrollbar.pack(side="right", fill="y")
        self.sidebar_scroll.pack(side="left", fill="both", expand=True)
        sidebar = tk.Frame(self.sidebar_scroll, bg=PANEL, padx=12, pady=12)
        sidebar_item = self.sidebar_scroll.create_window(0, 0, anchor="nw", window=sidebar)
        sidebar.bind("<Configure>", lambda _: self.sidebar_scroll.configure(
            scrollregion=self.sidebar_scroll.bbox("all")))
        self.sidebar_scroll.bind("<Configure>", lambda event: self.sidebar_scroll.itemconfigure(
            sidebar_item, width=event.width))
        setup = tk.Frame(sidebar, bg=PANEL)
        setup.pack(fill="x", pady=(0, 12))
        tk.OptionMenu(setup, self.match_choice, *MATCH_LABELS.values(),
                      command=self.select_match).pack(fill="x")
        self.partner_menu = tk.OptionMenu(setup, self.partner_choice,
                                          *(name for name, _ in STRATEGIES.values()),
                                          command=self.describe_partner)
        self.partner_menu.pack(fill="x", pady=(4, 0))
        self.partner_note = self.label(setup, "", MUTED, 9)
        self.partner_note.config(wraplength=204)
        self.partner_note.pack(anchor="w", pady=(4, 0))
        self.select_match()
        self.title = self.label(sidebar, "选择模式后开始", TEXT, 15, True)
        self.title.pack(anchor="w")
        self.detail = self.label(sidebar, "", MUTED)
        self.detail.pack(anchor="w", pady=(4, 10))
        self.label(sidebar, "方向键 / WASD · 上下左右", MUTED, 9).pack(anchor="w")
        self.label(sidebar, "点击地图或金标，朝目标走一步", MUTED, 9).pack(anchor="w")
        self.label(sidebar, "虚线攻击 · 蓝圈拾取 · 紫环传送门", MUTED, 9).pack(anchor="w")
        controls = tk.Frame(sidebar, bg=PANEL)
        controls.pack(fill="x", pady=(10, 9))
        self.attack_button = self.action_button(controls, "attack", "攻击 F")
        self.wait_button = self.action_button(controls, "wait", "等待 空格")
        self.action_buttons = (self.interact_button, self.attack_button, self.wait_button)
        controls.columnconfigure((0, 1), weight=1)
        for index, button in enumerate((self.attack_button, self.wait_button)):
            button.grid(row=0, column=index, sticky="ew", padx=2, pady=2)
        inventory = tk.Frame(sidebar, bg=PANEL)
        inventory.pack(fill="x", pady=(0, 8))
        self.potion_buttons = {}
        inventory.columnconfigure((0, 1), weight=1)
        for index, (key, kind) in enumerate(POTION_KEYS.items()):
            name = f"{key} {POTIONS[kind]}"
            button = self.button(inventory, name, lambda kind=kind: self.use_potion(kind))
            button.grid(row=index//2, column=index%2, sticky="ew", padx=2, pady=1)
            self.potion_buttons[kind] = (button, name)
        self.engine_label = self.label(sidebar, "", MUTED, 10)
        self.engine_label.pack(anchor="w", pady=(12, 8))
        self.ai_detail = self.label(sidebar, "", RIVAL, 9)
        self.ai_detail.config(justify="left", wraplength=204)
        self.history = tk.Listbox(sidebar, bg=PANEL, fg=TEXT, borderwidth=0,
                                  highlightthickness=0, font=(FONT, 9), activestyle="none", height=5)
        self.history.pack(fill="both", expand=True)
        window.bind("<KeyPress>", self.on_key)
        window.bind("<KeyRelease>", self.on_key_release)
        window.bind("<FocusOut>", self.clear_keys)
        for event in ("<MouseWheel>", "<Button-4>", "<Button-5>"):
            window.bind(event, self.scroll_sidebar)
        window.protocol("WM_DELETE_WINDOW", self.close)
        window.after(30, self.poll)
        self.sync_buttons()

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

    def action_button(self, parent, action, name):
        return self.button(parent, name, lambda: self.turn(action))

    def scroll_sidebar(self, event):
        canvas = str(self.sidebar_scroll)
        widget = str(event.widget)
        if widget == canvas or widget.startswith(canvas + "."):
            upward = event.num == 4 or event.delta > 0
            self.sidebar_scroll.yview_scroll(-1 if upward else 1, "units")
            return "break"

    def select_match(self, _selection=None):
        team = self.match_choice.get() == MATCH_LABELS["team"]
        self.partner_menu.config(state=tk.NORMAL if team else tk.DISABLED)
        self.describe_partner()

    def describe_partner(self, _selection=None):
        description = ""
        if self.match_choice.get() == MATCH_LABELS["team"]:
            description = next(info for name, info in STRATEGIES.values()
                               if name == self.partner_choice.get())
        self.partner_note.config(text=description)

    def new(self):
        if not self.busy and self.interaction_menu is None:
            self.clear_keys()
            self.history.delete(0, tk.END)
            profile = next(key for key, label in MAP_LABELS.items() if label == self.map_choice.get())
            mode = next(key for key, label in MATCH_LABELS.items() if label == self.match_choice.get())
            request = {"command": "new", "profile": profile, "match_mode": mode}
            if mode == "team":
                request["teammate"] = next(key for key, (name, _) in STRATEGIES.items()
                                           if name == self.partner_choice.get())
            if self.seed is not None:
                request["seed"] = self.seed
            self.send(request)

    def turn(self, action):
        if self.state and self.state["status"] == "running" and not self.busy and self.interaction_menu is None:
            if action == "attack" and (cooldown := self.state["attack_cooldown"]):
                self.log(f"攻击冷却中 · 剩余 {cooldown} Tick")
                return
            self.send({"command": "turn", "action": action})

    def toggle_mode(self):
        if self.state is not None and not self.busy and self.interaction_menu is None:
            self.clear_keys()
            mode = "player" if self.mode == "shared" else "shared"
            self.send({"command": "view", "mode": mode})

    def go_to(self, goal):
        self.turn({"kind": "move", "x": goal[0], "y": goal[1]})

    def use_potion(self, kind):
        self.turn({"kind": "use", "potion": kind})

    def interact(self):
        if self.busy or not self.state or self.state["status"] != "running" or self.interaction_menu is not None:
            return
        options = self.state["interactions"]
        if not options:
            self.log("附近没有可交互对象")
            return
        if not any(option["status"] == "ready" or option["confirm"] for option in options):
            reasons = dict.fromkeys(event_message({"kind": "rejected", "reason": option["status"]})
                                    for option in options)
            self.log(" · ".join(reasons))
            return
        if len(options) == 1 and not options[0]["confirm"]:
            self.submit_interaction(options[0], self.state)
            return
        self.choose_interaction(options)

    def submit_interaction(self, option, state):
        self.turn({"kind": "interact", "id": option["id"], "tick": state["tick"],
                   "session": state["interaction_session"]})

    def choose_interaction(self, options):
        self.clear_keys()
        state = self.state
        popup = tk.Toplevel(self.window)
        self.interaction_menu = popup
        popup.title("附近可交互对象")
        popup.configure(bg=PANEL, padx=16, pady=14)
        popup.transient(self.window)
        if any(option["offer"] for option in options):
            gold = state["trade"]["gold"]
            bag = f"{len(state['inventory'])}/{state['inventory_capacity']}"
            self.label(popup, f"金币 {gold} · 背包 {bag}", TEXT, 11, True).pack(anchor="w", pady=(0, 8))
        choices = tk.Listbox(popup, bg=FLOOR, fg=TEXT, selectbackground="#365070",
                             font=(FONT, 10), exportselection=False, width=52, height=min(len(options), 9))
        choices.pack(fill="both", expand=True)
        for option in options:
            choices.insert(tk.END, interaction_label(option, detailed=True))
        footer = tk.Frame(popup, bg=PANEL)
        footer.pack(fill="x", pady=(8, 0))

        def selected():
            indices = choices.curselection()
            return options[indices[0]] if indices else None

        def dismiss(_event=None):
            if self.interaction_menu is popup:
                self.interaction_menu = None
                self.board.delete("interaction_target")
                popup.destroy()
                self.window.focus_set()
            return "break"

        def confirm(_event=None):
            if self.interaction_menu is popup and (option := selected()) and option["status"] == "ready":
                dismiss()
                self.submit_interaction(option, state)
            return "break"

        def highlight(_event=None):
            option = selected()
            confirm_button.config(state="normal" if option and option["status"] == "ready" else "disabled")
            self.board.delete("interaction_target")
            if option:
                x, y = self.board.point(*option["position"])
                self.board.create_oval(x-14, y-14, x+14, y+14, outline=RELIC, width=2, tags="interaction_target")

        confirm_button = self.button(footer, "确认 Enter", confirm, primary=True)
        confirm_button.pack(side="left", fill="x", expand=True)
        self.button(footer, "取消 Esc", dismiss).pack(side="right", fill="x", expand=True, padx=(8, 0))
        choices.bind("<<ListboxSelect>>", highlight)
        choices.bind("<Double-Button-1>", confirm)
        popup.bind("<Return>", confirm)
        popup.bind("<Escape>", dismiss)
        popup.bind("<KeyRelease>", self.on_key_release)
        popup.protocol("WM_DELETE_WINDOW", dismiss)
        first = next((index for index, option in enumerate(options) if option["status"] == "ready"), 0)
        choices.selection_set(first)
        choices.activate(first)
        choices.see(first)
        highlight()
        popup.grab_set()
        choices.focus_set()

    def on_key(self, event):
        key = event.keysym.lower()
        if self.interaction_menu is not None:
            return "break"
        if key == "e":
            if not self.interact_held:
                self.interact_held = True
                self.interact()
            return "break"
        if key in MOVEMENT_KEYS:
            if key not in self.held_keys:
                self.held_keys[key] = MOVEMENT_KEYS[key]
                self.pending_direction = MOVEMENT_KEYS[key]
                if self.move_timer is None:
                    self.move_timer = self.window.after(55, self.repeat_move)
            return "break"
        if key in ACTION_KEYS:
            self.turn(ACTION_KEYS[key])
            return "break"
        if key in POTION_KEYS:
            self.use_potion(POTION_KEYS[key])
            return "break"
        if key == "v":
            self.toggle_mode()
            return "break"
        return None

    def on_key_release(self, event):
        key = event.keysym.lower()
        self.held_keys.pop(key, None)
        if key == "e":
            self.interact_held = False

    def clear_keys(self, _event=None):
        self.held_keys.clear()
        self.pending_direction = None

    def repeat_move(self):
        self.move_timer = None
        if not self.busy:
            direction = self.pending_direction or next(reversed(self.held_keys.values()), None)
            self.pending_direction = None
            if direction:
                self.turn({"kind": "direction", "direction": direction})
        if self.running and (self.held_keys or self.pending_direction):
            self.move_timer = self.window.after(120, self.repeat_move)

    def send(self, request):
        self.busy = True
        self.sync_buttons()
        self.engine.request({"mode": self.mode, **request})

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
            enabled = active and (button != self.attack_button or not self.state["attack_cooldown"])
            button.config(state="normal" if enabled else "disabled")
        bag = self.state.get("inventory", []) if self.state else []
        for kind, (button, name) in self.potion_buttons.items():
            count = bag.count(kind)
            button.config(text=f"{name} ×{count}", state="normal" if active and count else "disabled")
        self.new_button.config(state="disabled" if self.busy else "normal")
        self.profile_menu.config(state="disabled" if self.busy else "normal")
        self.mode_button.config(state="disabled" if self.busy or self.state is None else "normal",
                                text="玩家视角 V" if self.mode == "shared" else "双视角 V")

    def refresh(self, state):
        self.state = state
        self.mode = state.get("mode", self.mode)
        self.board.show(state)
        self.new_button.config(text="重新开局")
        if "map" in state:
            self.window.title(f"Relic Rush · {MAP_LABELS[state['map']['profile']]}")
        self.max_ticks = state.get("max_ticks", self.max_ticks)
        remaining = self.max_ticks-state["tick"]
        refresh = state.get("next_refresh")
        next_refresh = f" · 刷新 {refresh}" if refresh is not None else ""
        self.tick.config(text=f"Tick {state['tick']} · 剩余 {remaining}{next_refresh}")
        ranges = state["ranges"]
        cooldown = state["attack_cooldown"]
        attack_label = f"冷却 {cooldown} Tick" if cooldown else f"{ranges['attack']:g}"
        self.attack_button.config(text=f"攻击 F · {attack_label}")
        options = state["interactions"]
        hint = interaction_label(options[0]) if len(options) == 1 else "附近交互" if options else "交互"
        self.interact_button.config(text=f"{hint} E")
        treasure = state["treasure"]
        titles = {"ground": "发现宝物", "unknown": "寻找宝物"}
        title = titles.get(treasure["kind"], "你携带宝物" if treasure.get("owner") == "player" else "AI 携带宝物")
        if treasure["kind"] == "ground":
            source = state.get("treasure_source")
            if source == "ai":
                title = "AI 已看见宝物"
            elif source == "ally":
                title = "队友已看见宝物"
        if state["status"] == "draw":
            title = "超时平局"
        elif state["status"] == "won":
            if state.get("match_mode") == "team":
                title = "你的队伍获胜" if state["winner"] == "player" else "敌方队伍获胜"
            else:
                title = "你赢了" if state["winner"] == "player" else "AI 赢了"
        self.title.config(text=title)
        coordinates = "，".join(f"{coordinate:.1f}" for coordinate in state["position"])
        effects = []
        for field, label in (("stun", "眩晕"), ("stun_immunity", "免眩晕"), ("reach", "射程提升")):
            if state.get(field):
                effects.append(f"{label} {state[field]}")
        trade = state.get("trade", {})
        details = [f"{state['room']} · {coordinates}", f"金币 {trade.get('gold', 0)}"]
        intel = trade.get("intel")
        if intel:
            details.append(f"私有情报 · 剩余 {intel['remaining']} Tick")
        if effects:
            details.append(" · ".join(effects))
        if state["status"] == "running" and (pickup := state.get("pickup")):
            details.append(f"距宝物 {pickup['distance']:.2f} · 拾取范围 {pickup['radius']:g}")
        if state["status"] == "running" and not cooldown and state["attack"] != "none":
            details.append("按 F 攻击持宝者" if state["attack"] == "ready" else
                           event_message({"kind": "rejected", "reason": state["attack"]}))
        if not options and state["status"] == "running" and trade.get("npcs"):
            nearby = next((npc for npc in trade["npcs"] if npc["room"] == state["room"]), None)
            if nearby:
                details.append("靠近 NPC 后按 E 交易")
        for role in state.get("characters", ()):
            if role["id"] != "player" and role["side"] == "player":
                name = STRATEGIES[role["strategy"]][0]
                task = role["task"]
                purpose = TASK_LABELS.get(task["purpose"], task["purpose"]) if task else "待命"
                stun = f" · 眩晕 {role['stun']}" if role["stun"] else ""
                details.append(f"队友 {name} · {purpose}{stun}")
        self.detail.config(text="\n".join(details), justify="left")
        engine = {"pddl": "Pyperplan", "local": "本地路径规划", "risk": "风险加权路径", "team_pddl": "协作 PDDL", "ready": "待规划"}.get(state["engine"], state["engine"])
        self.engine_label.config(text=f"AI · {engine}")
        if self.mode == "shared":
            self.ai_detail.config(text=ai_summary(state["ai"]))
            if not self.ai_detail.winfo_manager():
                self.ai_detail.pack(anchor="w", before=self.history, pady=(0, 8))
        else:
            self.ai_detail.pack_forget()
        for event in state["events"]:
            self.log(event_message(event))

    def close(self):
        self.running = False
        self.engine.close()
        self.window.destroy()


def ai_summary(ai):
    trace = ai["trace"]
    seen = "宝物未知" if ai["treasure"]["kind"] == "unknown" else "已知宝物状态"
    lines = [f"AI 在 {ai['room']} · {seen}"]
    if trace is None:
        return "\n".join(lines + ["本局尚未行动"])
    purpose = {"search": "搜索", "collect": "取宝", "pursue": "追击", "deliver": "回基地",
               "stunned": "眩晕", "wait": "等待", "interact": "交互", "escape": "脱身",
               "intercept": "拦截", "supply": "补给", "portal": "传送",
               "private": "私人行动"}.get(trace["purpose"], trace["purpose"])
    lines.append(f"目标 {purpose} · {trace['goal']}")
    reason = {"advance_to_goal": "沿路线接近目标", "immediate_delivery": "本轮可进己方基地",
              "shorter_known_route": "已知传送门能缩短路线",
              "available_interaction": "当前可直接交互", "take_local_potion": "拾取附近药剂",
              "open_local_supply": "取得宝箱补给",
              "cannot_act": "眩晕中", "no_destination": "没有可选目标",
              "avoid_blocked_step": "换一步绕开连续受阻的位置",
              "approach_supply": "接近值得获取的补给", "approach_portal": "接近已知捷径",
              "merchant_purchase": "用金币补充药剂", "approach_merchant": "接近已知商人",
              "collect_coin": "补充金币"}.get(trace.get("reason"))
    if reason:
        lines.append(reason)
    action = trace["action"]
    if action["kind"] == "move":
        x, y = trace["to"]
        move = "移动未完成" if trace["from"] == trace["to"] else f"移动到 {x:.0f}, {y:.0f}"
        lines.append(f"本轮 {move}")
    else:
        name = ACTION_NAMES.get(action["kind"], action["kind"])
        lines.append(f"本轮 {name}")
    if trace["route"]:
        lines.append("路线 " + " → ".join(trace["route"]))
    if trace["events"]:
        lines.append(event_message(trace["events"][-1]))
    return "\n".join(lines)


def interaction_label(option, detailed=False):
    action, kind, offer = option["action"], option["type"], option["offer"]
    if offer:
        name = "购买遗物情报" if kind == "intel" else f"购买{POTIONS[kind]}药剂"
        if detailed:
            name += f" · {offer['price']} 金币"
            name += f" · 锁定 {offer['duration']} Tick" if kind == "intel" else f" · 库存 {offer['stock']}"
    else:
        name = f"拾取{POTIONS[kind]}药剂" if action == "take_item" else ACTION_NAMES[action]
        if detailed:
            x, y = option["position"]
            name += f" · ({x:g}, {y:g})"
    if detailed and option["status"] != "ready":
        name += " · " + event_message({"kind": "rejected", "reason": option["status"]})
    return name


def event_message(event):
    kind = event["kind"]
    who = "你" if event.get("actor") == "player" else "AI"
    if kind == "coin_taken":
        return f"{who}取得 {event['amount']} 金币"
    if kind == "bought":
        return f"{who}购买了{POTIONS.get(event['product'], event['product'])}药剂"
    if kind == "intel_bought":
        return "已获得私有遗物情报，所在房间暂时停止换位"
    description = {"refreshed": "空房发生换位", "dungeon_event": "地下城的空房发生变化",
                   "opened": f"{who}开启宝箱", "teleported": f"{who}通过传送门",
                   "picked": f"{who}取得宝物", "dropped": "攻击命中，AI 掉落宝物" if who == "AI" else "你被击中，宝物已落地",
                   "won": f"{who}带回了宝物", "trapped": "触发伪装药剂陷阱"}
    if kind in description:
        return description[kind]
    if kind in {"item_taken", "used"}:
        potion = POTIONS.get(event["potion"], "未知") + "药剂"
        return who + ("拾取了" if kind == "item_taken" else "使用了") + potion
    return {"wall": "路线受墙体阻挡", "collision": "移动发生冲突", "stunned": "眩晕中",
            "no_item": "所选药剂当前不可拾取", "bag_full": "药剂背包已满",
            "no_potion": "没有这类药剂", "stale_interaction": "交互目标已变化，请重新按 E",
            "friendly_target": "持宝者是队友",
            "attack_cooldown": "攻击冷却中",
            "attack_out_of_range": "持宝者超出攻击范围", "attack_wall": "攻击被墙体阻挡",
            "blocked": "拾取路径被挡住",
            "item_contested": "这瓶药剂已被对手抢先拾取",
            "no_coin":"附近没有金币", "coin_contested":"金币已被抢先拾取",
            "merchant_out_of_range":"超出商人交易范围", "thief_out_of_range":"超出窃贼交易范围",
            "sold_out":"药剂已售罄", "insufficient_gold":"金币不足",
            "intel_unavailable":"遗物情报当前不可购买", "unknown_product":"商品不存在",
            "trade_unavailable":"经典地图没有交易服务",
            "no_closed_chest": "附近没有未开的宝箱",
            "no_portal": "附近没有可用传送门", "portal_occupied": "传送落点当前不可用",
            "portal_blocked": "本轮传送受阻", "portal_carry": "持宝时无法传送",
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
        if local_app_data := os.environ.get("LOCALAPPDATA"):
            portable = Path(local_app_data) / "RelicRush/swipl/bin/swipl.exe"
            if portable.is_file():
                return str(portable)
    raise FileNotFoundError("找不到 SWI-Prolog。请安装后使用 --swipl 指定 swipl 的路径。")


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--swipl", help="Path to the SWI-Prolog executable")
    args.add_argument("--shared", action="store_true", help="Start in the shared view")
    args.add_argument("--seed", type=int, help="Repeat the same randomized opening and events")
    args.add_argument("--profile", choices=("classic", "dungeon"), default="dungeon")
    parsed = args.parse_args()
    window = tk.Tk()
    try:
        engine = Engine(find_swipl(parsed.swipl))
    except OSError as error:
        window.withdraw()
        messagebox.showerror("Relic Rush", str(error), parent=window)
        window.destroy()
        return 1
    GameWindow(window, engine, "shared" if parsed.shared else "player", parsed.seed, parsed.profile)
    window.mainloop()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
