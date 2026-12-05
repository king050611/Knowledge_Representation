:- module(relic_rush_strategies, [strategy_goal/4, risk_route/5, escort_goal/2, reserved_room/2, team_schedule/3]).

:- use_module(config, [game_parameter/2]).
:- use_module(world_map, [base/3, room/2, room_at/3, room_center/2, connected/2,
                          distance/3, within_sight/3]).
:- use_module(room_contents, [relic_spawn/4]).
:- use_module(planner, [plan_route/5, plan_team/5]).
:- use_module(tactics, [interception/2]).
:- use_module(roster, [carrying/1, chasing/1]).
:- use_module(library(heaps)).

strategy_goal(seeker, View, Target, search) :-
    View.treasure == unknown,
    findall(Score-Point,
            ( room(Room,_), Room \== View.room, \+ base(_,Room,_),
              room_center(Room,Point), information_value(View,Room,Value),
              Value > 0,
              plan_route(none,View.room,Room,Steps,_), length(Steps,Time),
              room_risk(View,Room,Risk), reservation_cost(View,Room,Reserved),
              Score is (Time+Risk+Reserved)/Value ), Choices),
    keysort(Choices, [_-Target|_]).
strategy_goal(hunter, View, Target, intercept) :-
    chasing(View), interception(View,Target),
    Target = position(X,Y), once(room_at(X,Y,Room)),
    reservation_cost(View,Room,0).
strategy_goal(hunter, View, At, search) :-
    View.treasure == unknown, View.enemy == none,
    get_dict(last_enemy,View,last(At,Tick)), View.tick-Tick =< 8,
    distance(View.position,At,Gap), Gap > 1.

information_value(View, Room, Value) :-
    ( memberchk(Room,View.stale) -> Knowledge = 4
    ; memberchk(Room-_,View.types) -> Knowledge = 0
    ; Knowledge = 5 ),
    ( relic_spawn(_,Room,_,_) -> Relic = 2 ; Relic = 0 ),
    ( member(service(_,Room,_),View.services) -> Resource = 1 ; Resource = 0 ),
    ( Knowledge =:= 0 -> Value = 0 ; Value is Knowledge+Relic+Resource ).

reservation_cost(View, Room, Cost) :-
    ( reserved_room(View,Room) -> Cost = 30 ; Cost = 0 ).

reserved_room(View, Room) :-
    get_dict(reserved,View,Reserved), memberchk(Room,Reserved).

escort_goal(View, position(X,Y)) :-
    View.treasure = carried(Ally), memberchk(seen(Ally,position(AX,AY),_,Side),View.allies),
    once(room_at(AX,AY,Room)), base(Side,Home,_),
    plan_route(none,Room,Home,Steps,_),
    ( Steps = [Next|_] -> Point = Next ; Point = Room ),
    room_center(Point,position(X,Center)), Y is Center+12.

% Dijkstra assigns positive costs to doorways and known portals based on observed danger.
risk_route(View, Start, Goal, Legs, Cost) :-
    empty_heap(Heap), add_to_heap(Heap,0,node(Start,[]),Initial),
    shortest_risk(Initial, [], View, Goal, Reversed, Cost),
    reverse(Reversed,Legs).

shortest_risk(Heap, Settled, View, Goal, Legs, Cost) :-
    get_from_heap(Heap, Weight, node(Room,Path), Rest),
    ( memberchk(Room,Settled) -> shortest_risk(Rest,Settled,View,Goal,Legs,Cost)
    ; Room == Goal -> Legs = Path, Cost = Weight
    ; findall(Link-Next-Edge, risk_edge(View,Room,Link,Next,Edge), Edges),
      foldl(queue_route(Weight,Path),Edges,Rest,Updated),
      shortest_risk(Updated,[Room|Settled],View,Goal,Legs,Cost) ).

queue_route(Cost, Path, Link-Next-Edge, Before, After) :-
    Score is Cost+Edge,
    add_to_heap(Before,Score,node(Next,[Link|Path]),After).

risk_edge(View, Here, walk(Next), Next, Weight) :-
    connected(Here,Next), room_center(Here,From), room_center(Next,To),
    travel_ticks(View,From,To,Travel), room_risk(View,Next,Risk), Weight is Travel+Risk.
