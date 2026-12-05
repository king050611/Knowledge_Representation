"""Relic Rush desktop client. SWI-Prolog owns the game rules and match state."""

import argparse
import importlib.util
import json
import os
from pathlib import Path
from queue import Empty, Queue
import shutil
import subprocess
import sys
from threading import Event, Thread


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
    print("Tkinter is unavailable. Use a Python installation that includes Tcl/Tk, "
          "or set RELIC_RUSH_PYTHON to its executable.", file=sys.stderr)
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
BOSS = "#c6a1ff"
RELIC = "#ffcf6e"
PICKUP_RANGE = "#86dcff"
FONT = "Segoe UI" if os.name == "nt" else "TkDefaultFont"
MOVEMENT_KEYS = {"w": "n", "up": "n", "s": "s", "down": "s",
                 "a": "w", "left": "w", "d": "e", "right": "e"}
POTIONS = {"stun": "Stun", "fortune": "Fortune"}
ACTION_KEYS = {"space": "wait"}
POTION_KEYS = {"1": "stun", "3": "fortune"}
STUN_TARGETS = {"opponent": "Opponent", "boss": "Minotaur"}
MAP_LABELS = {"dungeon": "Dungeon (18 rooms)", "classic": "Classic (8 rooms)"}
def room_label(room_id):
    if room_id.startswith("room") and room_id[4:].isdigit():
        return f"Room {room_id[4:]}"
    return room_id.replace("_", " ").title()


