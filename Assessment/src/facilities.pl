:- module(relic_rush_facilities,
          [ initial_objects/3, empty_equipment/1, travel_limit/3, attack_reach/2,
            barrier_clear/3, stop_at_barrier/4, safe_relic_drop/3, facility_turn/4
          ]).

:- use_module(config, [game_parameter/2]).
:- use_module(world_map, [distance/3, within_sight/3, safe_drop/2, room_at/3, room/2,
                          on_segment/4, segment_distance/4]).
:- use_module(library(random), [random_member/2]).

initial_objects(Room, Type, Objects) :-
    ( Type == item -> random_member(Potion, [slow, reach]), Items = [potion(50, 50, Potion)]
    ; Type == trap -> Items = [potion(50, 50, trap)]
    ; Items = [] ),
    ( memberchk(Room, [room1, room8]) -> Objects = [barricade(64, 66, active)|Items]
    ; Objects = Items ).

empty_equipment([player-gear([],0,0,none), ai-gear([],0,0,none)]).

travel_limit(Basic, gear(_,Slow,_,_), Limit) :-
    ( Slow > 0 -> game_parameter(slow_multiplier, Factor), Limit is Basic*Factor
    ; Limit = Basic ).

attack_reach(gear(_,_,Reach,_), Radius) :-
    ( Reach > 0 -> game_parameter(boosted_attack_radius, Radius)
    ; game_parameter(attack_radius, Radius) ).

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
exclusion_radius(barrier(active), Margin, Radius) :-
    game_parameter(barricade_radius, Size), Radius is Margin+Size.

facility_turn(Before, Actions, Result, Events) :-
    maplist(decay, Before.equipment, Equipment),
    Start = effects{equipment:Equipment, consumed:[], broken:[], trapped:[]},
    Tick is Before.tick+1,
    ( 1 is Tick mod 2 -> Order = [player,ai] ; Order = [ai,player] ),
    Order = [First,Second],
    facility_action(First, Actions, Before, Start, Middle, FirstEvents),
    facility_action(Second, Actions, Before, Middle, Result, SecondEvents),
    append(FirstEvents, SecondEvents, Events).

decay(Actor-gear(Bag,Slow,Reach,_), Actor-gear(Bag,S,R,none)) :-
    S is max(0,Slow-1), R is max(0,Reach-1).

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

perform(take_item, Actor, Position, Before, In, Out, Events) :-
    game_parameter(pickup_radius, Radius),
    ( nearby_fixture(item(Kind), Position, Radius, Before.fixtures, In.consumed, Id) ->
        collect_item(Kind, Actor, Id, In, Out, Events)
    ; Out = In, Events = [rejected(Actor, no_item)] ).
perform(use(Kind), Actor, Position, Before, In, Out, Events) :-
    memberchk(Actor-gear(Bag,Slow,Reach,Break), In.equipment),
    ( selectchk(Kind, Bag, Rest) ->
        replace_gear(Actor, gear(Rest,Slow,Reach,Break), In.equipment, Used),
        ( apply_potion(Kind, Actor, Position, Before.actors, Used, Equipment) ->
            Out = In.put(equipment, Equipment), Events = [used(Actor, Kind)]
        ; Out = In, Events = [rejected(Actor, no_visible_target)] )
    ; Out = In, Events = [rejected(Actor, no_potion)] ).
perform(break, Actor, Position, Before, In, Out, Events) :-
    game_parameter(barricade_reach, Radius),
    ( nearby_fixture(barrier(active), Position, Radius, Before.fixtures, In.broken, Id) ->
        memberchk(Actor-gear(_,_,_,Previous), Before.equipment),
        ( Previous == Id -> Out = In.put(broken, [Id|In.broken]), Events = [broke(Actor)]
        ; memberchk(Actor-gear(Bag,S,R,_), In.equipment),
          replace_gear(Actor, gear(Bag,S,R,Id), In.equipment, Equipment),
          Out = In.put(equipment, Equipment), Events = [breaking(Actor)]
        )
    ; Out = In, Events = [rejected(Actor, no_barrier)] ).

nearby_fixture(Kind, Position, Radius, Fixtures, Unavailable, Id) :-
    findall(D-Candidate,
            ( member(fixture(Candidate, Kind, At), Fixtures),
              \+ memberchk(Candidate, Unavailable),
              within_sight(Position, At, Radius), distance(Position, At, D) ), Pairs),
    keysort(Pairs, [_-Id|_]),
    memberchk(fixture(Id,Kind,_), Fixtures).

collect_item(trap, Actor, Id, In, Out, [trapped(Actor)]) :-
    !, Out = In.put(_{consumed:[Id|In.consumed], trapped:[Actor|In.trapped]}).
collect_item(Kind, Actor, Id, In, Out, Events) :-
    memberchk(Actor-gear(Bag,Slow,Reach,Break), In.equipment),
    length(Bag, Items), game_parameter(inventory_capacity, Max),
    ( Items < Max ->
        replace_gear(Actor, gear([Kind|Bag],Slow,Reach,Break), In.equipment, Equipment),
        Out = In.put(_{consumed:[Id|In.consumed], equipment:Equipment}),
        Events = [item_taken(Actor,Kind)]
    ; Out = In, Events = [rejected(Actor, bag_full)] ).

apply_potion(reach, Actor, _, _, Before, After) :-
    memberchk(Actor-gear(Bag,Slow,_,Break), Before),
    game_parameter(potion_duration, Duration),
    replace_gear(Actor, gear(Bag,Slow,Duration,Break), Before, After).
apply_potion(slow, Actor, Position, Actors, Before, After) :-
    member(Target-actor(At,_), Actors), Target \== Actor,
    game_parameter(vision_radius, Radius), within_sight(Position, At, Radius),
    memberchk(Target-gear(Bag,_,Reach,Break), Before),
    game_parameter(potion_duration, Duration),
    replace_gear(Target, gear(Bag,Duration,Reach,Break), Before, After).

replace_gear(Actor, Gear, Before, [Actor-Gear|Others]) :-
    selectchk(Actor-_, Before, Others).
