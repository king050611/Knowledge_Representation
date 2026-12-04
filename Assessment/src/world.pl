:- module(relic_rush_world,
          [ initialize_world/0,
            initialize_world/1,
            initialize_world/2,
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
            apply_round/2,
            current_tick/1,
            game_status/1
          ]).

:- reexport(world_map,
            [ room/2, room_at/3, legal_position/2, connected/2, passage/3,
              base/3, in_base/3
            ]).
:- reexport(room_contents, [relic_spawn/4]).
:- use_module(world_map, [select_map/1, map_profile/1, protected_room/1, place_npcs/1]).
:- use_module(room_contents,
              [ initial_room_contents/3, room_contents_id/3, room_contents_type/3,
                ground_relic/2, shuffle_contents/4, update_ground_relic/4,
                room_fixtures/2, update_fixtures/4
              ]).
:- use_module(config, [game_parameter/2]).
:- use_module(roster, [match_roster/4, roster_ids/2, enemy_lineup/3]).
:- use_module(facilities, [empty_equipment/1, empty_equipment/2]).
:- use_module(round_rules, [resolve_round/4]).
:- use_module(room_events, [room_event/5]).
:- use_module(npc_trade, [initial_trade/1, initial_trade/2, trade_turn/5, locked_room/2]).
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
    live_world(world(_, Contents, _, _, meta(Marker,_,_,_))),
    ( Marker = carried(_) -> State = Marker ; ground_relic(Contents, State) ).

current_tick(Tick) :-
    live_world(world(_, _, Tick, _, _)).

game_status(Status) :-
    live_world(world(_, _, _, Status, _)).

world_snapshot(Snapshot) :-
    live_world(World),
    once(match_snapshot(World, Snapshot)).

match_snapshot(world(Actors, Contents, Tick, Status, meta(Marker,Equipment,Opening,combat(ReadyTicks,ImmuneUntil))), Snapshot) :-
    ( Marker = carried(_) -> Treasure = Marker
    ; ground_relic(Contents, ground(X, Y)), Treasure = ground(position(X, Y), Marker)
    ),
    findall(Room-Type, room_contents_type(Contents, Room, Type), Types),
    room_fixtures(Contents, Fixtures),
    Base = state{actors:Actors, tick:Tick, status:Status, treasure:Treasure,
                 types:Types, equipment:Equipment, fixtures:Fixtures,
                 attack_ready_ticks:ReadyTicks, stun_immune_until:ImmuneUntil},
    opening_fields(Opening, Base, Snapshot).

initialize_world :-
    initialize_world(classic(random)).

initialize_world(dungeon(Spawn)) :- !, initialize_on(dungeon, Spawn).
initialize_world(classic(Spawn)) :- !, initialize_on(classic, Spawn).
initialize_world(Spawn) :- initialize_on(classic, Spawn).

initialize_world(Opening, match(Mode, Partner)) :-
    initialize_world(Opening, match(Mode, Partner, auto)).
initialize_world(Opening, match(Mode, Partner, Lineup)) :-
    Opening =.. [Profile,Spawn], memberchk(Profile,[classic,dungeon]),
    ground(Spawn-Mode-Partner-Lineup),
    match_roster(Mode, Partner, Spawn, Default), enemy_lineup(Lineup,Default,Roster),
    with_mutex(relic_rush_world,
               transaction((select_map(Profile), opening(Spawn), configure_roster(Roster)))).

configure_roster(Roster) :-
    live_world(world(_, Contents, 0, running, meta(Marker,_,Opening,_))),
    maplist(spawn_actor(Roster), Roster, Actors),
    roster_ids(Roster, Ids), empty_equipment(Ids, Equipment),
    ( Opening = with_trade(Random,_) ->
        initial_trade(Ids, Trade), Prepared = with_trade(Random,Trade)
    ; Prepared = Opening ),
    store_world(world(Actors, Contents, 0, running, meta(Marker,Equipment,with_roster(Roster,Prepared),combat([],[])))).

spawn_actor(Roster, Actor-role(Side,_,_), Actor-actor(position(X,Y),0)) :-
    once(base(Side, _, position(X,Center))),
    append(Preceding, [Actor-_|_], Roster),
    findall(Member, member(Member-role(Side,_,_), Preceding), Teammates),
    length(Teammates, Index), Y is Center+4*Index.

