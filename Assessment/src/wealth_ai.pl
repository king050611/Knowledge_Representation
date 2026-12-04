:- module(relic_rush_wealth_ai, [new_brain/1, new_brain/2, next_actions/7, record_outcome/5, decision_trace/2]).

:- use_module(config, [game_parameter/2]).
:- use_module(world_map, [room/2, room_at/3, room_center/2, distance/3]).
:- use_module(planner, [plan_route/5, plan_wealth/5]).
:- use_module(adversary, [crossing_target/5]).
:- use_module(wealth_rules, [runner/3, interaction_choices/3, extraction_point/3, spawn_room/3,
                            visible/3, boss_target/3, wealth_rule/2,
                            boss_eligible/2, boss_stun_left/2, stun_targets/3]).

:- use_module(wealth_knowledge, [observe_ai/3, remember_ai/3, feedback_ai/3]).
:- use_module(wealth_decision, [decide/6, profile/1, assess_risk/2, threat/3, risk_way/5]).

new_brain(Brain) :- new_brain(baseline,Brain).

new_brain(Profile, brain{profile:Profile, visited:[], ai_route:none, boss_route:none,
                         intent:ready, engine:ready, belief:none, goal:none,
                         plan:[], started:0, progress:0, blocked:0, result:none,
                         selected:wait, reason:ready, plan_reason:ready, candidates:[], threat:unknown,
                         stats:stats{plans:0,replans:0,switches:0,external:0,pddl:0,
                                     decision_ms:0.0,planning_ms:0.0,turns:0}}) :-
    profile(Profile).

next_actions(State, Backend, Brain, AiAction, Hunt, Next, Purpose) :-
    statistics(cputime,Start),
    ai_turn(State,Backend,Brain,AiAction,Decided,Purpose),
    statistics(cputime,End), Stats = Decided.stats,
    Time is Stats.decision_ms+1000*(End-Start),
    Turns is Stats.turns+1,
    boss_target(State,State.boss.target,Target),
    ( ( Target == none ; \+ boss_stun_left(State,0) ) -> BossChoice = act(wait)
    ; runner(State,Target,Victim), BossChoice = go(Victim.at) ),
    ( Target == State.boss.target -> PreviousBoss = Brain.boss_route ; PreviousBoss = none ),
    direct_or_route(BossChoice,Backend,State.boss.at,PreviousBoss,BossCache,BossAction,_),
    Hunt = hunt(Target,BossAction),
    Next = Decided.put(_{boss_route:BossCache,intent:Purpose,selected:AiAction,
                         stats:Stats.put(_{decision_ms:Time,turns:Turns})}).

ai_turn(State,Backend,Brain,Action,Next,Purpose) :-
    Brain.profile == baseline, !,
    runner(State,ai,Ai), position_room(Ai.at,Room), sort([Room|Brain.visited],Visited),
    choose_ai(State,Ai,Visited,Choice,Purpose),
    direct_or_route(Choice,Backend,Ai.at,Brain.ai_route,Cache,Action,Engine),
    baseline_stats(Brain,Purpose,Stats),
    Next = Brain.put(_{visited:Visited,ai_route:Cache,engine:Engine,reason:fixed_priority,stats:Stats}).
ai_turn(State,Backend,Brain,Action,Next,Purpose) :-
    observe_ai(State,View,_), remember_ai(View,Brain.belief,Memory),
    avoid_failed_goal(Brain,Memory,Updated), assess_risk(Updated,Belief),
    threat(Belief,View.room,Threat),
    decide(Brain.profile,Belief,Brain.goal,Goal,Candidates,Reason),
    Current = Brain.put(_{belief:Belief,visited:Belief.visited,candidates:Candidates,threat:Threat}),
    manage_plan(Backend,Goal,Reason,Current,Planned,Purpose),
    next_step(Planned,Action,Next).

