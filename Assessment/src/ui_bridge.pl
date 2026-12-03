:- module(relic_rush_ui_bridge, [serve/0]).

:- use_module(game, [start_match/3, play_turn/4, map_view/1]).
:- use_module(config, [game_parameter/2]).
:- use_module(facilities, [attack_reach/2]).
:- use_module(interaction, [interaction_options/2]).
:- use_module(round_rules, [relic_pickup_status/6]).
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
    ; request_json(Line, Backend, Session, Next, Json),
      writeln(Json), flush_output,
      read_requests(Backend, Next)
    ).

request_json(Line, Backend, Session, Next, Json) :-
    ( catch(transaction((receive(Line, Backend, Session, Next, Response),
                          atom_json_dict(Json, Response, [width(0)]))),
             Error, (exception_reply(Error, Session, Next, Failure),
                     atom_json_dict(Json, Failure, [width(0)]))) -> true
    ; Next = Session, atom_json_dict(Json, _{ok:false, error:'Invalid response'}, [width(0)]) ).

receive(Line, Backend, Session, Next, Response) :-
    atom_json_dict(Line, Request, [value_string_as(atom)]),
    ( command(Request, Backend, Session, Next, Response) -> true
    ; Next = Session, Response = _{ok:false, error:'Invalid request or finished match'}
    ).

command(Request, Backend, _, Session, Response) :-
    Request.command == new, !,
    requested_mode(Request, Mode),
    opening_request(Request, Spawn),
    ( get_dict(profile, Request, Profile) -> memberchk(Profile, [classic,dungeon]) ; Profile = dungeon ),
    Opening =.. [Profile,Spawn],
    start_match(Backend, Opening, Session),
    map_view(Map), game_parameter(vision_radius, Radius), game_parameter(max_ticks, Max),
    reply(Session, [], Mode, Reply), Response = Reply.put(_{map:Map, radius:Radius, max_ticks:Max}).
command(Request, _, Session, Next, Response) :-
    Request.command == turn,
    is_dict(Session),
    requested_mode(Request, Mode),
    dispatch_turn(Request.action, Session, Next, Events),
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

dispatch_turn(Data, Session, Next, Events) :-
    is_dict(Data), get_dict(kind, Data, interact), !,
    ( Session.view.status == running,
      get_dict(session, Data, Id), Id == Session.id,
      get_dict(tick, Data, Tick), Tick == Session.view.tick,
      get_dict(id, Data, Index), integer(Index), Index > 0,
      interaction_options(Session.view, Options),
      nth1(Index, Options, option(Action,_,_,ready,_,_)) -> play_turn(Action, Session, Next, Events)
    ; Next = Session, Events = [rejected(player,stale_interaction)] ).
dispatch_turn(Data, Session, Next, Events) :-
    intent(Data, Action), play_turn(Action, Session, Next, Events).

intent(Data, move(X, Y)) :- is_dict(Data), Data.kind == move, !, X = Data.x, Y = Data.y.
intent(Data, direction(Direction)) :- is_dict(Data), Data.kind == direction, !,
    Direction = Data.direction.
intent(Data, use(Potion)) :- is_dict(Data), Data.kind == use, !, Potion = Data.potion.
intent(Data, buy(Product)) :- is_dict(Data), Data.kind == buy, !, Product = Data.product.
intent(Action, Action) :- atom(Action).

