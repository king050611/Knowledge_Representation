:- module(relic_rush_facilities,
          [ initial_objects/3, relocate_potion/3, empty_equipment/1, attack_reach/2,
            barrier_clear/3, stop_at_barrier/4, safe_relic_drop/3, facility_turn/4,
            gear_details/5, forget_equipment/2, defend_hit/5, closest_fixture/5
          ]).

:- use_module(config, [game_parameter/2]).
:- use_module(world_map, [distance/3, within_sight/3, safe_drop/2, room_at/3, room/2,
                          on_segment/4, segment_distance/4]).
:- use_module(library(lists), [numlist/3]).
:- use_module(library(random), [random_member/2, random_permutation/2]).

initial_objects(Room, Type, Objects) :-
    ( Type == item -> random_member(Potion, [stun, reach]), Items = [potion(none, none, Potion)]
    ; Type == trap -> Items = [potion(none, none, trap)]
    ; Items = [] ),
    template_features(Room, Features),
    append(Features, Items, Fixtures),
    relocate_potion(Room, Fixtures, Objects).

template_features(room1, [barricade(64,66,active)]) :- !.
template_features(room8, [barricade(64,66,active)]) :- !.
template_features(room3, [object(portal(a),portal(main,active),26,70)]) :- !.
template_features(room6, [object(portal(b),portal(main,active),74,70)]) :- !.
template_features(room4, [object(chest(room4),chest(closed,shield),74,74)]) :- !.
template_features(north_west, [barricade(64,66,active)]) :- !.
template_features(south_east, [barricade(64,66,active)]) :- !.
template_features(north_east, [object(portal(a),portal(main,active),26,70),object(coin(north_east),coin,21,28)]) :- !.
template_features(south_west, [object(portal(b),portal(main,active),74,70)]) :- !.
template_features(vault, [object(chest(vault),chest(closed,shield),74,74),object(coin(vault),coin,21,28)]) :- !.
template_features(cellar, [object(coin(cellar),coin,21,28)]) :- !.
template_features(lookout, [object(coin(lookout),coin,21,28)]) :- !.
template_features(_, []).

relocate_potion(Room, Objects, Placed) :-
    relocate_objects(Objects, Room, [], Placed).

relocate_objects([], _, _, []).
relocate_objects([Object|Rest], Room, Previous, Result) :-
    append(Previous, Rest, Reserved),
    ( relocate_object(Object, Room, Reserved, Placed) ->
        Result = [Placed|Tail], Next = [Placed|Previous]
    ; Result = Tail, Next = Previous ),
    relocate_objects(Rest, Room, Next, Tail).

relocate_object(potion(X,Y,Kind), Room, Reserved, potion(NX,NY,Kind)) :- !,
    choose_potion_position(Room, Reserved, position(X,Y), position(NX,NY)).
relocate_object(object(Id,item(Kind),X,Y), Room, Reserved, object(Id,item(Kind),NX,NY)) :- !,
    choose_potion_position(Room, Reserved, position(X,Y), position(NX,NY)).
relocate_object(Object, _, _, Object).

choose_potion_position(Room, Reserved, Previous, Position) :-
    once(potion_position(Room, Reserved, Previous, Position)).

potion_position(Room, Objects, Previous, position(X, Y)) :-
    once(room(Room, bounds(Left, Top, Right, Bottom))),
    game_parameter(potion_margin, Margin),
    MaxX is Right-Left-Margin, MaxY is Bottom-Top-Margin,
    numlist(Margin, MaxX, LocalX), random_permutation(LocalX, ShuffledX),
    numlist(Margin, MaxY, LocalY), random_permutation(LocalY, ShuffledY),
    findall(Center-Radius,
            ( member(Object, Objects), potion_clearance(Object, Center, Radius) ), Reserved),
    ( member(X, ShuffledX), member(Y, ShuffledY), position(X,Y) \== Previous
    ; Previous = position(X,Y), number(X), number(Y),
      between_bounds(Margin, MaxX, X), between_bounds(Margin, MaxY, Y)
    ),
    \+ ( member(Center-Radius, Reserved), distance(position(X, Y), Center, D), D < Radius ).

between_bounds(Low, High, Value) :- Low =< Value, Value =< High.

potion_clearance(barricade(X, Y, active), position(X, Y), Radius) :-
    game_parameter(drop_margin, Margin), exclusion_radius(barrier(active), Margin, Radius).