avoid_failed_goal(B,Memory,Updated) :-
    ( B.goal = job(Class,Room,Id,_), Class \== extract,
      ( B.blocked >= 2 ; B.result = failed(_) ) ->
        Until is Memory.view.tick+6, Updated = Memory.put(retry,retry(Class,Room,Id,Until))
    ; Updated = Memory ).

baseline_stats(Brain,Purpose,Stats) :-
    Old = Brain.stats,
    ( baseline_category(Brain.intent,Previous), baseline_category(Purpose,Current),
      Previous \== Current -> Switches is Old.switches+1 ; Switches = Old.switches ),
    Stats = Old.put(switches,Switches).

baseline_category(shop,trade).
baseline_category(fortune,loot).
baseline_category(stun,combat).
baseline_category(Class,Class) :- memberchk(Class,[loot,explore,extract]).

manage_plan(_, wait, stunned, B, Next, stunned) :- !,
    Next = B.put(reason,stunned).
manage_plan(_, wait, Reason, B, Next, Reason) :- !,
    Next = B.put(_{reason:Reason,goal:none,plan:[],engine:direct}).
manage_plan(Backend, Chosen, Reason, B, Next, Class) :-
    consume_arrivals(B.belief.view.room,B.plan,Pending),
    ( Pending \== [], B.blocked < 2, B.result \= failed(_),
      valid_remaining(B.belief,Pending),
      ( Chosen == B.goal
      ; B.progress > 0, Reason \== deadline, Reason \== critical_threat,
        B.threat \== critical, continuation_close(B,Chosen)
      ),
      \+ (B.threat == critical, B.engine \== risk, Pending = [cross(_)|_]) ->
        B.goal = job(Class,_,_,_), Next = B.put(_{plan:Pending,reason:retained_plan})
    ; Chosen = job(Class,_,_,Steps),
      replan_reason(B,Pending,Reason,Why),
      build_plan(Backend,B,Class,Steps,Plan,Engine,PlanningMs,External,Pddl),
      add_plan_stats(B,Chosen,PlanningMs,External,Pddl,Stats),
      ( Chosen == B.goal -> Started = B.started ; Started = B.belief.view.tick ),
      Next = B.put(_{goal:Chosen,started:Started,plan:Plan,engine:Engine,
                     progress:0,blocked:0,reason:Reason,plan_reason:Why,stats:Stats})
    ).

continuation_close(B,Chosen) :-
    B.plan = [First|_],
    ( First = step(use(fortune),_) -> true
    ; B.candidates = [ranked(Top,_,_)|_], memberchk(ranked(Score,B.goal,_),B.candidates),
      Top-Score =< 0.32
    ; Chosen = job(loot,_,Id,_), B.goal = job(trade,_,fortune(Id),_) ).

consume_arrivals(Room,[cross(Room)|Steps],Steps) :- !.
consume_arrivals(_,Steps,Steps).

valid_remaining(Belief,Plan) :-
    forall(member(step(Action,At),Plan), attainable(Action,At,Belief)).

attainable(open(Id),At,B) :- !, memberchk(fact(chest(Id,At,closed),_),B.stock).
attainable(collect(Id),At,B) :- !, memberchk(fact(coin(Id,At,_),_),B.stock).
attainable(buy(Service),At,B) :- !,
    ( Service == fortune -> Npc = merchant ; Npc = thief ),
    memberchk(fact(npc(Npc,At),_),B.stock).
attainable(use(stun,Target),_,B) :- !, memberchk(Target,B.view.stun_targets).
attainable(_,_,_).

replan_reason(B,Plan,Reason,Why) :-
    ( B.result = failed(Error) -> Why = Error
    ; B.blocked >= 2 -> Why = movement_blocked
    ; Plan \== [], \+ valid_remaining(B.belief,Plan) -> Why = prerequisite_lost
    ; B.threat == critical, B.engine \== risk -> Why = critical_threat
    ; Why = Reason ).

