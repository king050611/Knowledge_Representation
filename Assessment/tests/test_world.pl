:- use_module('../src/config', [game_parameter/2]).
:- use_module('../src/world').
:- use_module('../src/room_contents', [ground_relic/2, shuffle_contents/4]).
:- use_module(library(pairs), [pairs_keys_values/3]).
:- use_module(library(plunit)).
:- use_module(library(random), [getrand/1, setrand/1]).
:- use_module(library(ugraphs), [reachable/3, vertices_edges_to_ugraph/3]).

:- begin_tests(world).

test(w01_room_count_and_size) :-
    forall(member(Key-Value, [room_count-8, room_width-100, room_height-100,
                             move_speed-10, carry_speed-8, vision_radius-7,
                             max_ticks-300, passage_width-20]),
           assertion(game_parameter(Key, Value))),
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
    assertion(Candidates == [s01-room5-150-230, s02-room5-150-250, s03-room5-150-270,
                             s04-room4-150-30, s05-room4-150-50, s06-room4-150-70]),
    forall(member(Id-Room-X-Y, Candidates),
           ( initialize_world(Id), findall(Owner, room_at(X, Y, Owner), [Room]),
             \+ room_type(Room, item),
             \+ in_base(_, X, Y),
             \+ actor_position(_, X, Y)
           )).

test(w08_reinitialization_replaces_state) :-
    initialize_world(s01),
    shuffle_room_contents(_),
    \+ room_contents(room1, room1),
    initialize_world(s03),
    findall(State, relic_state(State), [ground(150, 270)]),
    findall(Type, room_type(room1, Type), [item]),
    findall(Contents, room_contents(room1, Contents), [room1]).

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
test(e06_item_room_spawn_rejected, [fail]) :- initialize_world(position(50, 50)).
test(e07_invalid_spawns_rejected) :-
    \+ initialize_world(position(150, 240)),
    \+ initialize_world(unknown),
    \+ initialize_world(position(bad, 250)),
    \+ initialize_world(_).

test(e08_queries_have_no_side_effects) :-
    initialize_world(s02),
    world_snapshot(Before),
    findall(Door, passage(room1, _, Door), [_, _]),
    findall(Spawn, relic_spawn(Spawn, _, _, _), [s01, s02, s03, s04, s05, s06]),
    once(base(player, room2, position(50, 150))),
    findall(Room, room_at(50, 150, Room), [room2]),
    world_snapshot(After),
    assertion(After == Before).

test(e09_repeated_initialization_keeps_expected_state) :-
    forall(member(Spawn, [s01, s03, s01, s03, s01]), initialize_world(Spawn)),
    world_snapshot(state(Actors, Types, Relics, Ticks, Statuses)),
    assertion(Actors == [player-50-150, ai-250-150]),
    assertion(Types == [room1-item, room2-normal, room3-trap, room4-item,
                        room5-normal, room6-trap, room7-normal, room8-item]),
    assertion(Relics == [ground(150, 230)]),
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

test(shuffle_moves_eligible_room_contents_in_one_cycle) :-
    initialize_world(s01),

    shuffle_room_contents(Moves),

    pairs_keys_values(Moves, Sources, Destinations),
    msort(Sources, [room1, room3, room4, room5, room6, room8]),
    Sources = [First|Rest],
    append(Rest, [First], Destinations),
    forall(member(From-To, Moves), assertion(room_contents(To, From))),
    assertion(room_contents(room2, room2)),
    assertion(room_contents(room7, room7)),
    memberchk(room5-Destination, Moves),
    once(room(Destination, bounds(Left, Top, _, _))),
    RelicX is Left + 50,
    RelicY is Top + 30,
    findall(State, relic_state(State), [ground(RelicX, RelicY)]),
    findall(Type, room_type(_, Type), Types),
    msort(Types, [item, item, item, normal, normal, normal, trap, trap]).

test(shuffle_preserves_room_object_state) :-
    ItemRoom = contents(room1, item, []),
    TrapRoom = contents(room3, trap, [relic(27, 71), barricade(12, 20, destroyed)]),
    Before = [room1-ItemRoom, room3-TrapRoom],
    shuffle_contents([room1, room3], Before, After, _),
    assertion(memberchk(room1-TrapRoom, After)),
    assertion(memberchk(room3-ItemRoom, After)),
    findall(State, ground_relic(After, State), [ground(27, 71)]).