risk_edge(View, Here, jump(Id,At,Next), Next, Weight) :-
    member(portal_seen(Id,Pair,active,At), View.portals), At = position(X,Y),
    once(room_at(X,Y,Here)),
    ( carrying(View) -> game_parameter(portal_carry,true) ; true ),
    member(portal_seen(Other,Pair,active,Exit), View.portals), Other \== Id,
    Exit = position(EX,EY), once(room_at(EX,EY,Next)), Here \== Next,
    ( View.room == Here -> From = View.position ; room_center(Here,From) ),
    ( game_parameter(interaction_radius,Radius), within_sight(From,At,Radius) -> Approach = 0
    ; travel_ticks(View,From,At,Approach) ),
    room_risk(View,Next,Risk), Weight is 1+Approach+Risk.

travel_ticks(View, From, To, Ticks) :-
    ( carrying(View) -> game_parameter(carry_speed,Speed) ; game_parameter(move_speed,Speed) ),
    From = position(X,Y), To = position(TX,TY),
    Ticks is ceiling(abs(X-TX)/Speed)+ceiling(abs(Y-TY)/Speed).

room_risk(View, Room, Risk) :-
    ( get_dict(known_traps,View,Traps), memberchk(Room,Traps) ->
        game_parameter(trap_stun_ticks,Stun), Trap is 3*Stun
    ; Trap = 0 ),
    ( member(seen(_,position(X,Y),0,_),View.enemies), once(room_at(X,Y,Room)) ->
        game_parameter(stun_ticks,StunTicks),
        game_parameter(boosted_attack_radius,Radius),
        Threat is StunTicks+Radius
    ; Threat = 0 ),
    Risk is Trap+Threat.

team_schedule(Session, Plan, Event) :-
    ( Session.coordination == true, Session.match_mode \== classic, Session.backend \== none ->
        ( resume_plan(Session.brains, Session.team_plan, Plan) -> Event = reused
        ; Session.team_plan = cooldown(Until), Session.view.tick < Until -> Plan = Session.team_plan, Event = none
        ; public_objective(Session.brains, Scout-Courier, At, Objective) ->
            ( memberchk(Scout-S,Session.brains), memberchk(Courier-C,Session.brains),
              plan_team(Session.backend,Scout-S.view.room,Courier-C.view.room,Objective,Steps) ->
                Plan = coordinated(Scout,Courier,At,Steps), Event = started
            ; Next is Session.view.tick+5, Plan = cooldown(Next), Event = fallback )
        ; Plan = none, Event = none )
    ; Plan = none, Event = none ).

public_objective(Brains, Scout-Courier, At, objective(Room,Home)) :-
    select(Scout-S,Brains,Others), member(Courier-C,Others),
    S.view.side == C.view.side, S.view.stun =:= 0, C.view.stun =:= 0,
    ( S.strategy == seeker -> true ; \+ (member(_-B,Brains), B.view.side == S.view.side, B.strategy == seeker) ),
    ( C.strategy == runner -> true ; \+ (member(Id-B,Brains), Id \== Scout,
                                         B.view.side == S.view.side, B.strategy == runner) ),
    ( S.view.treasure = ground(At,_) ; C.view.treasure = ground(At,_) ),
    At = position(X,Y), once(room_at(X,Y,Room)), base(S.view.side,Home,_), !.

resume_plan(Brains, coordinated(Scout,Courier,At,Steps), coordinated(Scout,Courier,At,Remaining)) :-
    memberchk(Scout-S,Brains), memberchk(Courier-C,Brains),
    ( S.view.treasure = ground(At,_) ; C.view.treasure = ground(At,_) ; C.view.treasure == carried(Courier) ),
    advance_steps(Steps, Brains, Remaining),
    Remaining = [Step|_], arg(1,Step,Id), memberchk(Id-Brain,Brains),
    Brain.view.stun =:= 0,
    valid_current_step(Step,Brain.view).

advance_steps([Step|Steps], Brains, Remaining) :-
    arg(1,Step,Id), memberchk(Id-Brain,Brains), completed_step(Step,Brain.view), !,
    advance_steps(Steps,Brains,Remaining).
advance_steps(Steps, _, Steps).

completed_step(move(_,_,To), View) :- View.room == To.
completed_step(explore_room(_,Room), View) :- View.room == Room.
completed_step(take_relic(Id,_), View) :- View.treasure == carried(Id).

valid_current_step(move(_,From,_), View) :- View.room == From.
valid_current_step(explore_room(_,Room), View) :- View.room == Room.
valid_current_step(take_relic(_,Room), View) :- View.room == Room.
valid_current_step(deliver_relic(Id,Room), View) :- View.treasure == carried(Id), View.room == Room.