build_plan(Backend,B,Class,Steps,Plan,Engine,Ms,External,Pddl) :-
    get_time(Start), View = B.belief.view, maplist(to_task,Steps,Tasks),
    plan_wealth(Backend,View.room,Tasks,Planned,Planner),
    ( Backend == none -> External = 0 ; External = 1 ),
    ( Planner == pddl -> Pddl = 1 ; Pddl = 0 ),
    ( risk_navigation(B,Class), Planned = [cross(_)|_] ->
        risk_steps(B.belief,View.room,Steps,Plan), Engine = risk
    ; Plan = Planned, Engine = Planner ),
    get_time(End), Ms is 1000*(End-Start).

risk_navigation(B,Class) :-
    ( memberchk(B.threat,[high,critical])
    ; memberchk(Class,[combat,survive])
    ; Class == extract, B.profile == survivor ), !.

risk_steps(_,_,[],[]).
risk_steps(B,From,[Step|Steps],Plan) :-
    to_task(Step,task(_,Room,_)), risk_way(B,From,Room,Route,_),
    maplist(as_crossing,Route,Crossings), append(Crossings,[Step|Tail],Plan),
    risk_steps(B,Room,Steps,Tail).

as_crossing(Room,cross(Room)).

to_task(Step,task(Name,Room,Step)) :-
    Step = step(Action,At), task_action(Action,Name), position_room(At,Room).

task_action(explore,explore).
task_action(collect(_),collect).
task_action(open(_),open_chest).
task_action(buy(fortune),buy_potion).
task_action(use(fortune),use_potion).
task_action(buy(vision),buy_intel).
task_action(buy(steal),steal).
task_action(use(stun,_),use_stun).
task_action(extract,extract).

add_plan_stats(B,Goal,Ms,Tried,Succeeded,Stats) :-
    Old = B.stats, Plans is Old.plans+1,
    ( B.goal \== none, B.plan \== [] -> Replans is Old.replans+1 ; Replans = Old.replans ),
    ( B.goal = job(OldClass,_,_,_), Goal = job(NewClass,_,_,_), OldClass \== NewClass ->
        Switches is Old.switches+1 ; Switches = Old.switches ),
    External is Old.external+Tried, Pddl is Old.pddl+Succeeded, TotalMs is Old.planning_ms+Ms,
    Stats = Old.put(_{plans:Plans,replans:Replans,switches:Switches,external:External,
                      pddl:Pddl,planning_ms:TotalMs}).

next_step(B,wait,B) :- ( B.reason == stunned ; B.plan == [] ), !.
next_step(B,Action,Next) :-
    V = B.belief.view,
    ( B.plan = [cross(Room)|_] ->
        crossing_obstacle(B,V,Obstacle),
        crossing_target(V.room,Room,V.me.at,Obstacle,Waypoint), Action = move(Waypoint), Next = B
    ; B.plan = [step(explore,_)|_] ->
        finish_step(B,Next), Action = wait
    ; B.plan = [step(Task,At)|_],
      ( executable(Task,V) -> Action = Task, Next = B
      ; distance(V.me.at,At,Gap), Gap < 0.01 -> Action = wait, Next = B.put(result,failed(target_unavailable))
      ; Action = move(At), Next = B )
    ).

crossing_obstacle(B,V,Obstacle) :-
    ( V.player = seen(At,_), ( B.blocked > 0 ; distance(V.me.at,At,Gap), Gap < 13 ) ->
        Obstacle = At
    ; Obstacle = none ).

executable(use(fortune),V) :- memberchk(fortune,V.me.bag), V.me.profit == false.
executable(use(stun,Target),V) :- memberchk(Target,V.stun_targets).
executable(Task,V) :- memberchk(option(Task,_,_,_),V.options).

finish_step(B,Next) :-
    B.plan = [_|Rest], Progress is B.progress+1,
    Next = B.put(_{plan:Rest,progress:Progress}).