opening_fields(with_roster(Roster,Inner), Base, Snapshot) :- !,
    opening_fields(Inner, Base.put(roster,Roster), Snapshot).
opening_fields(with_trade(_,Trade), Base, Snapshot) :- !, Snapshot = Base.put(trade,Trade).
opening_fields(_, Base, Base).

initialize_on(Profile, Spawn) :-
    ground(Spawn),
    with_mutex(relic_rush_world, transaction((select_map(Profile), opening(Spawn)))).

opening(random) :- !, randomize_world.
opening(seed(Seed)) :- !, integer(Seed), seeded_opening(Seed).
opening(Spawn) :- once(fixed_spawn(Spawn, Position)), reset_world(fixed, Position).

randomize_world :-
    findall(position(X, Y), relic_spawn(_, _, X, Y), Candidates),
    ( live_world(world(_,_,_,_,meta(_,_,Opening,_))), opening_spawn(Opening, Previous),
      selectchk(Previous,Candidates,Alternatives) ->
        Pool = Alternatives
    ; Pool = Candidates ),
    random_member(Spawn, Pool),
    reset_world(random, Spawn).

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
    ( Mode == fixed -> Opening = fixed(Spawn) ; Opening = Spawn ),
    reset_world(Mode, Spawn, Opening).

reset_world(Mode, Spawn, Opening0) :-
    opening_services(Opening0, Prepared),
    initial_room_contents(Mode, Spawn, Contents),
    findall(Actor-actor(Position, 0), base(Actor, _, Position), Actors),
    empty_equipment(Equipment),
    next_opening(Prepared, Opening),
    store_world(world(Actors, Contents, 0, running, meta(hidden, Equipment, Opening, combat([],[])))).

opening_services(Opening, with_trade(Opening, Trade)) :-
    map_profile(dungeon), !,
    findall(Room, relic_spawn(_, Room, _, _), RelicRooms),
    place_npcs(RelicRooms),
    initial_trade(Trade).
opening_services(Opening, Opening).

seeded_opening(Seed) :-
    getrand(Previous),
    setup_call_cleanup(set_random(seed(Seed)),
        ( findall(position(X,Y), relic_spawn(_,_,X,Y), Candidates),
          random_member(Spawn, Candidates),
          reset_world(random, Spawn, seeded(Spawn, initial)) ),
        setrand(Previous)).

opening_spawn(seeded(Spawn,_), Spawn) :- !.
opening_spawn(fixed(Spawn), Spawn) :- !.
opening_spawn(with_roster(_,Opening), Spawn) :- !, opening_spawn(Opening, Spawn).
opening_spawn(with_trade(Opening,_), Spawn) :- !, opening_spawn(Opening, Spawn).
opening_spawn(Spawn, Spawn).

next_opening(seeded(Spawn,_), seeded(Spawn,Random)) :- !, getrand(Random).
next_opening(with_roster(Roster,Inner), with_roster(Roster,Updated)) :- !, next_opening(Inner, Updated).
next_opening(with_trade(Opening,Trade), with_trade(Updated,Trade)) :- !, next_opening(Opening, Updated).
next_opening(Opening, Opening).

:- meta_predicate with_opening_random(+, 0).
with_opening_random(seeded(_,Random), Goal) :- !,
    getrand(Previous),
    setup_call_cleanup(setrand(Random), Goal, setrand(Previous)).
with_opening_random(with_roster(_,Opening), Goal) :- !, with_opening_random(Opening, Goal).
with_opening_random(with_trade(Opening,_), Goal) :- !, with_opening_random(Opening, Goal).
with_opening_random(_, Goal) :- call(Goal).

% Moves records From-To pairs for the contents that moved.
shuffle_room_contents(Moves) :-
    with_mutex(relic_rush_world, transaction(shuffle_live_rooms(Moves))).

shuffle_live_rooms(Moves) :-
    live_world(world(Actors, Before, Tick, running, meta(Marker,Equipment,Opening,Combat))),
    with_opening_random(Opening, shuffle_current(Actors, Before, Tick, Marker, Equipment, Opening,
                                                 Combat, Moves)).

