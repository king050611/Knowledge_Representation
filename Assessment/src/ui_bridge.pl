:- module(relic_rush_ui_bridge, [serve/0]).

:- use_module(game, [start_match/3, play_turn/4, map_view/1]).
:- use_module(config, [game_parameter/2]).
:- use_module(library(http/json)).
:- use_module(library(readutil), [read_line_to_string/2]).

% One local session over stdin/stdout. The UI only receives the player's view.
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
    ( get_dict(spawn, Request, Spawn) -> true ; Spawn = random ),
    start_match(Backend, Spawn, Session),
    map_view(Map), game_parameter(vision_radius, Radius), game_parameter(max_ticks, Max),
    reply(Session, [], Reply), Response = Reply.put(_{map:Map, radius:Radius, max_ticks:Max}).
command(Request, _, Session, Next, Response) :-
    Request.command == turn,
    is_dict(Session),
    intent(Request.action, Action),
    play_turn(Action, Session, Next, Events),
    reply(Next, Events, Response).

intent(Data, move(X, Y)) :- is_dict(Data), Data.kind == move, !, X = Data.x, Y = Data.y.
intent(Data, direction(Direction)) :- is_dict(Data), Data.kind == direction, !,
    Direction = Data.direction.
intent(Data, use(Potion)) :- is_dict(Data), Data.kind == use, !, Potion = Data.potion.
intent(Action, Action) :- atom(Action).

reply(Session, Events, Response) :-
    View = Session.view,
    status(View.status, Status, Winner),
    coordinates(View.position, Position), coordinates(View.enemy, Enemy),
    treasure(View.treasure, Treasure),
    dict_create(Types, rooms, View.types),
    maplist(fixture_json, View.fixtures, Fixtures),
    View.gear = gear(Bag, Slow, Reach, _),
    maplist(event_json, Events, Messages),
    Response = _{ok:true, tick:View.tick, status:Status, winner:Winner,
                 position:Position, enemy:Enemy, room:View.room, stun:View.stun,
                 enemy_stun:View.enemy_stun, treasure:Treasure, types:Types, fixtures:Fixtures,
                 inventory:Bag, slow:Slow, reach:Reach, engine:Session.engine, events:Messages}.

status(running, running, null).
status(draw, draw, null).
status(won(Actor), won, Actor).

coordinates(none, null).
coordinates(position(X, Y), [X,Y]).

treasure(unknown, _{kind:unknown}).
treasure(carried(Actor), _{kind:carried, owner:Actor}).
treasure(ground(Position, Visibility), _{kind:ground, position:XY, visibility:Visibility}) :-
    coordinates(Position, XY).

fixture_json(fixture(_,item(_),At), _{kind:potion, position:XY}) :- coordinates(At, XY).
fixture_json(fixture(_,barrier(active),At), _{kind:barrier, position:XY, radius:Radius}) :-
    coordinates(At, XY), game_parameter(barricade_radius, Radius).

event_json(rejected(Actor, Reason), _{kind:rejected, actor:Actor, reason:Reason}).
event_json(dropped(Actor), _{kind:dropped, actor:Actor}).
event_json(picked(Actor), _{kind:picked, actor:Actor}).
event_json(won(Actor), _{kind:won, actor:Actor}).
event_json(refreshed, _{kind:refreshed}).
event_json(item_taken(Actor,Kind), _{kind:item_taken, actor:Actor, potion:Kind}).
event_json(used(Actor,Kind), _{kind:used, actor:Actor, potion:Kind}).
event_json(trapped(Actor), _{kind:trapped, actor:Actor}).
event_json(breaking(Actor), _{kind:breaking, actor:Actor}).
event_json(broke(Actor), _{kind:broke, actor:Actor}).

exception_reply(Error, Session, Session, _{ok:false, error:Message}) :-
    message_to_string(Error, Message).
