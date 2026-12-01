:- module(relic_rush_adversary, [new_adversary/1, refresh_adversary/2, adversary_action/6]).

:- use_module(config, [game_parameter/2]).
:- use_module(world_map, [base/3, room/2, room_at/3, room_center/2, passage/3,
                          distance/3, within_sight/3, clear_segment/2, segment_distance/4]).
:- use_module(room_contents, [relic_spawn/4]).
:- use_module(planner, [plan_route/5]).
:- use_module(facilities, [attack_reach/2, barrier_clear/3]).

new_adversary(bot([], none)).

% Refresh invalidates the route and observations. Keep the sweep schedule so
% repeated refreshes cannot send the AI back to its first room every time.
refresh_adversary(bot(Seen, _), bot(Seen, none)).

adversary_action(View, Backend, Bot0, Bot, Action, Engine) :-
    Bot0 = bot(Seen, Cached),
    ( View.stun > 0 -> Action = wait, Bot = Bot0, plan_engine(Cached, Engine)
    ; immediate_action(View, Action) -> Bot = Bot0, plan_engine(Cached, Engine)
    ; destination(View, Seen, Target, Kind) ->
        next_route(View, Backend, Target, Cached, Plan, Engine, Action),
        remember_search(Kind, View.position, Target, Seen, Explored),
        Bot = bot(Explored, Plan)
    ; View.treasure == unknown, Seen \== [] ->
        adversary_action(View, Backend, bot([],none), Bot, Action, Engine)
    ; Action = wait, Bot = Bot0, plan_engine(Cached, Engine)
    ).

plan_engine(route(_, _, _, Engine), Engine) :- !.
plan_engine(none, ready).

immediate_action(View, take) :-
    View.treasure = ground(Target, _),
    game_parameter(pickup_radius, Radius),
    within_sight(View.position, Target, Radius), !.
immediate_action(View, attack) :-
    View.treasure == carried(player),
    attack_reach(View.gear, Radius),
    within_sight(View.position, View.enemy, Radius),
    barrier_clear(View.fixtures, View.position, View.enemy), !.
immediate_action(View, use(Kind)) :-
    View.treasure == carried(player),
    View.gear = gear(Bag,_,Reach,_),
    game_parameter(vision_radius, Radius), within_sight(View.position, View.enemy, Radius),
    ( Reach =:= 0, memberchk(reach, Bag) -> Kind = reach
    ; memberchk(slow, Bag), Kind = slow ), !.
immediate_action(View, take_item) :-
    View.treasure == unknown,
    View.gear = gear(Bag,_,_,_), length(Bag, Count),
    game_parameter(inventory_capacity, Max), Count < Max,
    game_parameter(pickup_radius, Radius),
    member(fixture(_,item(_),At), View.fixtures),
    within_sight(View.position, At, Radius), !.

destination(View, _, Target, pursue) :-
    View.treasure == carried(player), !,
    approach_carrier(View, Target).
destination(View, _, Target, deliver) :-
    View.treasure == carried(ai), !,
    base(ai, _, Target).
destination(View, _, Target, collect) :-
    View.treasure = ground(Ground, _), !,
    approach_relic(View, Ground, Target).
destination(View, Seen, Target, search) :-
    findall(key(Hops,Distance)-Point,
            ( search_point(View.tick, Point), \+ memberchk(Point, Seen),
              Point = position(X,Y), once(room_at(X,Y,Room)),
              plan_route(none, View.room, Room, Route, _), length(Route, Hops),
              distance(View.position, Point, Distance) ), Choices),
    keysort(Choices, [_-Target|_]).

approach_carrier(View, Target) :-
    View.enemy = position(X, Y), View.position = position(AX, AY),
    ( once(room_at(X, Y, View.room)), distance(View.position, View.enemy, D), D > 3 ->
        TX is X+(AX-X)*3/D, TY is Y+(AY-Y)*3/D,
        Target = position(TX, TY)
    ; Target = View.enemy
    ).

approach_relic(View, Ground, Target) :-
    Ground = position(X, Y), View.position = position(AX, AY),
    ( once(room_at(X, Y, View.room)), distance(View.position, Ground, D), D > 2 ->
        TX is X+(AX-X)*1.5/D, TY is Y+(AY-Y)*1.5/D,
        Target = position(TX, TY)
    ; Target = Ground
    ).