potion_clearance(relic(X, Y), position(X, Y), Radius) :-
    game_parameter(drop_margin, Radius).
potion_clearance(object(_, Kind, X, Y), position(X, Y), Radius) :-
    number(X), number(Y), game_parameter(drop_margin, Margin),
    exclusion_radius(Kind, Margin, Radius).
potion_clearance(potion(X,Y,_), position(X,Y), Radius) :-
    number(X), number(Y), game_parameter(drop_margin, Radius).

empty_equipment([player-gear([],0,none), ai-gear([],0,none)]).

attack_reach(gear(_,Reach,_), Radius) :-
    ( Reach > 0 -> game_parameter(boosted_attack_radius, Radius)
    ; game_parameter(attack_radius, Radius) ).

% Extended equipment stays in the same gear/3 slot as break progress.
gear_details(gear(_,_,kit(Break,Guard,Shield,Known)), Break, Guard, Shield, Known) :- !.
gear_details(gear(_,_,Break), Break, 0, 0, []).

gear_status(Break, 0, 0, [], Break) :- !.
gear_status(Break, Guard, Shield, Known, kit(Break,Guard,Shield,Known)).

forget_equipment(Equipment, Clean) :- maplist(forget_gear, Equipment, Clean).
forget_gear(Actor-Gear, Actor-gear(Bag,Reach,Updated)) :-
    Gear = gear(Bag,Reach,_),
    gear_details(Gear, Break, Guard, Shield, _),
    gear_status(Break, Guard, Shield, [], Updated).

set_gear_status(Actor, Bag, Reach, Break, Guard, Shield, Known, In, Out) :-
    gear_status(Break, Guard, Shield, Known, Status),
    replace_gear(Actor, gear(Bag,Reach,Status), In.equipment, Equipment),
    Out = In.put(equipment, Equipment).

defend_hit(Target, Before, In, Out, Defense) :-
    ( memberchk(Target, In.guarding) -> Out = In, Defense = guard
    ; memberchk(Target-OldGear, Before.equipment), gear_details(OldGear, _, _, Active, _),
      Active > 0 ->
        memberchk(Target-Gear, In.equipment), Gear = gear(Bag,Reach,_),
        gear_details(Gear, Break, Guard, _, Known),
        set_gear_status(Target, Bag, Reach, Break, Guard, 0, Known, In, Out),
        Defense = shield
    ; Out = In, Defense = none ).

barrier_clear(Fixtures, From, To) :-
    game_parameter(barricade_radius, Radius),
    \+ ( member(fixture(_, barrier(active), Position), Fixtures),
         segment_distance(Position, From, To, Distance), Distance =< Radius ).

% When a step meets a barrier, approach as far as possible without entering it.
stop_at_barrier(Fixtures, From, To, Stop) :-
    ( between(1, 9, Back), Ratio is (10-Back)/10,
      on_segment(From, To, Ratio, Candidate),
      barrier_clear(Fixtures, From, Candidate) -> Stop = Candidate
    ; Stop = From ).

safe_relic_drop(Position, Fixtures, Drop) :-
    safe_drop(Position, Clamped),
    ( clear_drop(Clamped, Fixtures) -> Drop = Clamped
    ; nearest_safe_floor(Clamped, Fixtures, Drop) ).

nearest_safe_floor(position(X,Y), Fixtures, Drop) :-
    once(room_at(X, Y, Room)),
    once(room(Room, bounds(Left, Top, Right, Bottom))),
    game_parameter(drop_margin, Margin),
    MinX is ceiling(Left+Margin), MaxX is floor(Right-Margin),
    MinY is ceiling(Top+Margin), MaxY is floor(Bottom-Margin),
    findall(D-position(CX,CY),
            ( between(MinX,MaxX,CX), between(MinY,MaxY,CY),
              clear_drop(position(CX,CY), Fixtures),
              D is (X-CX)^2+(Y-CY)^2 ), Candidates),
    keysort(Candidates, [_-Drop|_]).

clear_drop(Position, Fixtures) :-
    game_parameter(drop_margin, Margin),
    \+ ( member(fixture(_, Kind, Center), Fixtures),
         exclusion_radius(Kind, Margin, Radius),
         distance(Position, Center, D), D < Radius ).

