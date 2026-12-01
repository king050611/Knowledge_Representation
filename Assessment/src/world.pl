:- module(relic_rush_world,
          [ initialize_world/0,
            initialize_world/1,
            shuffle_room_contents/1,
            room/2,
            room_contents/2,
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
            world_snapshot/1,
            apply_round/3,
            current_tick/1,
            game_status/1
          ]).

:- reexport(world_map,
            [ room/2, room_at/3, legal_position/2, connected/2, passage/3,
              base/3, in_base/3
            ]).
:- reexport(room_contents, [relic_spawn/4]).
:- use_module(room_contents,
              [ initial_room_contents/3, room_contents_id/3, room_contents_type/3,
                ground_relic/2, shuffle_contents/4, update_ground_relic/4,
                room_fixtures/2, update_fixtures/4
              ]).
:- use_module(config, [game_parameter/2]).
:- use_module(facilities, [empty_equipment/1]).
:- use_module(round_rules, [resolve_round/5]).
:- use_module(library(random), [random_member/2]).

% The world module commits all changes to the current match together.
:- dynamic live_world/1.

actor_position(Actor, X, Y) :-
    live_world(world(Actors, _, _, _, _)),
    member(Actor-actor(position(X, Y), _), Actors).

room_contents(Room, Id) :-
    live_world(world(_, Contents, _, _, _)),
    room_contents_id(Contents, Room, Id).

room_type(Room, Type) :-
    live_world(world(_, Contents, _, _, _)),
    room_contents_type(Contents, Room, Type).

relic_state(State) :-
    live_world(world(_, Contents, _, _, meta(Marker,_,_))),
    ( Marker = carried(_) -> State = Marker ; ground_relic(Contents, State) ).

current_tick(Tick) :-
    live_world(world(_, _, Tick, _, _)).

game_status(Status) :-
    live_world(world(_, _, _, Status, _)).

world_snapshot(Snapshot) :-
    live_world(World),
    once(match_snapshot(World, Snapshot)).

match_snapshot(world(Actors, Contents, Tick, Status, meta(Marker,Equipment,_)), Snapshot) :-
    ( Marker = carried(_) -> Treasure = Marker
    ; ground_relic(Contents, ground(X, Y)), Treasure = ground(position(X, Y), Marker)
    ),
    findall(Room-Type, room_contents_type(Contents, Room, Type), Types),
    room_fixtures(Contents, Fixtures),
    Snapshot = state{actors:Actors, tick:Tick, status:Status, treasure:Treasure,
                     types:Types, equipment:Equipment, fixtures:Fixtures}.

initialize_world :-
    with_mutex(relic_rush_world, transaction(randomize_world)).

randomize_world :-
    findall(position(X, Y), relic_spawn(_, _, X, Y), Candidates),
    ( live_world(world(_,_,_,_,meta(_,_,Previous))), selectchk(Previous,Candidates,Alternatives) ->
        Pool = Alternatives
    ; Pool = Candidates ),
    random_member(Spawn, Pool),
    reset_world(random, Spawn).

% A fixed scenario takes a spawn ID (such as s01) or position(X, Y).
initialize_world(Spawn) :-
    ground(Spawn),
    once(fixed_spawn(Spawn, Position)),
    with_mutex(relic_rush_world, transaction(reset_world(fixed, Position))).

fixed_spawn(position(X, Y), position(SpawnX, SpawnY)) :-
    number(X),
    number(Y),
    relic_spawn(_, _, SpawnX, SpawnY),
    X =:= SpawnX,
    Y =:= SpawnY.
fixed_spawn(Id, position(X, Y)) :-
    atom(Id),
    relic_spawn(Id, _, X, Y).

reset_world(Mode, Spawn) :-
    initial_room_contents(Mode, Spawn, Contents),
    findall(Actor-actor(Position, 0), base(Actor, _, Position), Actors),
    empty_equipment(Equipment),
    store_world(world(Actors, Contents, 0, running, meta(hidden, Equipment, Spawn))).

% Moves records From-To pairs for the contents that moved.
shuffle_room_contents(Moves) :-
    with_mutex(relic_rush_world, transaction(shuffle_live_rooms(Moves))).

shuffle_live_rooms(Moves) :-
    live_world(world(Actors, Before, Tick, running, Marker)),
    shuffle_rooms(Actors, Before, After, Moves),
    store_world(world(Actors, After, Tick, running, Marker)).

shuffle_rooms(Actors, Before, After, Moves) :-
    findall(Room,
            ( room(Room, _),
              \+ base(_, Room, _),
              \+ occupied_room(Actors, Room)
            ),
            EligibleRooms),
    shuffle_contents(EligibleRooms, Before, After, Moves).

occupied_room(Actors, Room) :-
    member(_-actor(position(X, Y), _), Actors),
    room_at(X, Y, Room).

apply_round(PlayerAction, AiAction, Events) :-
    with_mutex(relic_rush_world, transaction(apply_live_round(PlayerAction, AiAction, Events))).

apply_live_round(PlayerAction, AiAction, Events) :-
    live_world(World), World = world(_, BeforeContents, _, running, meta(_,_,Opening)),
    match_snapshot(World, Before),
    resolve_round(Before, PlayerAction, AiAction, After, RoundEvents),
    update_ground_relic(Before.treasure, After.treasure, BeforeContents, WithTreasure),
    update_fixtures(After.consumed, After.broken, WithTreasure, Contents),
    ( After.status == running, game_parameter(refresh_interval, Interval),
      0 is After.tick mod Interval ->
        shuffle_rooms(After.actors, Contents, FinalContents, _),
        append(RoundEvents, [refreshed], Events)
    ; FinalContents = Contents, Events = RoundEvents
    ),
    treasure_marker(After.treasure, Marker),
    store_world(world(After.actors, FinalContents, After.tick, After.status,
                      meta(Marker,After.equipment,Opening))).

treasure_marker(ground(_, Visibility), Visibility).
treasure_marker(carried(Actor), carried(Actor)).

store_world(World) :-
    retractall(live_world(_)),
    assertz(live_world(World)).
