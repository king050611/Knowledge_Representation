:- module(relic_rush_world,
          [ initialize_world/0,
            initialize_world/1,
            room/2,
            room_at/3,
            legal_position/2,
            connected/2,
            passage/3,
            base/3,
            in_base/3,
            actor_position/3,
            room_type/2,
            relic_spawn/4,
            relic_state/1,
            current_tick/1,
            game_status/1
          ]).

:- use_module(config, [game_parameter/2]).
:- use_module(library(random), [random_member/2]).

:- dynamic actor_position/3, room_type/2, relic_state/1, current_tick/1, game_status/1.

% room_layout(Room, Column, Row, InitialType). Rows increase downwards.
room_layout(room1, 0, 0, item).
room_layout(room2, 0, 1, normal).
room_layout(room3, 0, 2, trap).
room_layout(room4, 1, 0, item).
room_layout(room5, 1, 2, normal).
room_layout(room6, 2, 2, trap).
room_layout(room7, 2, 1, normal).
room_layout(room8, 2, 0, item).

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

spawn_room(s01, room3).
spawn_room(s02, room5).
spawn_room(s03, room6).

room(Room, bounds(Left, Top, Right, Bottom)) :-
    room_layout(Room, Column, Row, _),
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
    ( room_layout(A, 1, _, _) -> Owner = A ; Owner = B ).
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

relic_spawn(Id, Room, X, Y) :-
    spawn_room(Id, Room),
    room_center(Room, position(X, Y)),
    interior_point(X, Y, Room),
    room_layout(Room, _, _, Type),
    Type \== item,
    \+ in_base(_, X, Y),
    \+ base(_, _, position(X, Y)).

initialize_world :-
    findall(position(X, Y), relic_spawn(_, _, X, Y), Candidates),
    random_member(position(X, Y), Candidates),
    reset_world(X, Y).

% A fixed scenario takes a spawn ID (such as s01) or position(X, Y).
initialize_world(Spawn) :-
    ground(Spawn),
    once(fixed_spawn(Spawn, X, Y)),
    reset_world(X, Y).

fixed_spawn(position(X, Y), SpawnX, SpawnY) :-
    number(X),
    number(Y),
    relic_spawn(_, _, SpawnX, SpawnY),
    X =:= SpawnX,
    Y =:= SpawnY.
fixed_spawn(Id, X, Y) :-
    atom(Id),
    relic_spawn(Id, _, X, Y).

reset_world(X, Y) :-
    with_mutex(relic_rush_world_reset, transaction(replace_world(X, Y))).

replace_world(X, Y) :-
    retractall(actor_position(_, _, _)),
    retractall(room_type(_, _)),
    retractall(relic_state(_)),
    retractall(current_tick(_)),
    retractall(game_status(_)),
    forall(room_layout(Room, _, _, Type), assertz(room_type(Room, Type))),
    forall(base(Actor, _, position(SpawnX, SpawnY)),
           assertz(actor_position(Actor, SpawnX, SpawnY))),
    assertz(relic_state(ground(X, Y))),
    assertz(current_tick(0)),
    assertz(game_status(running)).
