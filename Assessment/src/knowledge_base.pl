:- module(relic_rush_knowledge, [observe/5, public_events/2, invalidate_memory/2, forget_portals/2]).

:- use_module(config, [game_parameter/2]).
:- use_module(world_map, [room_at/3, within_sight/3]).
:- use_module(facilities, [gear_details/5]).

observe(Actor, State, Previous, Memory, View) :-
    memberchk(Actor-actor(Position, Stun), State.actors),
    Position = position(X, Y),
    once(room_at(X, Y, Room)),
    memberchk(Room-RealType, State.types),
    visible_room_type(RealType, Type),
    previous_memory(Previous, OldTypes, OldPortals, OldStale),
    remember(Room, Type, OldTypes, Types),
    delete(OldStale, Room, Stale),
    opponent(Actor, Rival),
    memberchk(Rival-actor(RivalPosition, RivalStun), State.actors),
    game_parameter(vision_radius, Radius),
    ( State.treasure == carried(Rival) -> Enemy = RivalPosition
    ; visible_from(Room, Position, RivalPosition, Radius) -> Enemy = RivalPosition
    ; Enemy = none
    ),
    ( Enemy == none -> EnemyStun = 0 ; EnemyStun = RivalStun ),
    visible_relic(State.treasure, Room, Position, Radius, Treasure),
    memberchk(Actor-Gear, State.equipment),
    gear_details(Gear, _, _, _, Known),
    findall(Fixture,
            ( member(Source,State.fixtures), visible_fixture(Room,Position,Radius,Known,Source,Fixture) ),
            Fixtures),
    foldl(remember_portal, Fixtures, OldPortals, Portals),
    Memory = memory(Types,Portals,Stale),
    View = view{actor:Actor, position:Position, stun:Stun, room:Room, enemy:Enemy,
                enemy_stun:EnemyStun, treasure:Treasure, types:Types, fixtures:Fixtures,
                portals:Portals, stale:Stale,
                gear:Gear, tick:State.tick, status:State.status}.

visible_room_type(trap, item) :- !.
visible_room_type(Type, Type).

visible_fixture(Room, From, Radius, Known, fixture(Id,item(Kind),At), fixture(unknown,item(Type),At)) :-
    visible_from(Room, From, At, Radius),
    ( memberchk(Id, Known) -> Type = Kind ; Type = unknown ).
visible_fixture(Room, From, Radius, _, fixture(_,barrier(active),At), fixture(unknown,barrier(active),At)) :-
    game_parameter(barricade_radius, Size), Range is Radius+Size,
    visible_from(Room, From, At, Range).
visible_fixture(Room, From, Radius, _, fixture(_,chest(State,_),At), fixture(unknown,chest(State),At)) :-
    visible_from(Room, From, At, Radius).
visible_fixture(Room, From, Radius, _, fixture(Id,portal(Pair,State),At),
                fixture(Id,portal(Pair,State),At)) :-
    visible_from(Room, From, At, Radius).

previous_memory(memory(Types,Portals,Stale), Types, Portals, Stale) :- !.
previous_memory(Types, Types, [], []).

invalidate_memory(memory(Types,_,Stale), memory([],[],Updated)) :-
    findall(Room, member(Room-_, Types), Observed),
    append(Observed, Stale, Seen), sort(Seen, Updated).

forget_portals(memory(Types,_,Stale), memory(Types,[],Stale)).

remember_portal(fixture(Id,portal(Pair,State),At), Before, After) :- !,
    ( selectchk(portal_seen(Id,_,_,_), Before, Rest) -> true ; Rest = Before ),
    After = [portal_seen(Id,Pair,State,At)|Rest].
remember_portal(_, Memory, Memory).

% A room is revealed on entry. At a doorway, nearby objects can still be
% seen through the opening under the local line-of-sight rule.
visible_from(Room, From, To, Radius) :-
    To = position(X,Y),
    ( room_at(X,Y,Room) -> true ; within_sight(From,To,Radius) ).

remember(Room, Type, Before, [Room-Type|Other]) :-
    ( selectchk(Room-_, Before, Other) -> true ; Other = Before ).

visible_relic(carried(Owner), _, _, _, carried(Owner)).
visible_relic(ground(To, public), _, _, _, ground(To, public)).
visible_relic(ground(To, hidden), Room, From, Radius, Visible) :-
    ( visible_from(Room, From, To, Radius) -> Visible = ground(To, seen) ; Visible = unknown ).

opponent(player, ai).
opponent(ai, player).

public_events(Events, Public) :-
    exclude(private_event, Events, Visible),
    maplist(public_event, Visible, Public).

public_event(dungeon_event(_), dungeon_event) :- !.
public_event(Event, Event).
private_event(rejected(ai, _)).
private_event(item_taken(ai, _)).
private_event(used(ai, reach)).
private_event(trapped(ai)).
private_event(breaking(ai)).
private_event(broke(ai)).
private_event(inspected(ai, _)).
private_event(guarded(ai)).
private_event(opened(ai)).
private_event(teleported(ai)).
private_event(used(ai, shield)).
private_event(used(ai, detection)).
