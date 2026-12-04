:- module(relic_rush_wealth_ai, [new_brain/1, next_actions/7]).

:- use_module(config, [game_parameter/2]).
:- use_module(world_map, [base/3, room/2, room_at/3, room_center/2, distance/3]).
:- use_module(planner, [plan_route/5]).
:- use_module(adversary, [crossing_target/5]).
:- use_module(wealth_rules, [runner/3, interaction_choices/3, attack_check/3,
                            visible/3, boss_target/3, wealth_rule/2]).

new_brain(brain{visited:[], ai_route:none, boss_route:none, intent:ready, engine:ready}).

next_actions(State, Backend, Brain, AiAction, Hunt, Next, Purpose) :-
    runner(State,ai,Ai), position_room(Ai.at,Room),
    sort([Room|Brain.visited],Visited),
    choose_ai(State,Ai,Visited,Choice,Purpose),
    direct_or_route(Choice,Backend,Ai.at,Brain.ai_route,AiCache,AiAction,Engine),
    boss_target(State,State.boss.target,Target),
    ( Target == none -> BossChoice = act(wait)
    ; runner(State,Target,Victim), BossChoice = go(Victim.at) ),
    ( Target == State.boss.target -> PreviousBoss = Brain.boss_route ; PreviousBoss = none ),
    direct_or_route(BossChoice,Backend,State.boss.at,PreviousBoss,BossCache,BossAction,_),
    Hunt = hunt(Target,BossAction),
    Next = Brain.put(_{visited:Visited,ai_route:AiCache,boss_route:BossCache,intent:Purpose,engine:Engine}).

choose_ai(_, Ai, _, act(wait), safe) :- Ai.exited == true, !.
choose_ai(State, Ai, _, act(wait), stunned) :- State.tick < Ai.stunned_until, !.
choose_ai(State, _, _, act(extract), extract) :-
    interaction_choices(State,ai,Options), memberchk(option(extract,_,_,_),Options), !.
choose_ai(State, Ai, _, go(Home), extract) :-
    base(ai,Base,Home), position_room(Ai.at,Room), Room \== Base,
    ( wealth_rule(ai_goal,Goal), Ai.gold >= Goal
    ; plan_route(none,Room,Base,Route,_), length(Route,Hops),
      game_parameter(move_speed,Speed), Estimate is Hops*(100//Speed)+12,
      State.limit-State.tick =< Estimate ), !.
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
choose_ai(State, _, _, act(attack), attack) :- attack_check(State,ai,ready), !.
choose_ai(State, Ai, _, go(At), loot) :-
    findall(Rank-Point, visible_loot(State,Ai.at,Rank,Point), Options),
    keysort(Options,[_-At|_]), !.
choose_ai(_, Ai, Visited, go(At), explore) :-
    position_room(Ai.at,Here),
    findall(key(Hops,Gap)-Point,
            ( room(Room,_), \+ memberchk(Room,Visited), \+ base(_,Room,_),
              room_center(Room,Point), distance(Ai.at,Point,Gap),
              plan_route(none,Here,Room,Route,_), length(Route,Hops) ), Options),
    keysort(Options,[_-At|_]), !.
choose_ai(_, Ai, _, go(Home), extract) :-
    Ai.explored == true, base(ai,_,Home), !.
choose_ai(_, _, _, act(wait), wait).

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
