:- module(relic_rush_map,
          [ room/2,
            room_center/2,
            map_geometry/1,
            room_at/3,
            position_room/2,
            interior_point/3,
            legal_position/2,
            connected/2,
            passage/3,
            clear_segment/2,
            safe_drop/2,
            distance/3,
            cardinal_target/3,
            on_segment/4,
            segment_distance/4,
            within_sight/3,
            base/3,
            in_base/3, map_profile/1, select_map/1, protected_room/1, npc/3, place_npcs/1
          ]).

:- use_module(config, [game_parameter/2]).
:- use_module(library(random), [random_member/2, random_select/3]).

% room_layout(Room, Column, Row). Rows increase downwards.
:- dynamic active_map/1, npc_room/2.
:- discontiguous layout/4, home/3.
active_map(classic).

map_profile(Profile) :- active_map(Profile).
select_map(Profile) :-
    memberchk(Profile, [classic,dungeon]),
    retractall(active_map(_)), assertz(active_map(Profile)),
    retractall(npc_room(_, _)).

room_layout(Room, X, Y) :- active_map(Profile), layout(Profile, Room, X, Y).

connection(A, B) :-
    active_map(Profile),
    ( Profile == classic -> classic_connection(A, B)
    ; layout(Profile,A,X,Y), layout(Profile,B,NX,NY),
      A @< B, 1 =:= abs(X-NX)+abs(Y-NY),
      \+ ( A == dungeon_ai, B == vault ) ).

protected_room(Room) :- base(_, Room, _).
protected_room(Room) :- npc(_, Room, _).

npc(Kind, Room, Position) :-
    active_map(dungeon), npc_room(Kind, Room), room_center(Room, Position).

place_npcs(RelicRooms) :-
    findall(Room,
            ( room_layout(Room, _, _), \+ base(_, Room, _), \+ memberchk(Room, RelicRooms) ),
            Candidates),
    random_select(Merchant, Candidates, Remaining),
    random_member(Thief, Remaining),
    assertz(npc_room(merchant, Merchant)),
    assertz(npc_room(thief, Thief)).

layout(classic, room1, 0, 0).
layout(classic, room2, 0, 1).
layout(classic, room3, 0, 2).
layout(classic, room4, 1, 0).
layout(classic, room5, 1, 2).
layout(classic, room6, 2, 2).
layout(classic, room7, 2, 1).
layout(classic, room8, 2, 0).

classic_connection(room1, room2).
classic_connection(room2, room3).
classic_connection(room3, room5).
classic_connection(room5, room6).
classic_connection(room6, room7).
classic_connection(room7, room8).
classic_connection(room8, room4).
classic_connection(room4, room1).

home(classic, player, room2).
home(classic, ai, room7).

layout(dungeon, market, 2, 0).
layout(dungeon, lookout, 4, 0).
layout(dungeon, north_west, 1, 1).
layout(dungeon, north_archive, 2, 1).
layout(dungeon, north_gallery, 3, 1).
layout(dungeon, north_east, 4, 1).
layout(dungeon, dungeon_player, 0, 2).
layout(dungeon, west_gate, 1, 2).
layout(dungeon, crossroads, 2, 2).
layout(dungeon, east_gate, 4, 2).
layout(dungeon, dungeon_ai, 5, 2).
layout(dungeon, south_west, 1, 3).
layout(dungeon, south_archive, 2, 3).
layout(dungeon, south_gallery, 3, 3).
layout(dungeon, south_east, 4, 3).
layout(dungeon, vault, 5, 3).
layout(dungeon, cellar, 1, 4).
layout(dungeon, den, 3, 4).

home(dungeon, player, dungeon_player).
home(dungeon, ai, dungeon_ai).

home_room(Actor, Room) :- active_map(Profile), home(Profile, Actor, Room).

