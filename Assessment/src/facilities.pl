:- module(relic_rush_facilities,
          [ initial_objects/3, relocate_potion/3, empty_equipment/1, empty_equipment/2, attack_reach/2,
            safe_relic_drop/3, facility_turn/4,
            attack_path/4,
            closest_fixture/5, target_fixture/6, action_target/3
          ]).

:- use_module(config, [game_parameter/2]).
:- use_module(roster, [rivals/3, turn_order/3]).
:- use_module(world_map, [distance/3, within_sight/3, clear_segment/2, safe_drop/2, room_at/3, room/2]).
:- use_module(library(lists), [numlist/3]).
:- use_module(library(random), [random_member/2, random_permutation/2]).

initial_objects(Room, Type, Objects) :-
    ( Type == item -> random_member(Potion, [stun, reach]), Items = [potion(none, none, Potion)]
    ; Type == trap -> Items = [potion(none, none, trap)]
    ; Items = [] ),
    template_features(Room, Features),
    append(Features, Items, Fixtures),
    relocate_potion(Room, Fixtures, Objects).

template_features(room3, [object(portal(a),portal(main,active),26,70)]) :- !.
template_features(room6, [object(portal(b),portal(main,active),74,70)]) :- !.
template_features(room4, [object(chest(room4),chest(closed,reach),74,74)]) :- !.
template_features(north_east, [object(portal(a),portal(main,active),26,70),object(coin(north_east),coin,21,28)]) :- !.
template_features(south_west, [object(portal(b),portal(main,active),74,70)]) :- !.
template_features(vault, [object(chest(vault),chest(closed,stun),74,74),object(coin(vault),coin,21,28)]) :- !.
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

potion_clearance(relic(X, Y), position(X, Y), Radius) :-
    game_parameter(drop_margin, Radius).
potion_clearance(object(_, Kind, X, Y), position(X, Y), Radius) :-
    number(X), number(Y), game_parameter(drop_margin, Margin),
    exclusion_radius(Kind, Margin, Radius).
potion_clearance(potion(X,Y,_), position(X,Y), Radius) :-
    number(X), number(Y), game_parameter(drop_margin, Radius).

empty_equipment(Equipment) :- empty_equipment([player,ai], Equipment).
empty_equipment(Actors, Equipment) :- maplist(empty_gear, Actors, Equipment).
empty_gear(Actor, Actor-gear([],0)).

attack_reach(gear(_,Reach), Radius) :-
    ( Reach > 0 -> game_parameter(boosted_attack_radius, Radius)
    ; game_parameter(attack_radius, Radius) ).

attack_path(From, To, Radius, Status) :-
    distance(From, To, Gap),
    ( Gap > Radius -> Status = attack_out_of_range
    ; \+ clear_segment(From, To) -> Status = attack_wall
    ; Status = ready ).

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
facility_turn(Before, Actions, Result, Events) :-
    maplist(decay, Before.equipment, Equipment),
    Start = effects{equipment:Equipment, consumed:[], opened:[], stuns:[]},
    Tick is Before.tick+1,
    turn_order(Before, Tick, Order),
    facility_actions(Order, Actions, Before, Start, Result, Events).

facility_actions([], _, _, State, State, []).
facility_actions([Actor|Order], Actions, Before, In, Out, Events) :-
    facility_action(Actor, Actions, Before, In, Next, First),
    facility_actions(Order, Actions, Before, Next, Out, Rest),
    append(First, Rest, Events).

decay(Actor-gear(Bag,Reach), Actor-gear(Bag,Remaining)) :-
    Remaining is max(0, Reach-1).

facility_action(Actor, Actions, Before, In, Out, Events) :-
    ( memberchk(Actor-Action, Actions), facility_command(Action, Kind, Target) ->
        memberchk(Actor-actor(Position, Stun), Before.actors),
        ( Stun > 0 -> Out = In, Events = [rejected(Actor, stunned)]
        ; perform(Kind, Target, Actor, Position, Before, In, Out, Events) )
    ; Out = In, Events = [] ).

facility_command(use(Potion), use(Potion), nearest).
facility_command(Action, Kind, Target) :-
    member(Kind, [take_item,open_chest]), action_target(Action, Kind, Target).

