:- use_module('../src/wealth_rules', [new_state/3,extraction_point/3,runner/3]).
:- use_module('../src/wealth_knowledge', [observe_ai/3,remember_ai/3,feedback_ai/3]).
:- use_module('../src/wealth_decision', [decide/6,threat/3,risk_way/5]).
:- use_module('../src/wealth_game', [begin_match/6,advance_match/4,request_json/5]).
:- use_module('../src/world_map', [room_center/2]).
:- use_module('../src/planner', [plan_wealth/5]).
:- use_module(library(http/json), [atom_json_dict/3]).
:- use_module(library(plunit)).

:- begin_tests(wealth_ai).

test(hidden_gold_and_contents_do_not_change_observation_or_decision) :-
    new_state(classic,42,World), runner(World,ai,Ai), runner(World,player,P),
    room_center(room2,Hidden), room_center(room4,BossAt),
    Base = World.put(boss,World.boss.put(at,BossAt)),
    Changed = Base.put(_{actors:[player-P.put(gold,999),ai-Ai],
                         piles:[pile(999,Hidden,50)|Base.piles]}),
    observe_ai(Base,View,_), observe_ai(Changed,OtherView,_),
    assertion(View == OtherView), assertion(View.player == unknown),
    remember_ai(View,none,B), remember_ai(OtherView,none,C),
    decide(greedy,B,none,First,_,_), decide(greedy,C,none,Second,_,_),
    assertion(First == Second).

test(remembered_sighting_and_npc_expiry_are_session_local) :-
    observation(V),
    Seen = V.put(_{player:seen(position(250,150),0),
                   npcs:[npc(merchant,position(250,150))]}),
    remember_ai(Seen,none,First),
    Later = V.put(_{room:room1,tick:55,rooms:[room1]}),
    remember_ai(Later,First,Aged), remember_ai(Later,none,New),
    assertion(Aged.visited == [room1,room7]),
    assertion(Aged.player_history = last(seen(position(250,150),0),10,unknown)),
    assertion(Aged.view.player == unknown), assertion(Aged.stock == []),
    assertion(New.visited == [room1]), assertion(New.player_history == none).

test(purchase_feedback_drops_old_npc_location) :-
    observation(V),
    remember_ai(V.put(npcs,[npc(merchant,position(250,150))]),none,B),
    feedback_ai([bought(ai,fortune,3,0)],B,C),
    assertion(C.stock == []), assertion(C.feedback == bought(fortune)).

test(unknown_close_boss_and_boss_protection) :-
    observation(V), remember_ai(V,none,Unknown),
    threat(Unknown,room7,unknown),
    remember_ai(V.put(boss,seen(V.me.at,ai,0)),Unknown,Close),
    threat(Close,room7,critical),
    remember_ai(Close.view.put(me,V.me.put(boss_until,20)),Close,Protected),
    threat(Protected,room7,low).

test(wealth_increases_projected_loss_risk) :-
    observation(V), room_center(room6,At),
    Low = V.put(_{boss:seen(At,ai,0),me:V.me.put(gold,0)}),
    High = Low.put(me,Low.me.put(gold,24)),
    remember_ai(Low,none,Poor), remember_ai(High,none,Rich),
    relic_rush_wealth_decision:assess_risk(Poor,Estimate),
    relic_rush_wealth_decision:assess_risk(Rich,ProtectedWealth),
    assertion(ProtectedWealth.risks.room6 > Estimate.risks.room6).

test(deadline_overrides_high_value_loot) :-
    observation(V), room_center(room8,At),
    NearEnd = V.put(_{tick:280,coins:[coin(40,At,40)]}),
    remember_ai(NearEnd,none,B),
    decide(greedy,B,none,job(extract,V.exit_room,urgent_exit,[step(extract,V.exit_at)]),[],deadline).

test(profiles_prefer_loot_ambush_and_safety_in_same_scene) :-
    observation(V), At = V.me.at, room_center(room6,Other),
    Enemy = position(240,147), Boss = position(240,150),
    Scene = V.put(_{player:seen(Enemy,0),boss:seen(Boss,player,0),stun_targets:[boss,opponent],
                     coins:[coin(90,At,10),coin(91,Other,9)]}),
    remember_ai(Scene,none,Raw),
    B = Raw.put(risks,risk{room1:1,room2:1,room3:1,room4:1,room5:1,room6:0,room7:4,room8:2}),
    decide(greedy,B,none,job(loot,_,_,_),_,_),
    decide(hunter,B,none,job(combat,_,ambush,_),_,_),
    decide(survivor,B,none,job(loot,room6,91,_),_,_).

test(close_utility_retains_the_active_target) :-
    observation(V), At = V.me.at, At = position(X,Y), NX is X+2,
    Near = position(NX,Y),
    remember_ai(V.put(coins,[coin(90,At,10),coin(91,Near,10)]),none,B),
    Held = job(loot,room7,91,[step(collect(91),Near)]),
    decide(greedy,B,Held,Held,_,retained_goal).