test(potion_positions_vary_between_openings,
     [setup((getrand(RandomState), set_random(seed(94825)))), cleanup(setrand(RandomState))]) :-
    findall(Position,
            ( between(1,4,_), initialize_world(s02), relic_rush_world:world_snapshot(State),
              memberchk(fixture(item(room1),item(_),Position),State.fixtures) ), Positions),
    sort(Positions, Unique), length(Unique, Count), assertion(Count > 1),
    forall(member(position(X,Y), Positions),
           ( assertion(between(8,92,X)), assertion(between(8,92,Y)),
             assertion((X-64)^2+(Y-66)^2 >= 7^2) )).

test(shuffle_repositions_existing_potions_and_leaves_occupied_rooms_alone) :-
    Moving = contents(room1,item,[potion(50,50,stun),barricade(64,66,active),relic(45,55)]),
    Consumed = contents(room3,item,[]),
    Occupied = contents(room4,trap,[potion(60,70,trap)]),
    Before = [room1-Moving,room3-Consumed,room4-Occupied],
    shuffle_contents([room1,room3],Before,After,_),
    assertion(memberchk(room1-Consumed,After)),
    assertion(memberchk(room4-Occupied,After)),
    memberchk(room3-contents(room1,item,[potion(X,Y,stun),barricade(64,66,active),relic(45,55)]),After),
    assertion(between(8,92,X)), assertion(between(8,92,Y)),
    assertion(position(X,Y) \== position(50,50)),
    assertion((X-64)^2+(Y-66)^2 >= 7^2),
    assertion((X-45)^2+(Y-55)^2 >= 3^2).

test(shuffle_skips_empty_bases_and_each_occupied_room) :-
    initialize_world(s01),
    set_test_actor_positions([player-position(100, 250), ai-position(250, 250)]),

    shuffle_room_contents(Moves),

    pairs_keys_values(Moves, Sources, Destinations),
    EligibleRooms = [room1, room3, room4, room8],
    msort(Sources, EligibleRooms),
    msort(Destinations, EligibleRooms),
    assertion(room_contents(room2, room2)),
    assertion(room_contents(room7, room7)),
    assertion(room_contents(room5, room5)),
    assertion(room_contents(room6, room6)),
    assertion(actor_position(player, 100, 250)),
    assertion(actor_position(ai, 250, 250)),
    findall(X-Y, relic_state(ground(X, Y)), [RelicX-RelicY]),
    assertion(\+ in_base(_, RelicX, RelicY)).

test(shuffle_keeps_a_ground_relic_in_an_occupied_room) :-
    initialize_world(s01),
    set_test_actor_positions([player-position(150, 250), ai-position(250, 150)]),
    shuffle_room_contents(Moves),
    \+ memberchk(room5-_, Moves),
    findall(State, relic_state(State), [ground(150, 230)]).

test(shuffle_requires_a_running_world, [setup(clear_world), fail]) :-
    shuffle_room_contents(_).

test(random_openings_avoid_the_previous_exact_location) :-
    initialize_world(s02),
    initialize_world,
    once(relic_state(First)),
    assertion(First \== ground(150,250)),
    initialize_world,
    once(relic_state(Second)),
    assertion(First \== Second),
    findall(Type, room_type(_,Type), Types),
    msort(Types,[item,item,item,normal,normal,normal,trap,trap]),
    assertion(room_contents(room2,room2)), assertion(room_contents(room7,room7)).

world_snapshot(state(Actors, Types, Relics, Ticks, Statuses)) :-
    findall(Actor-X-Y, actor_position(Actor, X, Y), Actors),
    findall(Room-Type, room_type(Room, Type), Types),
    findall(Relic, relic_state(Relic), Relics),
    findall(Tick, current_tick(Tick), Ticks),
    findall(Status, game_status(Status), Statuses).

% World fixtures can arrange later-turn positions before movement is implemented.
set_test_actor_positions(Actors) :-
    findall(Actor-actor(Position, 0), member(Actor-Position, Actors), Positions),
    once(retract(relic_rush_world:live_world(world(_, Contents, Tick, Status, Treasure)))),
    assertz(relic_rush_world:live_world(world(Positions, Contents, Tick, Status, Treasure))).

clear_world :-
    retractall(relic_rush_world:live_world(_)).

:- end_tests(world).
