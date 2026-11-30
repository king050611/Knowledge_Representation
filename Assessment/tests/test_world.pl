:- use_module('../src/config', [game_parameter/2]).
:- use_module('../src/world').
:- use_module(library(plunit)).
:- use_module(library(ugraphs), [reachable/3, vertices_edges_to_ugraph/3]).

:- begin_tests(world).

test(w01_room_count_and_size) :-
    findall(Key-Value, game_parameter(Key, Value), Config),
    assertion(Config == [room_count-8, room_width-100, room_height-100,
                         move_speed-10, carry_speed-9, vision_radius-7,
                         max_ticks-300, passage_width-20]),
    findall(Bounds, room(_, Bounds), Rooms),
    length(Rooms, 8),
    forall(member(bounds(L, T, R, B), Rooms),
           ( assertion(R-L =:= 100), assertion(B-T =:= 100) )).

test(w02_unique_room_ids) :-
    findall(Room, room(Room, _), Rooms),
    sort(Rooms, Unique),
    assertion(Unique == [room1, room2, room3, room4, room5, room6, room7, room8]),
    same_length(Rooms, Unique).

test(w03_connected_map_and_passages) :-
    findall(Room, room(Room, _), Rooms),
    findall(A-B, connected(A, B), Edges),
    sort(Edges, UniqueEdges),
    length(Edges, 16),
    length(UniqueEdges, 16),
    forall(member(A-B, Edges),
           ( memberchk(A, Rooms),
             memberchk(B, Rooms),
             memberchk(B-A, Edges),
             findall(Door, passage(A, B, Door), [Passage]),
             findall(Door, passage(B, A, Door), [Passage]),
             Passage = doorway(_, _, Low, High),
             assertion(High-Low =:= 20)
           )),
    vertices_edges_to_ugraph(Rooms, Edges, Graph),
    reachable(room1, Graph, Reached),
    assertion(Reached == Rooms).

test(w04_player_starts_in_own_base) :-
    initialize_world(s01),
    findall(X-Y, actor_position(player, X, Y), [50-150]),
    once(in_base(player, 50, 150)),
    \+ in_base(ai, 50, 150).

test(w05_ai_starts_in_own_base) :-
    initialize_world(s01),
    findall(X-Y, actor_position(ai, X, Y), [250-150]),
    once(in_base(ai, 250, 150)),
    \+ in_base(player, 250, 150).

test(w06_random_spawn_creates_one_ground_relic) :-
    initialize_world,
    findall(State, relic_state(State), [ground(X, Y)]),
    once(relic_spawn(_, _, X, Y)).

test(w07_all_candidates_are_legal) :-
    initialize_world(s01),
    findall(Id-Room-X-Y, relic_spawn(Id, Room, X, Y), Candidates),
    assertion(Candidates == [s01-room3-50-250, s02-room5-150-250, s03-room6-250-250]),
    forall(member(_-Room-X-Y, Candidates),
           ( findall(Owner, room_at(X, Y, Owner), [Room]),
             \+ room_type(Room, item),
             \+ in_base(_, X, Y),
             \+ actor_position(_, X, Y)
           )).

test(w08_reinitialization_replaces_state) :-
    initialize_world(s01),
    once(retract(relic_rush_world:room_type(room1, item))),
    assertz(relic_rush_world:room_type(room1, normal)),
    initialize_world(s03),
    findall(State, relic_state(State), [ground(250, 250)]),
    findall(Type, room_type(room1, Type), [item]).

test(w09_initial_tick) :-
    initialize_world(s01),
    findall(Tick, current_tick(Tick), [0]).

test(w10_initial_status) :-
    initialize_world(s01),
    findall(Status, game_status(Status), [running]).

test(w11_interior_coordinates_have_unique_rooms) :-
    findall(Room, room_at(50, 50, Room), [room1]),
    findall(Room, room_at(150, 50, Room), [room4]),
    findall(Room, room_at(250, 150, Room), [room7]).

test(w12_fixed_spawn_is_reproducible) :-
    initialize_world(s02),
    world_snapshot(First),
    initialize_world(s01),
    initialize_world(position(150, 250)),
    world_snapshot(Last),
    assertion(Last == First).

test(e01_void_is_illegal, [fail]) :- legal_position(150, 150).
test(e02_outside_map_is_illegal) :-
    \+ legal_position(-1, 50),
    \+ legal_position(350, 150),
    \+ legal_position(0, 50).
test(e03_wall_is_illegal) :-
    \+ legal_position(100, 80),
    \+ legal_position(100, 20),
    \+ legal_position(100, 100).
test(e04_door_has_one_owner) :-
    forall(member(X-Y-Expected, [100-250-room5, 200-250-room5, 100-50-room4,
                                100-40-room4, 100-60-room4, 50-200-room2,
                                250-200-room7]),
           findall(Room, room_at(X, Y, Room), [Expected])).

test(e05_base_spawn_rejected, [fail]) :- initialize_world(position(50, 150)).
test(e06_item_room_spawn_rejected, [fail]) :- initialize_world(position(150, 50)).
test(e07_invalid_spawns_rejected) :-
    \+ initialize_world(position(150, 240)),
    \+ initialize_world(unknown),
    \+ initialize_world(position(bad, 250)),
    \+ initialize_world(_).

test(e08_queries_have_no_side_effects) :-
    initialize_world(s02),
    world_snapshot(Before),
    findall(Door, passage(room1, _, Door), [_, _]),
    findall(Spawn, relic_spawn(Spawn, _, _, _), [s01, s02, s03]),
    once(base(player, room2, position(50, 150))),
    findall(Room, room_at(50, 150, Room), [room2]),
    world_snapshot(After),
    assertion(After == Before).

test(e09_repeated_initialization_keeps_exactly_13_records) :-
    forall(member(Spawn, [s01, s03, s01, s03, s01]), initialize_world(Spawn)),
    world_snapshot(state(Actors, Types, Relics, Ticks, Statuses)),
    assertion(Actors == [player-50-150, ai-250-150]),
    assertion(Types == [room1-item, room2-normal, room3-trap, room4-item,
                        room5-normal, room6-trap, room7-normal, room8-item]),
    assertion(Relics == [ground(50, 250)]),
    assertion(Ticks == [0]),
    assertion(Statuses == [running]).

test(e10_failed_initialization_preserves_world, [setup(clear_world)]) :-
    \+ initialize_world(unknown),
    world_snapshot(state([], [], [], [], [])),
    initialize_world(s03),
    world_snapshot(Before),
    \+ initialize_world(position(150, 150)),
    world_snapshot(After),
    assertion(After == Before).

world_snapshot(state(Actors, Types, Relics, Ticks, Statuses)) :-
    findall(Actor-X-Y, actor_position(Actor, X, Y), Actors),
    findall(Room-Type, room_type(Room, Type), Types),
    findall(Relic, relic_state(Relic), Relics),
    findall(Tick, current_tick(Tick), Ticks),
    findall(Status, game_status(Status), Statuses).

clear_world :-
    retractall(relic_rush_world:actor_position(_, _, _)),
    retractall(relic_rush_world:room_type(_, _)),
    retractall(relic_rush_world:relic_state(_)),
    retractall(relic_rush_world:current_tick(_)),
    retractall(relic_rush_world:game_status(_)).

:- end_tests(world).