room(Room, bounds(Left, Top, Right, Bottom)) :-
    room_layout(Room, Column, Row),
    game_parameter(room_width, Width),
    game_parameter(room_height, Height),
    Left is Column * Width,
    Top is Row * Height,
    Right is Left + Width,
    Bottom is Top + Height.

room_center(Room, position(X, Y)) :-
    room(Room, bounds(Left, Top, Right, Bottom)),
    X is (Left + Right) / 2,
    Y is (Top + Bottom) / 2.

connected(A, B) :- connection(A, B).
connected(A, B) :- connection(B, A).

% passage(A, B, doorway(Axis, Boundary, Low, High)).
% Axis identifies the fixed coordinate. Low and High are inclusive.
passage(A, B, Doorway) :-
    ( connection(A, B)
    ; connection(B, A)
    ),
    room(A, BoundsA),
    room(B, BoundsB),
    common_edge(BoundsA, BoundsB, Axis, Boundary, Start, End),
    game_parameter(passage_width, Width),
    Width > 0,
    Width =< End - Start,
    Low is (Start + End - Width) / 2,
    High is (Start + End + Width) / 2,
    Doorway = doorway(Axis, Boundary, Low, High).

common_edge(bounds(LeftA, TopA, RightA, BottomA),
            bounds(LeftB, TopB, RightB, BottomB), x, X, Start, End) :-
    adjoining_coordinate(LeftA, RightA, LeftB, RightB, X),
    Start is max(TopA, TopB),
    End is min(BottomA, BottomB).
common_edge(bounds(LeftA, TopA, RightA, BottomA),
            bounds(LeftB, TopB, RightB, BottomB), y, Y, Start, End) :-
    adjoining_coordinate(TopA, BottomA, TopB, BottomB, Y),
    Start is max(LeftA, LeftB),
    End is min(RightA, RightB).

adjoining_coordinate(_, High, Low, _, High) :- High =:= Low.
adjoining_coordinate(Low, _, _, High, Low) :- Low =:= High.

% room_at(+X, +Y, ?Room) succeeds once for a legal interior or door point.
room_at(X, Y, Room) :-
    number(X),
    number(Y),
    ( interior_point(X, Y, Owner)
    ; passage(A, B, Doorway),
      A @< B,
      on_doorway(Doorway, X, Y),
      doorway_owner(Doorway, A, B, Owner)
    ),
    Room = Owner.

interior_point(X, Y, Room) :-
    room(Room, bounds(Left, Top, Right, Bottom)),
    Left < X, X < Right,
    Top < Y, Y < Bottom.

on_doorway(doorway(x, Boundary, Low, High), X, Y) :-
    X =:= Boundary, Low =< Y, Y =< High.
on_doorway(doorway(y, Boundary, Low, High), X, Y) :-
    Y =:= Boundary, Low =< X, X =< High.

% Vertical doors belong to the middle column. Horizontal doors belong to the
% room above the boundary (lower Y).
doorway_owner(doorway(x, Boundary, _, _), A, B, Owner) :-
    ( active_map(classic) ->
        ( room_layout(A, 1, _) -> Owner = A ; Owner = B )
    ; room(A,bounds(_,_,Boundary,_)) -> Owner = A ; Owner = B ).
doorway_owner(doorway(y, Boundary, _, _), A, B, Owner) :-
    room(A, bounds(_, _, _, BottomA)),
    ( BottomA =:= Boundary -> Owner = A ; Owner = B ).

legal_position(X, Y) :- room_at(X, Y, _).

base(Actor, Room, Spawn) :-
    home_room(Actor, Room),
    room_center(Room, Spawn).

in_base(Actor, X, Y) :-
    home_room(Actor, Room),
    room_at(X, Y, Room).

