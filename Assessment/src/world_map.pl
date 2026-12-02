:- module(relic_rush_map,
          [ room/2,
            room_center/2,
            room_at/3,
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
            in_base/3
          ]).

:- use_module(config, [game_parameter/2]).

% room_layout(Room, Column, Row). Rows increase downwards.
room_layout(room1, 0, 0).
room_layout(room2, 0, 1).
room_layout(room3, 0, 2).
room_layout(room4, 1, 0).
room_layout(room5, 1, 2).
room_layout(room6, 2, 2).
room_layout(room7, 2, 1).
room_layout(room8, 2, 0).

connection(room1, room2).
connection(room2, room3).
connection(room3, room5).
connection(room5, room6).
connection(room6, room7).
connection(room7, room8).
connection(room8, room4).
connection(room4, room1).

home_room(player, room2).
home_room(ai, room7).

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
doorway_owner(doorway(x, _, _, _), A, B, Owner) :-
    ( room_layout(A, 1, _) -> Owner = A ; Owner = B ).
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
