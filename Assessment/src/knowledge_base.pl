:- module(relic_rush_knowledge, [observe/5, public_events/2]).

:- use_module(config, [game_parameter/2]).
:- use_module(world_map, [room_at/3, within_sight/3]).

observe(Actor, State, Previous, Memory, View) :-
    memberchk(Actor-actor(Position, Stun), State.actors),
    Position = position(X, Y),
    once(room_at(X, Y, Room)),
    memberchk(Room-RealType, State.types),
    visible_room_type(RealType, Type),
    remember(Room, Type, Previous, Memory),
    opponent(Actor, Rival),
    memberchk(Rival-actor(RivalPosition, RivalStun), State.actors),
    game_parameter(vision_radius, Radius),
    ( State.treasure == carried(Rival) -> Enemy = RivalPosition
    ; visible_from(Room, Position, RivalPosition, Radius) -> Enemy = RivalPosition
    ; Enemy = none
    ),
    ( Enemy == none -> EnemyStun = 0 ; EnemyStun = RivalStun ),
    visible_relic(State.treasure, Room, Position, Radius, Treasure),
    findall(Fixture,
            ( member(Source,State.fixtures), visible_fixture(Room,Position,Radius,Source,Fixture) ),
            Fixtures),
    memberchk(Actor-Gear, State.equipment),
    View = view{actor:Actor, position:Position, stun:Stun, room:Room, enemy:Enemy,
                enemy_stun:EnemyStun, treasure:Treasure, types:Memory, fixtures:Fixtures,
                gear:Gear, tick:State.tick, status:State.status}.

visible_room_type(trap, item) :- !.
visible_room_type(Type, Type).

visible_fixture(Room, From, Radius, fixture(_,item(_),At), fixture(unknown,item(unknown),At)) :-
    visible_from(Room, From, At, Radius).
visible_fixture(Room, From, Radius, fixture(_,barrier(active),At), fixture(unknown,barrier(active),At)) :-
    game_parameter(barricade_radius, Size), Range is Radius+Size,
    visible_from(Room, From, At, Range).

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

public_events(Events, Public) :- exclude(private_event, Events, Public).
private_event(rejected(ai, _)).
private_event(item_taken(ai, _)).
private_event(used(ai, reach)).
private_event(trapped(ai)).
private_event(breaking(ai)).
private_event(broke(ai)).