record_outcome(Events,State,After,B,Next) :-
    ( member(rejected(ai,Error),Events) -> Result = failed(Error)
    ; observed_result(Events,B.selected,Success) -> Result = Success
    ; B.result = failed(target_unavailable), B.selected == wait -> Result = B.result
    ; member(boss_hit(ai,_),Events) -> Result = boss_hit
    ; Result = none ),
    runner(State,ai,Before), runner(After,ai,Then),
    ( B.selected = move(_), Before.at == Then.at -> Blocked is B.blocked+1 ; Blocked = 0 ),
    ( Result == success, B.plan = [step(Task,_)|_], Task == B.selected ->
        finish_step(B,Progressed) ; Progressed = B ),
    ( B.belief == none -> Belief = none ; feedback_ai(Events,B.belief,Belief) ),
    Next = Progressed.put(_{result:Result,blocked:Blocked,belief:Belief}).

observed_result(Events,collect(_),success) :- memberchk(collected(ai,_),Events).
observed_result(Events,open(_),success) :- memberchk(opened(ai,_),Events).
observed_result(Events,buy(Service),success) :- memberchk(bought(ai,Service,_,_),Events).
observed_result(Events,use(fortune),success) :- memberchk(used(ai,fortune),Events).
observed_result(Events,use(stun,Target),success) :- memberchk(used_stun(ai,Target),Events).
observed_result(Events,extract,success) :- memberchk(extracted(ai,_),Events).

decision_trace(B,Trace) :-
    term_string(B.selected,Action), term_string(B.result,Result), term_string(B.goal,Goal),
    maplist(term_string,B.plan,Plan), maplist(candidate_trace,B.candidates,Candidates),
    ( B.belief == none -> Known = null
    ; term_string(B.belief.stock,Stock),
      term_string(B.belief.player_history,Opponent),
      term_string(B.belief.boss_history,Boss),
      Own = B.belief.view.me,
      Known = _{stock:Stock,opponent:Opponent,boss:Boss,gold:Own.gold,bag:Own.bag} ),
    Trace = _{profile:B.profile,goal:Goal,category:B.intent,selected:Action,reason:B.reason,
              plan:Plan,engine:B.engine,plan_reason:B.plan_reason,result:Result,threat:B.threat,
              rooms:B.visited,known:Known,candidates:Candidates,since:B.started,progress:B.progress}.

candidate_trace(ranked(Score,job(Class,Room,Target,_),values(G,I,P,R,T)),Candidate) :-
    term_string(Target,Name),
    Candidate = _{category:Class,room:Room,target:Name,utility:Score,gain:G,
                  information:I,competitive:P,risk:R,travel:T}.

choose_ai(_, Ai, _, act(wait), safe) :- Ai.exited == true, !.
choose_ai(State, Ai, _, act(wait), stunned) :- State.tick < Ai.stunned_until, !.
choose_ai(State, Ai, _, act(extract), extract) :-
    should_extract(State,Ai),
    interaction_choices(State,ai,Options), memberchk(option(extract,_,_,_),Options), !.
choose_ai(State, Ai, _, act(use(stun,Target)), stun) :-
    choose_stun_target(State,Ai,Target), !.
choose_ai(State, Ai, _, go(At), extract) :-
    extraction_point(State,Exit,At), position_room(Ai.at,Room), Room \== Exit,
    should_extract(State,Ai), !.
choose_ai(_, Ai, _, act(use(fortune)), fortune) :-
    Ai.profit == false, memberchk(fortune,Ai.bag), !.
choose_ai(State, _, _, act(Action), loot) :-
    interaction_choices(State,ai,Options),
    member(option(Action,Kind,_,_),Options),
    memberchk(Kind,[coin,chest]), !.
