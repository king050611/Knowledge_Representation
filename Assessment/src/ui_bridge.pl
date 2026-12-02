:- module(relic_rush_ui_bridge, [serve/0]).

:- use_module(game, [start_match/3, play_turn/4, map_view/1]).
:- use_module(config, [game_parameter/2]).
:- use_module(facilities, [attack_reach/2, gear_details/5]).
:- use_module(round_rules, [relic_pickup_status/6]).
:- use_module(world_map, [within_sight/3]).
:- use_module(library(http/json)).
:- use_module(library(readutil), [read_line_to_string/2]).

% By default the local UI receives the player view. Shared mode combines the
% two filtered views for playtesting; it does not enter the decision pipeline.
serve :-
    set_stream(user_input, encoding(utf8)),
    set_stream(user_output, encoding(utf8)),
    current_prolog_flag(argv, Args),
    ( Args = [Python] -> Backend = command(Python, ['-m',pyperplan]) ; Backend = none ),
    read_requests(Backend, none).

read_requests(Backend, Session) :-
    read_line_to_string(user_input, Line),
    ( Line == end_of_file -> true
    ; catch(receive(Line, Backend, Session, Next, Response), Error,
            exception_reply(Error, Session, Next, Response)),
      json_write_dict(user_output, Response, [width(0)]), nl, flush_output,
      read_requests(Backend, Next)
    ).

receive(Line, Backend, Session, Next, Response) :-
    atom_json_dict(Line, Request, [value_string_as(atom)]),
    ( command(Request, Backend, Session, Next, Response) -> true
    ; Next = Session, Response = _{ok:false, error:'Invalid request or finished match'}
    ).

command(Request, Backend, _, Session, Response) :-
    Request.command == new, !,
    requested_mode(Request, Mode),
    opening_request(Request, Spawn),
    start_match(Backend, Spawn, Session),
    map_view(Map), game_parameter(vision_radius, Radius), game_parameter(max_ticks, Max),
    reply(Session, [], Mode, Reply), Response = Reply.put(_{map:Map, radius:Radius, max_ticks:Max}).
command(Request, _, Session, Next, Response) :-
    Request.command == turn,
    is_dict(Session),
    requested_mode(Request, Mode),
    intent(Request.action, Action),
    play_turn(Action, Session, Next, Events),
    reply(Next, Events, Mode, Response).
command(Request, _, Session, Session, Response) :-
    Request.command == view,
    is_dict(Session),
    requested_mode(Request, Mode),
    reply(Session, [], Mode, Response).

opening_request(Request, seed(Seed)) :-
    get_dict(seed, Request, Seed), !, integer(Seed), \+ get_dict(spawn, Request, _).
opening_request(Request, Spawn) :-
    ( get_dict(spawn, Request, Spawn) -> true ; Spawn = random ).

requested_mode(Request, Mode) :-
    ( get_dict(mode, Request, Requested) -> memberchk(Requested, [player,shared]), Mode = Requested
    ; Mode = player ).

intent(Data, move(X, Y)) :- is_dict(Data), Data.kind == move, !, X = Data.x, Y = Data.y.
intent(Data, direction(Direction)) :- is_dict(Data), Data.kind == direction, !,
    Direction = Data.direction.
intent(Data, use(Potion)) :- is_dict(Data), Data.kind == use, !, Potion = Data.potion.
intent(Action, Action) :- atom(Action).