class Engine:
    def __init__(self, swipl):
        command = [swipl, "-q", "-f", "none", "-s", str(ROOT / "src" / "wealth_game.pl"),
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
        self.failed = Event()
        Thread(target=self._work, daemon=True).start()

    def _work(self):
        try:
            while (request := self.outgoing.get()) is not None:
                self.process.stdin.write(json.dumps(request, separators=(",", ":")) + "\n")
                self.process.stdin.flush()
                line = self.process.stdout.readline()
                if not line:
                    raise RuntimeError("The Prolog process has exited.")
                self.incoming.put(json.loads(line))
        except (OSError, ValueError, RuntimeError) as error:
            self.failed.set()
            print(f"Prolog connection failed: {error}", file=sys.stderr)
            self.incoming.put(self.connection_error())

    @staticmethod
    def connection_error():
        return {"ok": False, "fatal": True,
                "error": "The game engine stopped. Close and reopen Relic Rush."}

    def request(self, payload):
        if self.failed.is_set():
            self.incoming.put(self.connection_error())
        else:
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
            room_id = room["id"]
            is_spawn = room_id in self.state["spawn_rooms"]
            own = is_spawn and room["base"] == "player"
            enemy = is_spawn and room["base"] == "ai"
            is_exit = room_id == self.state["exit_room"]
            observed_by_player = room_id == self.state["room"]
            fill = "#3e3829" if is_exit else "#193c40" if own else "#472f39" if enemy else "#2c3544" if observed_by_player else FLOOR
            outline = RELIC if is_exit else PLAYER if observed_by_player else WALL
            self.create_rectangle(x0, y0, x1, y1, fill=fill, outline=outline, width=2)
            if observed_by_player or own or enemy:
                for row in range(1, 5):
                    seam = y0 + row*(y1-y0)/5
                    self.create_line(x0+2, seam, x1-2, seam, fill="#20252d")
                    offset = (.27 if row % 2 else .62)*(x1-x0)
                    self.create_line(x0+offset, seam, x0+offset, seam+(y1-y0)/5-2, fill="#20252d")
            label = "Shared Extraction Point" if is_exit else "Your Spawn Point" if own else "AI Spawn Point" if enemy else room_label(room_id)
            color = RELIC if is_exit else TEXT if own or enemy else MUTED
            self.create_text((x0+x1)/2, y0+18, text=label, fill=color,
                             font=(FONT, 10, "bold"))
        for door in self.board["doors"]:
            d, lo, hi = door["fixed"], door["low"], door["high"]
            begin, end = ((d, lo), (d, hi)) if door["axis"] == "x" else ((lo, d), (hi, d))
            self.create_line(*self.point(*begin), *self.point(*end), fill="#80aeb6", width=4)
        ranges = self.state["ranges"]
        if self.state["status"] == "running" and not self.state["exited"]:
            self.pickup_ring(self.state["position"], ranges["pickup"])
        for fixture in self.state["fixtures"]:
            self.fixture(fixture)
        for npc in self.state["npcs"]:
            name = "Merchant" if npc["kind"] == "merchant" else "Thief"
            self.token(npc["position"], "#91daa9", name, 0, npc["kind"])
        if (enemy := self.state["enemy"]) is not None:
            self.token(enemy, RIVAL, "AI", self.state["enemy_stun"], "ai_token",
                       phased=self.state["enemy_boss_phasing"] > 0)
        if (boss := self.state["boss"]) is not None:
            x, y = self.point(*boss["position"])
            radius = boss["radius"]*self.scale
            self.create_oval(x-radius, y-radius, x+radius, y+radius,
                             outline=BOSS, dash=(3, 3), tags=("boss_range",))
            self.token(boss["position"], BOSS, "Minotaur", boss["stun"], "boss_token")
        if not self.state["exited"]:
            self.token(self.state["position"], PLAYER, "You", self.state["stun"], "player_token",
                       phased=self.state["boss_phasing"] > 0)
        if self.state["status"] != "running":
            self.result(width/2, height/2)

    def fixture(self, fixture):
        x, y = self.point(*fixture["position"])
        if fixture["kind"] == "chest":
            closed = fixture["state"] == "closed"
            self.create_rectangle(x-9, y-5, x+9, y+6, fill="#694329", outline="#e6ae66", width=2)
            self.create_arc(x-9, y-12, x+9, y+1, start=0, extent=180, style=tk.ARC,
                            outline="#e6ae66" if closed else "#8b745b", width=2)
            if closed:
                self.create_rectangle(x-2, y-4, x+2, y+1, fill=RELIC, outline="")
        elif fixture["kind"] == "coin":
            self.create_oval(x-6,y-6,x+6,y+6,fill=RELIC,outline="#a97838",width=2)

    def pickup_ring(self, xy, radius):
        x, y = self.point(*xy)
        size = radius*self.scale
        self.create_oval(x-size, y-size, x+size, y+size, outline=PICKUP_RANGE, width=1.5,
                         tags=("player_pickup_range",))

    def token(self, xy, color, label, stun, tag, phased=False):
        x, y = self.point(*xy)
        size = 5 if tag == "player_token" else 4
        label_x = x+12
        self.create_oval(x-size, y-size, x+size, y+size, fill="" if phased else color,
                         outline=color if phased else "", dash=(2, 2) if phased else (), tags=(tag,))
        self.create_text(label_x, y, anchor="w", fill=color, text=label, font=(FONT, 9, "bold"))
        if stun:
            effect = f"Stunned {stun} · Phased" if phased else f"Stunned {stun}"
            self.create_text(label_x, y+14, anchor="w", fill=color, text=effect, font=(FONT, 9, "bold"))

    def result(self, x, y):
        if self.state["status"] == "draw":
            title, color = "Draw", RELIC
        elif self.state["winner"] == "player":
            title, color = "Victory", PLAYER
        else:
            title, color = "Defeat", RIVAL
        self.create_rectangle(x-113, y-32, x+113, y+32, fill=BACKGROUND, outline=color, width=2)
        self.create_text(x, y, text=title, fill=color, font=(FONT, 19, "bold"))


AI_PROFILES = ("Greedy", "Hunter", "Survivor", "Baseline", "Random")


class GameWindow:
    def __init__(self, window, engine, seed=None, profile="dungeon", ai_debug=False):
        self.window = window
        self.engine = engine
        self.state = None
        self.busy = False
        self.running = True
        self.max_ticks = None
        self.seed = seed
        self.ai_debug = ai_debug
        self.ai_choice = tk.StringVar(window, value="Greedy")
        self.map_choice = tk.StringVar(window, value=MAP_LABELS[profile])
        self.held_keys = {}
        self.pending_direction = None
        self.move_timer = None
        self.wait_timer = None
        self.interact_held = False
        self.interaction_menu = None
        self.stun_menu = tk.Menu(window, tearoff=False)
        window.title("Relic Rush · Dungeon Extraction")
        window.configure(bg=BACKGROUND)
        window.geometry("1030x770")
        window.minsize(764, 592)
        header = tk.Frame(window, bg=BACKGROUND)
        header.pack(fill="x", padx=22, pady=(14, 0))
        tk.Label(header, text="RELIC RUSH", bg=BACKGROUND, fg=TEXT,
                 font=(FONT, 20, "bold")).pack(side="left")
        self.tick = tk.Label(header, text="", bg=BACKGROUND, fg=MUTED, font=(FONT, 12))
        self.tick.pack(side="right")
        self.profile_menu = tk.OptionMenu(header, self.map_choice, *MAP_LABELS.values())
        self.profile_menu.config(bg=PANEL, fg=TEXT, relief="flat", highlightthickness=0,
                                 activebackground=FLOOR, activeforeground=TEXT, font=(FONT, 10))
        self.profile_menu.pack(side="left", padx=(12, 4))
        self.label(header, "Map", MUTED, 9).pack(side="left")
        self.ai_menu = tk.OptionMenu(header, self.ai_choice, *AI_PROFILES)
        self.ai_menu.config(bg=PANEL, fg=TEXT, relief="flat", highlightthickness=0,
                            activebackground=FLOOR, activeforeground=TEXT, font=(FONT, 10))
        self.ai_menu.pack(side="left", padx=(12, 4))
        self.label(header, "AI strategy", MUTED, 9).pack(side="left")
        main = tk.Frame(window, bg=BACKGROUND)
        main.pack(fill="both", expand=True, padx=15, pady=(8, 15))
        self.board = Board(main, self.go_to)
        self.board.pack(side="left", fill="both", expand=True)
        sidebar_panel = tk.Frame(main, bg=PANEL)
        sidebar_panel.pack(side="right", fill="y", padx=(6, 0))
        footer = tk.Frame(sidebar_panel, bg=PANEL, padx=8, pady=8)
        footer.pack(side="bottom", fill="x")
        self.new_button = self.button(footer, "New Game", self.new, primary=True)
        self.new_button.pack(side="left", fill="x", expand=True, padx=(0, 4))
        self.interact_button = self.button(footer, "Interact (E)", self.interact)
        self.interact_button.pack(side="right", fill="x", expand=True, padx=(4, 0))

        self.sidebar_scroll = tk.Canvas(sidebar_panel, bg=PANEL, width=284, height=1,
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
        self.title = self.label(sidebar, "Collect gold and extract", TEXT, 15, True)
        self.title.config(wraplength=254, justify="left")
        self.title.pack(anchor="w")
        self.detail = self.label(sidebar, "", MUTED)
        self.detail.config(justify="left", wraplength=254)
        self.detail.pack(anchor="w", pady=(4, 10))
        self.label(sidebar, "Move with the arrow keys or WASD.", MUTED, 9).pack(anchor="w")
        self.label(sidebar, "Press E to interact.", MUTED, 9).pack(anchor="w")
        self.label(sidebar, "1 Stun · 3 Fortune · Space Wait", MUTED, 9).pack(anchor="w")
        controls = tk.Frame(sidebar, bg=PANEL)
        controls.pack(fill="x", pady=(10, 9))
        self.wait_button = self.action_button(controls, "wait", "Wait (Space)")
        self.wait_button.pack(fill="x", padx=2, pady=2)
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
        self.history = tk.Listbox(sidebar, bg=PANEL, fg=TEXT, borderwidth=0,
                                  highlightthickness=0, font=(FONT, 9), activestyle="none", height=5)
        self.history.pack(fill="both", expand=True)
        if self.ai_debug:
            self.debug_label = self.label(sidebar, "", MUTED, 9)
            self.debug_label.config(justify="left", wraplength=254)
            self.debug_label.pack(fill="x", pady=(10, 0))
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

    def new(self):
        if not self.busy and self.interaction_menu is None:
            self.stop_auto_wait()
            self.clear_keys()
            self.history.delete(0, tk.END)
            profile = next(key for key, label in MAP_LABELS.items() if label == self.map_choice.get())
            request = {"command": "new", "profile": profile,
                       "ai_profile": self.ai_choice.get().lower(), "ai_debug": self.ai_debug}
            if self.seed is not None:
                request["seed"] = self.seed
            self.send(request)

    def turn(self, action):
        if (self.state and self.state["status"] == "running" and not self.busy
                and not self.engine.failed.is_set() and self.interaction_menu is None):
            if self.state["exited"] and action != "wait":
                return
            self.send({"command": "turn", "action": action})

    def go_to(self, goal):
        self.turn({"kind": "move", "x": goal[0], "y": goal[1]})

    def use_potion(self, kind):
        if kind != "stun":
            self.turn({"kind": "use", "potion": kind})
            return
        if self.busy or not self.state or self.interaction_menu is not None:
            return
        targets = self.state["stun_targets"]
        if not targets:
            return
        self.clear_keys()
        self.stun_menu.delete(0, tk.END)
        for target in targets:
            self.stun_menu.add_command(
                label=STUN_TARGETS[target],
                command=lambda target=target: self.turn({"kind": "use", "potion": "stun", "target": target}))
        button, _ = self.potion_buttons["stun"]
        try:
            self.stun_menu.tk_popup(button.winfo_rootx(), button.winfo_rooty() + button.winfo_height())
        finally:
            self.stun_menu.grab_release()

    def interact(self):
        if self.busy or not self.state or self.state["status"] != "running" or self.interaction_menu is not None:
            return
        options = self.state["interactions"]
        if not options:
            self.log("Nothing is within interaction range.")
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
        popup.title("Nearby Interactions")
        popup.configure(bg=PANEL, padx=16, pady=14)
        popup.transient(self.window)
        if any(option["offer"] is not None for option in options):
            gold = state["gold"]
            self.label(popup, f"Gold {gold}", TEXT, 11, True).pack(anchor="w", pady=(0, 8))
        if any(option["type"] == "steal" for option in options):
            self.label(popup, "The fee is 40% of your gold. Both amounts are rounded down.",
                       MUTED, 9).pack(anchor="w", pady=(0, 8))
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

        confirm_button = self.button(footer, "Confirm (Enter)", confirm, primary=True)
        confirm_button.pack(side="left", fill="x", expand=True)
        self.button(footer, "Cancel (Esc)", dismiss).pack(side="right", fill="x", expand=True, padx=(8, 0))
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
                self.log(response.get("error", "Connection failed"))
                if response.get("fatal"):
                    self.stop_auto_wait()
                    self.clear_keys()
                    self.title.config(text="Game engine disconnected")
                elif self.state is None:
                    self.title.config(text="Startup failed")
            self.sync_buttons()
        if self.running:
            self.window.after(30, self.poll)

    def sync_buttons(self):
        available = not self.busy and not self.engine.failed.is_set()
        active = available and self.state is not None and self.state["status"] == "running"
        on_map = active and not self.state["exited"]
        self.wait_button.config(state="normal" if active else "disabled")
        self.interact_button.config(state="normal" if on_map else "disabled")
        bag = self.state.get("inventory", []) if self.state else []
        for kind, (button, name) in self.potion_buttons.items():
            count = bag.count(kind)
            enabled = on_map and count and (kind != "stun" or self.state["stun_targets"])
            button.config(text=f"{name} ×{count}", state="normal" if enabled else "disabled")
        self.new_button.config(state="normal" if available else "disabled")
        self.profile_menu.config(state="normal" if available else "disabled")
        self.ai_menu.config(state="normal" if available else "disabled")

    def show_decision(self, data):
        known = data["known"]
        lines = [
            "AI Decision Panel",
            f"Current Goal {data['goal']}\nThreat Level {data['threat']}",
            f"Rooms observed {len(data['rooms'])}/{len(self.board.board['rooms'])}",
            f"Action {data['selected']}\nResult {data['result']}",
            f"{data['engine']}\nDecision Reason {data['reason']}\nReplanning Reason {data['plan_reason']}",
            "Plan " + " → ".join(data["plan"]),
        ]
        best = {}
        for candidate in data["candidates"]:
            best.setdefault(candidate["category"], candidate)
        for category, item in best.items():
            lines.append(f"{category.title()} {item['utility']:.2f} · {item['target']} @ {room_label(item['room'])}")
            lines.append(f"  Gain {item['gain']:.1f} · Info {item['information']:.1f} · Competition {item['competitive']:.1f}"
                         f"\n  Risk {item['risk']:.1f} · Cost {item['travel']:.1f}")
        if known:
            lines.extend([f"AI gold {known['gold']} · Inventory {', '.join(known['bag'])}",
                          f"Opponent {known['opponent']}", f"Minotaur {known['boss']}", f"Known supplies {known['stock']}"])
        self.debug_label.config(text="\n".join(lines))

    def refresh(self, state):
        self.state = state
        self.board.show(state)
        if "map" in state:
            self.window.title(f"Relic Rush · {MAP_LABELS[state['map']['profile']]} · Seed {state['seed']}")
            self.max_ticks = state["max_ticks"]
        self.tick.config(text=f"Tick {state['tick']} · Time Remaining {self.max_ticks-state['tick']}")
        options = state["interactions"]
        title = "Extraction successful" if state["exited"] else "Collect gold"
        details = [f"{room_label(state['room'])} · Gold {state['gold']}",
                   f"Shared Extraction · {room_label(state['exit_room'])}"]
        if any(option["type"] == "steal" for option in options):
            details.append("E · Thief services")
        for field, label in (("stun", "Stunned"), ("stun_immunity", "Stun Immunity"),
                             ("sight", "Thief Intel"), ("boss_protection", "Minotaur Protection")):
            if state[field]:
                details.append(f"{label} {state[field]} ticks")
        if state["fortune"]:
            details.append("Double gold from the next gold chest")
        if state["spectator"] is not None:
            details.extend(spectator_lines(state["spectator"]))
        elif (boss := state["boss"]) is not None:
            if boss["stun"]:
                details.append(f"Minotaur stunned for {boss['stun']} ticks")
            else:
                target = {"player": "You", "ai": "AI", "none": "None"}.get(boss["target"], "None")
                details.append(f"Minotaur is pursuing {target}.")
        if state["enemy_exited"] and state["spectator"] is None:
            details.append("AI extracted")
        if (scores := state["scores"]) is not None:
            title = {"player": "Victory", "ai": "Defeat"}.get(state["winner"], "Draw")
            player = "Did not extract" if scores["player"] is None else f"{scores['player']} gold"
            ai = "Did not extract" if scores["ai"] is None else f"{scores['ai']} gold"
            details.extend((f"Your score · {player}", f"AI score · {ai}"))
        self.title.config(text=title)
        self.detail.config(text="\n".join(details), justify="left")
        self.engine_label.config(text=f"AI · {state['ai_profile'].title()}")
        if self.ai_debug:
            self.show_decision(state["ai_decision"])
        for event in state["events"]:
            self.log(event_message(event))
        if state["exited"] and state["status"] == "running" and self.wait_timer is None:
            self.wait_timer = self.window.after(60, self.wait_after_extraction)

    def wait_after_extraction(self):
        self.wait_timer = None
        if self.running and self.state and self.state["exited"]:
            self.turn("wait")

    def stop_auto_wait(self):
        if self.wait_timer is not None:
            self.window.after_cancel(self.wait_timer)
            self.wait_timer = None

    def close(self):
        self.running = False
        self.stop_auto_wait()
        self.engine.close()
        self.window.destroy()


def interaction_label(option, detailed=False):
    kind, cost = option["type"], option["offer"]
    name = {"chest": "Open Chest", "coin": "Collect Gold", "extract": "Extract",
            "fortune": "Buy Fortune Potion", "vision": "Buy Thief Intel",
            "steal": "Steal 50% of AI gold"}[kind]
    if detailed:
        if cost is not None:
            name += f" · Cost {cost} gold"
        else:
            x, y = option["position"]
            name += f" · ({x:g}, {y:g})"
    return name


def spectator_lines(activity):
    actions = {"wait": "Waiting", "stunned": "Stunned", "move": "Moving",
               "collect": "Collect Gold", "open": "Open Chest", "buy": "Trading",
               "use": "Using a Potion", "extract": "Extracted", "hit": "Hit", "blocked": "Blocked"}
    ai, boss = activity["ai"], activity["boss"]
    ai_text = actions.get(ai["action"], "Waiting")
    if ai["blocked"]:
        ai_text += " · Action failed"
    boss_text = actions[boss["action"]]
    if boss["target"] != "none":
        target = {"player": "You", "ai": "AI"}[boss["target"]]
        boss_text += f" · Target {target}"
    return ["Spectator Mode", f"AI · {ai_text}", f"Minotaur · {boss_text}"]


def event_message(event):
    kind = event["kind"]
    amount = event.get("amount", 0)
    if kind == "chest_coins":
        return f"Chest contained {amount} gold."
    if kind == "chest_potion":
        return f"Chest contained a {POTIONS[event['potion']]} Potion."
    if kind == "chest_full":
        return "Inventory full. The chest left 1 gold."
    if kind == "collected":
        return f"Collected {amount} gold."
    if kind == "trap":
        return f"A chest trap took {amount} gold." if event["trap"] == "gold" else f"A chest trap stunned you for {amount} ticks."
    if kind == "boss_hit":
        return f"The Minotaur hit you. You dropped {amount} gold."
    if kind == "bought":
        label = {"fortune": "Fortune Potion", "vision": "Thief Intel", "steal": f"Stole {amount} gold."}
        return f"Paid {event['cost']} gold · {label[event['product']]}"
    if kind == "used":
        return f"Used a {POTIONS[event['potion']]} Potion."
    if kind == "used_stun":
        return f"Used a Stun Potion on {STUN_TARGETS[event['target']]}."
    if kind == "stunned_by_ai":
        return "The AI used a Stun Potion on you."
    if kind == "extracted":
        return f"You extracted with {amount} gold." if event["actor"] == "player" else "AI extracted"
    if kind == "settled":
        return "Final scores are ready."
    return {"wall": "A wall blocks the route.", "collision": "Another character blocks that move.", "stunned": "Stunned",
            "no_chest": "This chest cannot be opened now.", "no_coin": "That gold is unavailable.",
            "no_service": "The trader is out of reach.", "no_potion": "You do not have that potion.",
            "no_stun_target": "That target is unavailable.",
            "bag_full": "Your inventory is full.", "stale_interaction": "That interaction is no longer available. Press E again.",
            "insufficient_gold": "You do not have enough gold.", "nothing_to_steal": "There is no gold to steal from the AI.",
            "no_exit": "Go to the shared extraction room and press E.", "extracted": "You have already extracted."}.get(event.get("reason"), "Invalid action.")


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
    raise FileNotFoundError("SWI-Prolog was not found. Install it or specify its executable with --swipl.")


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--swipl", help="Path to the SWI-Prolog executable")
    args.add_argument("--seed", type=int, help="Repeat the same randomized opening and events")
    args.add_argument("--profile", choices=("classic", "dungeon"), default="dungeon")
    args.add_argument("--ai-debug", action="store_true", help="Show the opponent decision panel")
    parsed = args.parse_args()
    window = tk.Tk()
    try:
        engine = Engine(find_swipl(parsed.swipl))
    except OSError as error:
        window.withdraw()
        messagebox.showerror("Relic Rush", str(error), parent=window)
        window.destroy()
        return 1
    GameWindow(window, engine, parsed.seed, parsed.profile, parsed.ai_debug)
    window.mainloop()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