exclusion_radius(item(_), Margin, Margin).
exclusion_radius(chest(_,_), Margin, Margin).
exclusion_radius(portal(_,_), Margin, Margin).
exclusion_radius(coin, Margin, Margin).
exclusion_radius(barrier(active), Margin, Radius) :-
    game_parameter(barricade_radius, Size), Radius is Margin+Size.

facility_turn(Before, Actions, Result, Events) :-
    maplist(decay, Before.equipment, Equipment),
    Start = effects{equipment:Equipment, consumed:[], broken:[], opened:[], stuns:[], guarding:[]},
    Tick is Before.tick+1,
    ( 1 is Tick mod 2 -> Order = [player,ai] ; Order = [ai,player] ),
    Order = [First,Second],
    facility_action(First, Actions, Before, Start, Middle, FirstEvents),
    facility_action(Second, Actions, Before, Middle, Result, SecondEvents),
    append(FirstEvents, SecondEvents, Events).

decay(Actor-Gear, Actor-gear(Bag,Remaining,Status)) :-
    Gear = gear(Bag,Reach,_),
    gear_details(Gear, _, Guard, Shield, Known),
    Remaining is max(0, Reach-1),
    GuardLeft is max(0, Guard-1), ShieldLeft is max(0, Shield-1),
    gear_status(none, GuardLeft, ShieldLeft, Known, Status).

facility_action(Actor, Actions, Before, In, Out, Events) :-
    memberchk(Actor-Action, Actions),
    ( facility_command(Action) ->
        memberchk(Actor-actor(Position, Stun), Before.actors),
        ( Stun > 0 -> Out = In, Events = [rejected(Actor, stunned)]
        ; perform(Action, Actor, Position, Before, In, Out, Events) )
    ; Out = In, Events = [] ).

facility_command(take_item).
facility_command(use(_)).
facility_command(break).
facility_command(guard).
facility_command(inspect).
facility_command(open_chest).

perform(take_item, Actor, Position, Before, In, Out, Events) :-
    game_parameter(pickup_radius, Radius),
    ( closest_fixture(Position, Radius, Before.fixtures, item(_), fixture(Id,item(Kind),_)) ->
        ( memberchk(Id, In.consumed) -> Out = In, Events = [rejected(Actor,item_contested)]
        ; collect_item(Kind, Actor, Id, In, Out, Events) )
    ; Out = In, Events = [rejected(Actor, no_item)] ).
perform(use(Kind), Actor, Position, Before, In, Out, Events) :-
    memberchk(Actor-gear(Bag,Reach,Break), In.equipment),
    ( selectchk(Kind, Bag, Rest) ->
        replace_gear(Actor, gear(Rest,Reach,Break), In.equipment, Used),
        apply_potion(Kind, Actor, Position, Before, In.put(equipment, Used), Out),
        Events = [used(Actor, Kind)]
    ; Out = In, Events = [rejected(Actor, no_potion)] ).
perform(break, Actor, Position, Before, In, Out, Events) :-
    game_parameter(barricade_reach, Radius),
    ( closest_fixture(Position, Radius, Before.fixtures, barrier(active), fixture(Id,_,_)),
      \+ memberchk(Id, In.broken) ->
        memberchk(Actor-OldGear, Before.equipment), gear_details(OldGear, Previous, _, _, _),
        ( Previous == Id -> Out = In.put(broken, [Id|In.broken]), Events = [broke(Actor)]
        ; memberchk(Actor-Gear, In.equipment), Gear = gear(Bag,Reach,_),
          gear_details(Gear, _, Guard, Shield, Known),
          set_gear_status(Actor, Bag, Reach, Id, Guard, Shield, Known, In, Out),
          Events = [breaking(Actor)]
        )
    ; Out = In, Events = [rejected(Actor, no_barrier)] ).
perform(guard, Actor, _, Before, In, Out, Events) :-
    memberchk(Actor-OldGear, Before.equipment), gear_details(OldGear, _, Cooldown, _, _),
    ( Cooldown > 0 -> Out = In, Events = [rejected(Actor, guard_cooldown)]
    ; memberchk(Actor-Gear, In.equipment), Gear = gear(Bag,Reach,_),
      gear_details(Gear, Break, _, Shield, Known),
      game_parameter(guard_cooldown, Duration),
      set_gear_status(Actor, Bag, Reach, Break, Duration, Shield, Known, In, Ready),
      Out = Ready.put(guarding, [Actor|In.guarding]), Events = [guarded(Actor)] ).