search_point(_, position(X, Y)) :- relic_spawn(_, _, X, Y).
search_point(Tick, position(X, Y)) :-
    game_parameter(refresh_interval, Interval), Tick >= Interval,
    room(Room, bounds(L, T, _, _)),
    \+ base(_, Room, _),
    relic_spawn(_, Source, SX, SY),
    room(Source, bounds(SL, ST, _, _)),
    X is L+SX-SL, Y is T+SY-ST,
    \+ relic_spawn(_, Room, X, Y).

remember_search(search, Position, Target, Seen, [Target|Seen]) :-
    distance(Position, Target, D), D < 0.01, !.
remember_search(_, _, _, Seen, Seen).

next_route(View, Backend, Target, Cached, Plan, Engine, Action) :-
    Target = position(X, Y), once(room_at(X, Y, Goal)),
    Here = View.room,
    ( Here == Goal ->
        Plan = Cached, plan_engine(Cached, Engine),
        ( distance(View.position, Target, D), D < 0.01 -> Action = wait
        ; travel_action(View, Target, Action) )
    ; route_to(Backend, Here, Goal, Cached, Steps, Engine),
      Plan = route(Goal, Here, Steps, Engine),
      Steps = [Next|_],
      crossing_target(Here, Next, View.position, View.enemy, Waypoint),
      travel_action(View, Waypoint, Action)
    ).

travel_action(View, Target, break) :-
    game_parameter(barricade_reach, Range),
    member(Fixture, View.fixtures), Fixture = fixture(_,barrier(active),At),
    within_sight(View.position, At, Range),
    \+ barrier_clear([Fixture], View.position, Target), !.
travel_action(View, Target, move(Sidestep)) :-
    View.enemy = Enemy,
    game_parameter(vision_radius, Range), within_sight(View.position, Enemy, Range),
    game_parameter(collision_radius, Clearance),
    segment_distance(Enemy, View.position, Target, Gap), Gap < Clearance,
    sidestep(View, Target, Enemy, Sidestep), !.
travel_action(_, Target, move(Target)).

sidestep(View, position(TX,TY), Enemy, Position) :-
    View.position = position(X,Y),
    VX is TX-X, VY is TY-Y, Length is sqrt(VX*VX+VY*VY), Length > 0,
    member(Offset,[4,-4]),
    MX is X+Offset*VY/Length, MY is Y-Offset*VX/Length,
    Position = position(MX,MY),
    clear_segment(View.position, Position),
    barrier_clear(View.fixtures, View.position, Position),
    game_parameter(collision_radius, Limit),
    segment_distance(Enemy, View.position, Position, Separation), Separation >= Limit.

route_to(_, Here, Goal, route(Goal, Here, Steps, Engine), Steps, Engine) :- !.
route_to(_, Here, Goal, route(Goal, _, [Here|Steps], Engine), Steps, Engine) :- !.
route_to(Backend, Here, Goal, _, Steps, Engine) :- plan_route(Backend, Here, Goal, Steps, Engine).

crossing_target(Here, Next, Position, Enemy, Target) :-
    once(passage(Here, Next, doorway(Axis, Boundary, Low, High))),
    Mid is (Low+High)/2,
    Side is (High-Low)/4,
    Offset is Mid-Side,
    doorway_positions(Axis, Boundary, Mid, Next, Center, CenterInside),
    ( distance(Enemy, Center, EnemyDistance), EnemyDistance < 3 ->
        doorway_positions(Axis, Boundary, Offset, Next, Door, Inside)
    ; Door = Center, Inside = CenterInside ),
    ( distance(Position, Door, D), D < 0.01 -> Target = Inside ; Target = Door ).

doorway_positions(x, X, Y, Next, position(X, Y), position(NX, Y)) :-
    once(room_center(Next, position(CX, _))),
    NX is X+2*sign(CX-X).
doorway_positions(y, Y, X, Next, position(X, Y), position(X, NY)) :-
    once(room_center(Next, position(_, CY))),
    NY is Y+2*sign(CY-Y).