shuffle_current(Actors, Before, Tick, Marker, Equipment, Opening, Combat, Moves) :-
    shuffle_rooms(Actors, Opening, Before, After, Moves),
    next_opening(Opening, Updated),
    store_world(world(Actors, After, Tick, running, meta(Marker,Equipment,Updated,Combat))).

shuffle_rooms(Actors, Opening, Before, After, Moves) :-
    eligible_rooms(Actors, Opening, EligibleRooms),
    shuffle_contents(EligibleRooms, Before, After, Moves).

eligible_rooms(Actors, Opening, EligibleRooms) :-
    findall(Room,
            ( room(Room, _),
              \+ protected_room(Room),
              \+ opening_locked_room(Opening,Room),
              \+ occupied_room(Actors, Room)
            ),
            EligibleRooms).

opening_locked_room(with_roster(_,Inner), Room) :- opening_locked_room(Inner, Room).
opening_locked_room(with_trade(_,Trade), Room) :- locked_room(Trade, Room).

occupied_room(Actors, Room) :-
    member(_-actor(position(X, Y), _), Actors),
    room_at(X, Y, Room).

apply_round(PlayerAction, AiAction, Events) :-
    apply_round([player-PlayerAction,ai-AiAction], Events).

apply_round(Actions, Events) :-
    with_mutex(relic_rush_world, transaction(apply_live_round(Actions, Events))).

apply_live_round(Actions, Events) :-
    live_world(World), World = world(_, BeforeContents, _, running, meta(_,_,Opening,_)),
    with_opening_random(Opening, apply_current_round(World, BeforeContents, Opening,
                        Actions, Events)).

apply_current_round(World, BeforeContents, Opening, Actions, Events) :-
    match_snapshot(World, Before),
    resolve_round(Before, Actions, Resolved, LocalEvents),
    trade_turn(Before, Actions, Resolved, After, TradeEvents),
    append(LocalEvents, TradeEvents, RoundEvents),
    update_opening_trade(Opening, After, CurrentOpening),
    update_ground_relic(Before.treasure, After.treasure, BeforeContents, WithTreasure),
    update_fixtures(After.consumed, After.opened, WithTreasure, Contents),
    ( After.status == running, game_parameter(refresh_interval, Interval),
      0 is After.tick mod Interval ->
        shuffle_rooms(After.actors, CurrentOpening, Contents, Refreshed, _),
        append(RoundEvents, [refreshed], RefreshEvents)
    ; Refreshed = Contents, RefreshEvents = RoundEvents
    ),
    apply_room_event(CurrentOpening, After, Refreshed, FinalContents, RefreshEvents, Events),
    treasure_marker(After.treasure, Marker),
    next_opening(CurrentOpening, Updated),
    Combat = combat(After.attack_ready_ticks,After.stun_immune_until),
    store_world(world(After.actors, FinalContents, After.tick, After.status,
                      meta(Marker,After.equipment,Updated,Combat))).

update_opening_trade(with_roster(Roster,Inner), After, with_roster(Roster,Next)) :- !,
    update_opening_trade(Inner, After, Next).
update_opening_trade(with_trade(Random,_), After, with_trade(Random,After.trade)) :- !.
update_opening_trade(Opening, _, Opening).

apply_room_event(Opening, After, Before, Contents, Events0, Events) :-
    ( After.status == running, \+ fixed_opening(Opening) ->
        eligible_rooms(After.actors, Opening, Eligible),
        room_event(After.tick, Eligible, Before, Contents, Event),
        ( Event == none -> Events = Events0 ; append(Events0, [dungeon_event(Event)], Events) )
    ; Contents = Before, Events = Events0 ).

fixed_opening(fixed(_)).
fixed_opening(with_roster(_,Opening)) :- fixed_opening(Opening).
fixed_opening(with_trade(Opening,_)) :- fixed_opening(Opening).

treasure_marker(ground(_, Visibility), Visibility).
treasure_marker(carried(Actor), carried(Actor)).

store_world(World) :-
    retractall(live_world(_)),
    assertz(live_world(World)).