reply(Session, Events, Mode, Response) :-
    View = Session.view,
    status(View.status, Status, Winner),
    coordinates(View.position, Position), coordinates(View.enemy, Enemy),
    treasure(View.treasure, Treasure),
    dict_create(Types, rooms, View.types),
    View.gear = gear(Bag, Reach, _),
    game_parameter(refresh_interval, Interval),
    NextRefresh is (View.tick // Interval + 1)*Interval,
    game_parameter(max_ticks, Max), game_parameter(inventory_capacity, Capacity),
    ( NextRefresh < Max, View.status == running -> Refresh = NextRefresh ; Refresh = null ),
    action_ranges(View.gear, Ranges),
    interaction_options(View, Options),
    findall(Json, (nth1(Index, Options, Option), interaction_json(Index, Option, Json)), Interactions),
    findall(Action, available_action(Options, Action), Available),
    trade_packet(View, Trade),
    maplist(event_json, Events, Messages),
    Base = _{ok:true, tick:View.tick, status:Status, winner:Winner, mode:Mode,
             position:Position, enemy:Enemy, room:View.room, stun:View.stun,
             enemy_stun:View.enemy_stun, treasure:Treasure, types:Types,
             inventory:Bag, inventory_capacity:Capacity, reach:Reach,
             next_refresh:Refresh, attack:View.attack,
             available:Available, stale:View.stale, trade:Trade,
             interactions:Interactions, interaction_session:Session.id,
             ranges:Ranges, engine:Session.engine, events:Messages},
    visible_packet(Mode, Session, Base, Visible),
    pickup_details(View, Visible, Response).

action_ranges(Gear, _{attack:Attack, pickup:Pickup, attack_base:Base, attack_max:Boosted}) :-
    attack_reach(Gear, Attack), game_parameter(pickup_radius, Pickup),
    game_parameter(attack_radius, Base), game_parameter(boosted_attack_radius, Boosted).

interaction_json(Index, option(Action,Type,At,Status,Confirm,Offer), Packet) :-
    functor(Action, Name, _), coordinates(At, Position),
    ( Offer == none -> Details = null ; Details = Offer ),
    Packet = _{id:Index,action:Name,type:Type,position:Position,status:Status,confirm:Confirm,offer:Details}.

available_action(Options, Name) :-
    member(Name, [take_coin,take_item,open_chest,teleport]),
    once((member(option(Action,_,_,ready,_,_), Options), functor(Action, Name, _))).

pickup_details(View, Packet, Response) :-
    Treasure = Packet.treasure,
    ( Treasure.kind == ground ->
        Treasure.position = [X,Y],
        relic_pickup_status(View.position, View.stun, position(X,Y), Distance, Radius, Status),
        Response = Packet.put(pickup, _{distance:Distance, radius:Radius, status:Status})
    ; Response = Packet ).

visible_packet(player, Session, Base, Response) :-
    maplist(fixture_json, Session.view.fixtures, Fixtures),
    Response = Base.put(fixtures, Fixtures).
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
    get_dict(private_intel, Trace, true), !,
    coordinates(Trace.from,From), coordinates(Trace.to,To),
    Details = _{purpose:private, reason:private, goal:null, route:[], replanned:false,
                action:_{kind:private}, from:From, to:To, events:[]}.
trace_json(Trace, Details) :-
    action_json(Trace.action, Action),
    coordinates(Trace.from, From), coordinates(Trace.to, To),
    maplist(event_json, Trace.events, Outcome),
    Details = _{purpose:Trace.purpose, reason:Trace.reason, goal:Trace.room, route:Trace.route,
                replanned:Trace.replanned,
                action:Action, from:From, to:To, events:Outcome}.

action_json(move(At), _{kind:move, target:Target}) :- !, coordinates(At, Target).
action_json(use(Potion), _{kind:use, potion:Potion}) :- !.
action_json(buy(Product), _{kind:buy, product:Product}) :- !.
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

fixture_json(fixture(_,Kind,At), Json) :-
    coordinates(At, XY), fixture_fields(Kind, Fields), Json = Fields.put(position, XY).

fixture_fields(item(Type), _{kind:potion, potion:Type}) :- !.
fixture_fields(barrier(active), _{kind:barrier, radius:Radius}) :- !, game_parameter(barricade_radius, Radius).
fixture_fields(chest(State), _{kind:chest, state:State}) :- !.
fixture_fields(portal(_,State), _{kind:portal, state:State}) :- !.
fixture_fields(coin, _{kind:coin}) :- !.
fixture_fields(_, _{kind:unknown}).

event_json(Event, Message) :-
    ( known_event_json(Event, Known) -> Message = Known ; Message = _{kind:unknown} ).

known_event_json(Kind, _{kind:Kind}) :- memberchk(Kind, [dungeon_event,refreshed]).
known_event_json(Event, _{kind:Kind, actor:Actor}) :-
    compound(Event), compound_name_arguments(Event, Kind, [Actor]),
    memberchk(Kind, [opened,teleported,dropped,picked,won,trapped,breaking,broke]).
known_event_json(rejected(Actor, Reason), _{kind:rejected, actor:Actor, reason:Reason}).
known_event_json(coin_taken(Actor,Amount), _{kind:coin_taken, actor:Actor, amount:Amount}).
known_event_json(bought(Actor,Product), _{kind:bought, actor:Actor, product:Product}).
known_event_json(intel_bought(Actor), _{kind:intel_bought, actor:Actor}).
known_event_json(Event, _{kind:Kind, actor:Actor, potion:Potion}) :-
    compound(Event), compound_name_arguments(Event, Kind, [Actor,Potion]),
    memberchk(Kind, [item_taken,used]).

trade_packet(View, Packet) :-
    Trade = View.trade,
    findall(_{kind:Kind,room:Room,position:Position},
            ( member(service(Kind,Room,At),View.services), coordinates(At,Position) ), NPCs),
    ( Trade.intel = intel(Room,At,Remaining) ->
        coordinates(At, Position), Intel = _{room:Room,position:Position,remaining:Remaining}
    ; Intel = null ),
    game_parameter(price(intel), Price),
    Packet = Trade.put(_{npcs:NPCs,intel:Intel,intel_price:Price}).

exception_reply(Error, Session, Session, _{ok:false, error:Message}) :-
    message_to_string(Error, Message).