perform(inspect, Actor, Position, Before, In, Out, Events) :-
    memberchk(Actor-Gear, In.equipment), Gear = gear(Bag,Reach,_),
    gear_details(Gear, Break, Guard, Shield, Known),
    game_parameter(interaction_radius, Radius),
    exclude(identified(Known), Before.fixtures, Unknown),
    ( closest_fixture(Position, Radius, Unknown, item(_), fixture(Id,item(Kind),_)),
      \+ memberchk(Id, In.consumed) ->
        set_gear_status(Actor, Bag, Reach, Break, Guard, Shield, [Id|Known], In, Out),
        Events = [inspected(Actor, Kind)]
    ; Out = In, Events = [rejected(Actor, no_unknown_item)] ).
perform(open_chest, Actor, Position, Before, In, Out, Events) :-
    game_parameter(interaction_radius, Radius),
    ( closest_fixture(Position, Radius, Before.fixtures, chest(closed,_), fixture(Id,_,_)),
      \+ memberchk(Id, In.opened) ->
        Out = In.put(opened, [Id|In.opened]), Events = [opened(Actor)]
    ; Out = In, Events = [rejected(Actor, no_closed_chest)] ).

identified(Known, fixture(Id,_,_)) :- memberchk(Id, Known).

% Rank the action-before targets by distance and stable identity, even on ties.
closest_fixture(From, Radius, Fixtures, Pattern, Target) :-
    findall(key(Distance,Id)-fixture(Id,Kind,At),
            ( member(fixture(Id,Kind,At), Fixtures), Kind = Pattern,
              within_sight(From, At, Radius), distance(From, At, Distance) ), Choices),
    keysort(Choices, [_-Target|_]).

collect_item(trap, Actor, Id, In, Out, [trapped(Actor)]) :-
    !, game_parameter(trap_stun_ticks, Duration),
    Out = In.put(_{consumed:[Id|In.consumed], stuns:[trap(Actor,Duration)|In.stuns]}).
collect_item(Kind, Actor, Id, In, Out, Events) :-
    memberchk(Actor-gear(Bag,Reach,Break), In.equipment),
    length(Bag, Items), game_parameter(inventory_capacity, Max),
    ( Items < Max ->
        replace_gear(Actor, gear([Kind|Bag],Reach,Break), In.equipment, Equipment),
        Out = In.put(_{consumed:[Id|In.consumed], equipment:Equipment}),
        Events = [item_taken(Actor,Kind)]
    ; Out = In, Events = [rejected(Actor, bag_full)] ).

apply_potion(reach, Actor, _, _, In, Out) :-
    memberchk(Actor-gear(Bag,_,Break), In.equipment),
    game_parameter(reach_potion_ticks, Duration),
    replace_gear(Actor, gear(Bag,Duration,Break), In.equipment, Equipment),
    Out = In.put(equipment, Equipment).
apply_potion(stun, Actor, _, Before, In, Out) :-
    selectchk(Actor-_, Before.actors, [Target-_]),
    game_parameter(stun_potion_ticks, Duration),
    Out = In.put(stuns, [potion(Target,Duration)|In.stuns]).
apply_potion(shield, Actor, _, _, In, Out) :-
    memberchk(Actor-Gear, In.equipment), Gear = gear(Bag,Reach,_),
    gear_details(Gear, Break, Guard, _, Known), game_parameter(shield_ticks, Duration),
    set_gear_status(Actor, Bag, Reach, Break, Guard, Duration, Known, In, Out).
apply_potion(detection, Actor, position(X,Y), Before, In, Out) :-
    once(room_at(X,Y,Room)),
    findall(Id, (member(fixture(Id,item(_),position(PX,PY)), Before.fixtures),
                 room_at(PX,PY,Room), \+ memberchk(Id, In.consumed)), Found),
    memberchk(Actor-Gear, In.equipment), Gear = gear(Bag,Reach,_),
    gear_details(Gear, Break, Guard, Shield, Known),
    append(Found, Known, All), sort(All, Unique),
    set_gear_status(Actor, Bag, Reach, Break, Guard, Shield, Unique, In, Out).

replace_gear(Actor, Gear, Before, [Actor-Gear|Others]) :-
    selectchk(Actor-_, Before, Others).
