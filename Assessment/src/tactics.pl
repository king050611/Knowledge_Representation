:- module(relic_rush_tactics, [choose_tactic/6, interception/2]).

:- use_module(config, [game_parameter/2]).
:- use_module(world_map, [base/3, room_at/3, within_sight/3, distance/3, passage/3]).
:- use_module(facilities, [gear_details/5, barrier_clear/3]).
:- use_module(planner, [plan_route/5]).

choose_tactic(View, Target, Goal, Action, Purpose, Reason) :-
    findall(Key-choice(A,P,R),
            ( tactic(View, Target, Goal, A, P, R, Cost),
              game_parameter(tactic_score(P), Benefit), Key is Cost-Benefit ),
            Candidates),
    keysort(Candidates, [_-choice(Action,Purpose,Reason)|_]).

tactic(View, _, deliver, guard, escape, block_visible_attack, 2) :-
    threatened(View), gear_details(View.gear, _, 0, 0, _).
tactic(View, _, deliver, use(shield), escape, prepare_to_escape, 1) :-
    View.gear = gear(Bag,_,_), memberchk(shield, Bag),
    gear_details(View.gear, _, _, 0, _),
    View.enemy = Enemy, within_sight(View.position, Enemy, 12), \+ threatened(View).
tactic(View, Target, _, teleport, portal, shorter_known_route, 1) :-
    valuable_portal(View, Target).
tactic(View, _, search, Action, supply, Reason, Cost) :-
    game_parameter(supply_deadline, Deadline), View.tick < Deadline,
    View.gear = gear(Bag,_,_), length(Bag, Size),
    game_parameter(inventory_capacity, Capacity), Size < Capacity,
    supply_action(View, Bag, Action, Reason, Cost).

threatened(View) :-
    View.enemy_stun =:= 0,
    game_parameter(boosted_attack_radius, Radius),
    within_sight(View.position, View.enemy, Radius),
    barrier_clear(View.fixtures, View.position, View.enemy).

supply_action(View, _, take_item, known_safe_item, 1) :-
    closest_item(View, Kind), memberchk(Kind, [stun,reach,shield,detection]).
supply_action(View, Bag, use(detection), identify_room_supplies, 2) :-
    memberchk(detection, Bag), member(fixture(_,item(unknown),_), View.fixtures), !.
supply_action(View, _, inspect, identify_local_item, 3) :-
    closest_item(View, unknown).
supply_action(View, _, open_chest, open_local_supply, 4) :-
    game_parameter(interaction_radius, Radius),
    member(fixture(_,chest(closed),At), View.fixtures),
    within_sight(View.position, At, Radius), !.

closest_item(View, Kind) :-
    game_parameter(pickup_radius, Radius),
    findall(D-K, (member(fixture(_,item(K),At),View.fixtures),
                  within_sight(View.position,At,Radius), distance(View.position,At,D)), Items),
    keysort(Items, [_-Kind|_]).

valuable_portal(View, position(X,Y)) :-
    get_dict(portals, View, Portals), once(room_at(X,Y,Goal)),
    game_parameter(interaction_radius, Range),
    ( View.treasure == carried(ai) -> game_parameter(portal_carry, true) ; true ),
    findall(D-Id-Pair, (member(fixture(Id,portal(Pair,active),At),View.fixtures),
                      within_sight(View.position,At,Range), distance(View.position,At,D)), Near),
    keysort(Near, [_-Source-Pair|_]),
    member(portal_seen(Other,Pair,active,Destination), Portals), Other \== Source,
    Destination = position(PX,PY), once(room_at(PX,PY,Exit)),
    barrier_clear(View.fixtures, Destination, Destination),
    \+ ( distance(View.enemy, Destination, Gap), Gap < 1 ),
    hop_count(View.room, Goal, Walk), hop_count(Exit, Goal, Hop),
    Hop + 1 < Walk, !.

interception(View, Target) :-
    View.treasure == carried(player), View.enemy = position(X,Y),
    once(room_at(X,Y,EnemyRoom)), EnemyRoom \== View.room,
    base(player, Home, _),
    plan_route(none, EnemyRoom, Home, EnemyRoute, _),
    append(_, [Approach,Home], EnemyRoute),
    hop_count(View.room, Approach, AiHops),
    hop_count(EnemyRoom, Approach, EnemyHops), AiHops + 1 < EnemyHops,
    once(passage(Approach, Home, doorway(Axis,Fixed,Low,High))),
    Mid is (Low+High)/2,
    doorway_target(Axis, Fixed, Mid, Target).

hop_count(From, To, Count) :- plan_route(none, From, To, Route, _), length(Route, Count).

doorway_target(x, X, Y, position(X,Y)).
doorway_target(y, Y, X, position(X,Y)).