test(trade_candidates_require_stock_space_and_positive_steal_value) :-
    observation(V), At = V.me.at, Enemy = position(200,240),
    Options = V.put(_{tick:100,player:seen(Enemy,0),
                      npcs:[npc(merchant,At),npc(thief,At)],chests:[chest(c,At,closed)]}),
    remember_ai(Options,none,Belief),
    decide(greedy,Belief,none,_,Candidates,_),
    assertion(member(ranked(_,job(trade,room7,fortune(c),_),_),Candidates)),
    assertion(member(ranked(_,job(trade,room7,steal,_),values(Gain,_,_,_,_)),Candidates)),
    once(member(ranked(_,job(trade,room7,steal,_),values(Gain,_,_,_,_)),Candidates)),
    assertion(Gain > 0),
    Full = Options.put(me,Options.me.put(_{gold:30,bag:[stun,stun]})),
    remember_ai(Full,none,Blocked),
    decide(greedy,Blocked,none,_,Others,_),
    assertion(\+ member(ranked(_,job(trade,_,fortune(_),_),_),Others)),
    assertion(\+ member(ranked(_,job(trade,_,steal,_),_),Others)).

test(risk_path_avoids_hazardous_shortcut) :-
    observation(V), remember_ai(V,none,Raw),
    B = Raw.put(risks,risk{room1:0,room2:0,room3:9,room4:0,room5:9,room6:0,room7:0,room8:0}),
    risk_way(B,room7,room2,Route,_),
    assertion(Route == [room8,room4,room1,room2]).

test(fallback_produces_crossings_and_services) :-
    new_state(classic,42,_), wealth_tasks(Tasks),
    plan_wealth(command('missing-wealth-planner',[]),room7,Tasks,Steps,local),
    assertion(Steps == [cross(room8),buy_fortune,use_fortune,cross(room4),open_chest]).

test(real_external_wealth_plan, [condition(getenv('RELIC_RUSH_TEST_PLANNER_PYTHON',_))]) :-
    getenv('RELIC_RUSH_TEST_PLANNER_PYTHON',Python),
    new_state(classic,42,_), wealth_tasks(Tasks),
    plan_wealth(command(Python,['-m',pyperplan]),room7,Tasks,Steps,pddl),
    assertion(Steps == [cross(room8),buy_fortune,use_fortune,cross(room4),open_chest]).

test(vanished_target_is_replanned_and_commands_remain_legal) :-
    begin_match(none,classic,42,greedy,false,S),
    runner(S.world,ai,Ai), At = Ai.at,
    W = S.world.put(piles,[pile(901,At,15),pile(902,At,12)]),
    B = S.brain.put(_{goal:job(loot,room7,903,[step(collect(903),At)]),
                      plan:[step(collect(903),At)]}),
    advance_match(wait,S.put(_{world:W,brain:B}),Next,Events),
    assertion(Next.brain.plan_reason == prerequisite_lost),
    assertion(member(collected(ai,15),Events)).

test(fortune_plan_advances_only_on_successful_round_events) :-
    begin_match(none,classic,42,greedy,false,S),
    runner(S.world,ai,Ai), runner(S.world,player,Player), At = Ai.at,
    room_center(room3,BossAt), room_center(room6,Thief),
    W = S.world.put(_{actors:[player-Player,ai-Ai.put(gold,8)],
                      boss:S.world.boss.put(at,BossAt), npcs:[merchant-At,thief-Thief],
                      chests:[chest(fortune_chest,At,closed)],piles:[]}),
    advance_match(wait,S.put(world,W),Bought,Purchase),
    assertion(member(bought(ai,fortune,3,0),Purchase)),
    assertion(Bought.brain.progress == 1),
    advance_match(wait,Bought,Used,Dose),
    assertion(member(used(ai,fortune),Dose)),
    assertion(Used.brain.progress == 2),
    advance_match(wait,Used,Opened,Results),
    assertion(member(opened(ai,_),Results)),
    assertion(Opened.brain.plan == []).

test(interleaved_maps_keep_separate_observations) :-
    begin_match(none,classic,42,greedy,false,Classic),
    begin_match(none,dungeon,42,hunter,false,Dungeon),
    advance_match(wait,Classic,ClassicNext,_),
    advance_match(wait,Dungeon,DungeonNext,_),
    assertion(ClassicNext.brain.belief.visited == [room7]),
    assertion(DungeonNext.brain.belief.visited == [dungeon_ai]).

test(debug_is_per_match_and_random_profile_is_seeded) :-
    New = '{"command":"new","ai_profile":"random","seed":43}',
    request_json(New,none,none,Private,Normal),
    atom_json_dict(Normal,Packet,[value_string_as(atom)]),
    assertion(\+ get_dict(ai_decision,Packet,_)),
    request_json('{"command":"view","ai_debug":true}',none,Private,_,Attempt),
    atom_json_dict(Attempt,StillPrivate,[]), assertion(\+ get_dict(ai_decision,StillPrivate,_)),
    request_json('{"command":"new","ai_profile":"random","seed":43,"ai_debug":true}',
                 none,none,Debug,_),
    request_json('{"command":"turn","action":"wait"}',none,Debug,_,Json),
    atom_json_dict(Json,TracePacket,[value_string_as(atom)]),
    assertion(Packet.ai_profile == TracePacket.ai_profile),
    assertion(is_dict(TracePacket.ai_decision)).

observation(V) :-
    new_state(classic,42,State), runner(State,ai,Ai), room_center(room7,At),
    extraction_point(State,ExitRoom,ExitAt),
    V = observation{tick:10,limit:300,room:room7,me:Ai.put(_{at:At,explored:true,gold:5}),
                    exit_room:ExitRoom,exit_at:ExitAt,spawn_rooms:[room2],
                    rooms:[room7],options:[],stun_targets:[],boss:unknown,player:unknown,
                    chests:[],coins:[],npcs:[]}.

wealth_tasks([task(buy_potion,room8,buy_fortune), task(use_potion,room8,use_fortune),
              task(open_chest,room4,open_chest)]).

:- end_tests(wealth_ai).