reply(Session, Events, Mode, Response) :-
    View = Session.view,
    status(View.status, Status, Winner),
    coordinates(View.position, Position), coordinates(View.enemy, Enemy),
    treasure(View.treasure, Treasure),
    dict_create(Types, rooms, View.types),
    maplist(fixture_json, View.fixtures, Fixtures),
    View.gear = gear(Bag, Reach, _),
    gear_details(View.gear, _, Guard, Shield, _),
    game_parameter(refresh_interval, Interval),
    NextRefresh is (View.tick // Interval + 1)*Interval,
    game_parameter(max_ticks, Max),
    ( NextRefresh < Max, View.status == running -> Refresh = NextRefresh ; Refresh = null ),
    action_ranges(View.gear, Ranges),
    findall(Action, visible_action(View, Guard, Action), Available),
    maplist(event_json, Events, Messages),
    Base = _{ok:true, tick:View.tick, status:Status, winner:Winner, mode:Mode,
             position:Position, enemy:Enemy, room:View.room, stun:View.stun,
             enemy_stun:View.enemy_stun, treasure:Treasure, types:Types, fixtures:Fixtures,
             inventory:Bag, reach:Reach, guard:Guard, shield:Shield, next_refresh:Refresh,
             available:Available, stale:View.stale,
             ranges:Ranges, engine:Session.engine, events:Messages},
    visible_packet(Mode, Session, Base, Visible),
    pickup_details(View, Visible, Response).

action_ranges(Gear, _{attack:Attack, pickup:Pickup}) :-
    attack_reach(Gear, Attack), game_parameter(pickup_radius, Pickup).

visible_action(View, Guard, Action) :-
    View.stun =:= 0, View.status == running,
    available_action(View, Guard, Action).

available_action(_, 0, guard).
available_action(View, _, Action) :-
    member(Action-Kind, [inspect-item(unknown),open_chest-chest(closed),teleport-portal(_,active)]),
    game_parameter(interaction_radius, Range),
    once((member(fixture(_,Kind,At), View.fixtures), within_sight(View.position,At,Range))).

pickup_details(View, Packet, Response) :-
    Treasure = Packet.treasure,
    ( Treasure.kind == ground ->
        Treasure.position = [X,Y],
        relic_pickup_status(View.position, View.stun, position(X,Y), Distance, Radius, Status),
        Response = Packet.put(pickup, _{distance:Distance, radius:Radius, status:Status})
    ; Response = Packet ).

visible_packet(player, _, Base, Base).
visible_packet(shared, Session, Base, Response) :-
    Player = Session.view, AI = Session.ai_view,
    coordinates(AI.position, Position),
    dict_create(AiTypes, rooms, AI.types),
    put_dict(Base.types, AiTypes, Types),
    append(Player.stale, AI.stale, Stale0), sort(Stale0, Stale),
    exclude(player_fixture_at(Player.fixtures), AI.fixtures, Other),
    append(Player.fixtures, Other, Unique),
    maplist(fixture_json, Unique, Fixtures),
    ( Player.treasure == unknown -> treasure(AI.treasure, Treasure) ; Treasure = Base.treasure ),
    treasure(AI.treasure, AiTreasure),
    treasure_source(Player.treasure, AI.treasure, Source),
    trace_json(Session.ai_trace, Trace),
    action_ranges(AI.gear, Ranges),
    Details = _{room:AI.room, treasure:AiTreasure, trace:Trace, ranges:Ranges},
    Response = Base.put(_{enemy:Position, enemy_stun:AI.stun, types:Types, stale:Stale,
                          fixtures:Fixtures, treasure:Treasure, treasure_source:Source,
                          ai:Details}).

player_fixture_at(Fixtures, fixture(_, Kind, At)) :-
    functor(Kind, Family, Arity),
    member(fixture(_, Visible, At), Fixtures), functor(Visible, Family, Arity).

treasure_source(unknown, unknown, none) :- !.
treasure_source(unknown, _, ai) :- !.
treasure_source(_, unknown, player) :- !.
treasure_source(_, _, both).

trace_json(none, null) :- !.
trace_json(Trace, Details) :-
    action_json(Trace.action, Action),
    coordinates(Trace.from, From), coordinates(Trace.to, To),
    maplist(event_json, Trace.events, Outcome),
    Details = _{purpose:Trace.purpose, reason:Trace.reason, goal:Trace.room, route:Trace.route,
                replanned:Trace.replanned,
                action:Action, from:From, to:To, events:Outcome}.

action_json(move(At), _{kind:move, target:Target}) :- !, coordinates(At, Target).
action_json(use(Potion), _{kind:use, potion:Potion}) :- !.
action_json(Action, _{kind:Action}).

status(running, running, null).
status(draw, draw, null).
status(won(Actor), won, Actor).

coordinates(none, null).
coordinates(position(X, Y), [X,Y]).

treasure(unknown, _{kind:unknown}).
treasure(carried(Actor), _{kind:carried, owner:Actor}).
treasure(ground(Position, Visibility), _{kind:ground, position:XY, visibility:Visibility}) :-
    coordinates(Position, XY).

fixture_json(fixture(_,item(Type),At), _{kind:potion, potion:Type, position:XY}) :- !, coordinates(At, XY).
fixture_json(fixture(_,barrier(active),At), _{kind:barrier, position:XY, radius:Radius}) :- !,
    coordinates(At, XY), game_parameter(barricade_radius, Radius).
fixture_json(fixture(_,chest(State),At), _{kind:chest, state:State, position:XY}) :- !,
    coordinates(At, XY).
fixture_json(fixture(_,portal(_,State),At), _{kind:portal, state:State, position:XY}) :- !,
    coordinates(At, XY).
fixture_json(fixture(_,_,At), _{kind:unknown, position:XY}) :- coordinates(At, XY).

event_json(Event, Message) :-
    ( known_event_json(Event, Known) -> Message = Known ; Message = _{kind:unknown} ).

known_event_json(guarded(Actor), _{kind:guarded, actor:Actor}).
known_event_json(defended(Actor,Defense), _{kind:defended, actor:Actor, defense:Defense}).
known_event_json(inspected(Actor,Kind), _{kind:inspected, actor:Actor, potion:Kind}).
known_event_json(opened(Actor), _{kind:opened, actor:Actor}).
known_event_json(teleported(Actor), _{kind:teleported, actor:Actor}).
known_event_json(dungeon_event, _{kind:dungeon_event}).
known_event_json(rejected(Actor, Reason), _{kind:rejected, actor:Actor, reason:Reason}).
known_event_json(dropped(Actor), _{kind:dropped, actor:Actor}).
known_event_json(picked(Actor), _{kind:picked, actor:Actor}).
known_event_json(won(Actor), _{kind:won, actor:Actor}).
known_event_json(refreshed, _{kind:refreshed}).
known_event_json(item_taken(Actor,Kind), _{kind:item_taken, actor:Actor, potion:Kind}).
known_event_json(used(Actor,Kind), _{kind:used, actor:Actor, potion:Kind}).
known_event_json(trapped(Actor), _{kind:trapped, actor:Actor}).
known_event_json(breaking(Actor), _{kind:breaking, actor:Actor}).
known_event_json(broke(Actor), _{kind:broke, actor:Actor}).

exception_reply(Error, Session, Session, _{ok:false, error:Message}) :-
    message_to_string(Error, Message).