% Geometry only: open passages and fixed walls. Check both the crossings and
% the open intervals between them, including segments along a wall.
clear_segment(position(X0, Y0), position(X1, Y1)) :-
    findall(T, (crossing(x, X0, X1, T) ; crossing(y, Y0, Y1, T)), Crossings),
    sort([0.0, 1.0|Crossings], Times),
    forall(member(T, Times), segment_position(X0, Y0, X1, Y1, T)),
    clear_intervals(Times, X0, Y0, X1, Y1).

crossing(Axis, From, To, T) :-
    From =\= To,
    room(_, Bounds),
    boundary(Axis, Bounds, Edge),
    T is (Edge-From)/(To-From),
    T > 0, T < 1.

boundary(x, bounds(Left, _, Right, _), Edge) :- member(Edge, [Left, Right]).
boundary(y, bounds(_, Top, _, Bottom), Edge) :- member(Edge, [Top, Bottom]).

clear_intervals([_], _, _, _, _).
clear_intervals([T, U|Times], X0, Y0, X1, Y1) :-
    Mid is (T+U)/2,
    segment_position(X0, Y0, X1, Y1, Mid),
    clear_intervals([U|Times], X0, Y0, X1, Y1).

segment_position(X0, Y0, X1, Y1, T) :-
    X is X0+(X1-X0)*T,
    Y is Y0+(Y1-Y0)*T,
    snap_coordinate(X, SX),
    snap_coordinate(Y, SY),
    once(legal_position(SX, SY)).

snap_coordinate(Value, Snapped) :-
    Integer is round(Value),
    ( abs(Value-Integer) < 0.00000001 -> Snapped = Integer ; Snapped = Value ).

safe_drop(position(X, Y), position(DropX, DropY)) :-
    once(room_at(X, Y, Room)),
    room(Room, bounds(L, T, R, B)),
    game_parameter(drop_margin, Margin),
    DropX is min(R-Margin, max(L+Margin, X)),
    DropY is min(B-Margin, max(T+Margin, Y)).

within_sight(From, To, Radius) :-
    distance(From, To, D), D =< Radius,
    clear_segment(From, To).

distance(position(X, Y), position(TX, TY), D) :-
    D is sqrt((TX-X)^2+(TY-Y)^2).

% Project onto one axis at a time, preferring the larger remaining distance.
cardinal_target(position(X, Y), position(TX, TY), AxisTarget) :-
    ( abs(TX-X) >= abs(TY-Y) -> Axes = [x,y] ; Axes = [y,x] ),
    member(Axis, Axes),
    ( Axis == x -> TX =\= X, AxisTarget = position(TX, Y)
    ; TY =\= Y, AxisTarget = position(X, TY) ).

on_segment(position(X,Y), position(TX,TY), T, position(PX,PY)) :-
    ( TX =:= X -> PX = X ; PX is X+(TX-X)*T ),
    ( TY =:= Y -> PY = Y ; PY is Y+(TY-Y)*T ).

segment_distance(position(X,Y), position(AX,AY), position(BX,BY), D) :-
    VX is BX-AX, VY is BY-AY, Len2 is VX*VX+VY*VY,
    ( Len2 =:= 0 -> T = 0
    ; T is max(0, min(1, ((X-AX)*VX+(Y-AY)*VY)/Len2)) ),
    on_segment(position(AX,AY), position(BX,BY), T, Closest),
    distance(position(X,Y), Closest, D).

position_room(position(X,Y),Room) :- once(room_at(X,Y,Room)).

map_geometry(Map) :-
    findall(_{id:Room, bounds:[L,T,R,B], base:Base},
            ( room(Room, bounds(L,T,R,B)),
              ( base(Actor, Room, _) -> Base = Actor ; Base = none )
            ), Rooms),
    findall(_{rooms:[A,B], axis:Axis, fixed:Fixed, low:Low, high:High},
            ( passage(A, B, doorway(Axis, Fixed, Low, High)), A @< B ), Doors),
    map_profile(Profile), length(Rooms, Count),
    Map = map{rooms:Rooms, doors:Doors, profile:Profile, room_count:Count}.