perform(take_item, Target, Actor, Position, Before, In, Out, Events) :-
    game_parameter(pickup_radius, Radius),
    ( target_fixture(Target, Position, Radius, Before.fixtures, item(_), fixture(Id,item(Kind),_)) ->
        ( memberchk(Id, In.consumed) -> Out = In, Events = [rejected(Actor,item_contested)]
        ; collect_item(Kind, Actor, Id, In, Out, Events) )
    ; Out = In, Events = [rejected(Actor, no_item)] ).
perform(use(Kind), _, Actor, Position, Before, In, Out, Events) :-
    memberchk(Actor-gear(Bag,Reach), In.equipment),
    ( selectchk(Kind, Bag, Rest) ->
        replace_gear(Actor, gear(Rest,Reach), In.equipment, Used),
        ( apply_potion(Kind, Actor, Position, Before, In.put(equipment, Used), Out) ->
            Events = [used(Actor, Kind)]
        ; Out = In, Events = [rejected(Actor,no_target)] )
    ; Out = In, Events = [rejected(Actor, no_potion)] ).
perform(open_chest, Target, Actor, Position, Before, In, Out, Events) :-
    game_parameter(interaction_radius, Radius),
    ( target_fixture(Target, Position, Radius, Before.fixtures, chest(closed,_), fixture(Id,_,_)),
      \+ memberchk(Id, In.opened) ->
        Out = In.put(opened, [Id|In.opened]), Events = [opened(Actor)]
    ; Out = In, Events = [rejected(Actor, no_closed_chest)] ).

% Rank the action-before targets by distance and stable identity, even on ties.
closest_fixture(From, Radius, Fixtures, Pattern, Target) :-
    findall(key(Distance,Id)-fixture(Id,Kind,At),
            ( member(fixture(Id,Kind,At), Fixtures), Kind = Pattern,
              within_sight(From, At, Radius), distance(From, At, Distance) ), Choices),
    keysort(Choices, [_-Target|_]).

action_target(Action, Kind, nearest) :- Action == Kind.
action_target(Action, Kind, id(Id)) :- compound(Action), compound_name_arguments(Action, Kind, [Id]).

target_fixture(nearest, From, Radius, Fixtures, Pattern, Target) :-
    closest_fixture(From, Radius, Fixtures, Pattern, Target).
target_fixture(id(Id), From, Radius, Fixtures, Kind, fixture(Id,Kind,At)) :-
    memberchk(fixture(Id,Kind,At), Fixtures), within_sight(From, At, Radius).

collect_item(trap, Actor, Id, In, Out, [trapped(Actor)]) :-
    !, game_parameter(trap_stun_ticks, Duration),
    Out = In.put(_{consumed:[Id|In.consumed], stuns:[trap(Actor,Duration)|In.stuns]}).
collect_item(Kind, Actor, Id, In, Out, Events) :-
    memberchk(Actor-gear(Bag,Reach), In.equipment),
    length(Bag, Items), game_parameter(inventory_capacity, Max),
    ( Items < Max ->
        replace_gear(Actor, gear([Kind|Bag],Reach), In.equipment, Equipment),
        Out = In.put(_{consumed:[Id|In.consumed], equipment:Equipment}),
        Events = [item_taken(Actor,Kind)]
    ; Out = In, Events = [rejected(Actor, bag_full)] ).

apply_potion(reach, Actor, _, _, In, Out) :-
    memberchk(Actor-gear(Bag,_), In.equipment),
    game_parameter(reach_potion_ticks, Duration),
    replace_gear(Actor, gear(Bag,Duration), In.equipment, Equipment),
    Out = In.put(equipment, Equipment).
apply_potion(stun, Actor, Position, Before, In, Out) :-
    findall(Gap-Rival, (rivals(Before,Actor,Rival), memberchk(Rival-actor(At,_),Before.actors),
                       distance(Position,At,Gap)), Choices),
    keysort(Choices, [_-Target|_]),
    game_parameter(stun_potion_ticks, Duration),
    Out = In.put(stuns, [potion(Target,Duration)|In.stuns]).

replace_gear(Actor, Gear, Before, [Actor-Gear|Others]) :-
    selectchk(Actor-_, Before, Others).