choose_ai(State, Ai, _, act(buy(fortune)), shop) :-
    Ai.profit == false, \+ memberchk(fortune,Ai.bag),
    game_parameter(inventory_capacity,Limit), length(Ai.bag,Count), Count < Limit,
    interaction_choices(State,ai,Options),
    memberchk(option(buy(fortune),_,_,Price),Options), Ai.gold >= Price+2, !.
choose_ai(State, Ai, _, go(At), loot) :-
    findall(Rank-Point, visible_loot(State,Ai.at,Rank,Point), Options),
    keysort(Options,[_-At|_]), !.
choose_ai(State, Ai, Visited, go(At), explore) :-
    position_room(Ai.at,Here),
    findall(key(Hops,Gap)-Point,
            ( room(Room,_), \+ memberchk(Room,Visited), \+ spawn_room(State,_,Room),
              room_center(Room,Point), distance(Ai.at,Point,Gap),
              plan_route(none,Here,Room,Route,_), length(Route,Hops) ), Options),
    keysort(Options,[_-At|_]), !.
choose_ai(State, Ai, _, Choice, extract) :-
    Ai.explored == true, extraction_point(State,Exit,At),
    ( position_room(Ai.at,Exit) -> Choice = act(extract) ; Choice = go(At) ), !.
choose_ai(_, _, _, act(wait), wait).

should_extract(State, Ai) :-
    Ai.explored == true,
    ( wealth_rule(ai_goal,Goal), Ai.gold >= Goal
    ; extraction_point(State,Exit,_), position_room(Ai.at,Room),
      plan_route(none,Room,Exit,Route,_), length(Route,Hops),
      game_parameter(move_speed,Speed), Estimate is Hops*(100//Speed)+12,
      State.limit-State.tick =< Estimate ).

choose_stun_target(State, Ai, Target) :-
    stun_targets(State,ai,Options), Options \== [],
    boss_stun_left(State,0), visible(Ai.at,State.boss.at,State),
    wealth_rule(boss_radius,Radius), wealth_rule(boss_speed,Speed),
    Threat is Radius+Speed,
    Hunted = State.boss.target,
    ( memberchk(Hunted,[ai,none]), boss_eligible(State,ai), memberchk(boss,Options),
      distance(Ai.at,State.boss.at,Gap), Gap =< Threat ->
        Target = boss
    ; Hunted == player, memberchk(opponent,Options), boss_eligible(State,player),
      runner(State,player,Player), visible(Ai.at,Player.at,State),
      State.tick >= Player.immune_until,
      distance(Player.at,State.boss.at,Gap), Gap =< Threat, Target = opponent ).

visible_loot(State, From, key(0,Gap), At) :-
    member(pile(_,At,_),State.piles), visible(From,At,State), distance(From,At,Gap).
visible_loot(State, From, key(1,Gap), At) :-
    member(chest(_,At,closed),State.chests), visible(From,At,State), distance(From,At,Gap).

position_room(position(X,Y), Room) :- once(room_at(X,Y,Room)).

direct_or_route(act(Action), _, _, _, none, Action, direct).
direct_or_route(go(Target), Backend, From, Cached, Next, Action, Engine) :-
    position_room(From,Here), position_room(Target,Goal),
    ( Here == Goal -> Waypoint = Target, Next = none, Engine = direct
    ; route(Backend,Here,Goal,Cached,Steps,Engine),
      Steps = [Hop|_], Next = route(Here,Goal,Steps,Engine),
      crossing_target(Here,Hop,From,none,Waypoint) ),
    ( From == Waypoint -> Action = wait ; Action = move(Waypoint) ).

route(_, Here, Goal, route(Here,Goal,Steps,Engine), Steps, Engine) :- !.
route(_, Here, Goal, route(_,Goal,[Here|Steps],Engine), Steps, Engine) :- !.
route(Backend, Here, Goal, _, Steps, Engine) :- plan_route(Backend,Here,Goal,Steps,Engine).
