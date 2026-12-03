:- module(relic_rush_game, [start/0, start_match/3, play_turn/4, map_view/1]).

:- use_module(world, [initialize_world/0, initialize_world/1, world_snapshot/1, apply_round/3, relic_spawn/4]).
:- use_module(world_map, [room/2, passage/3, base/3, map_profile/1]).
:- use_module(knowledge_base, [observe/5, public_events/2, invalidate_memory/2, forget_portals/2]).
:- use_module(adversary, [new_adversary/1, refresh_adversary/2, adversary_feedback/3,
                         adversary_action/7]).
:- use_module(player, [player_action/3, text_command/2]).
:- use_module(interaction, [interaction_options/2]).
:- use_module(config, [game_parameter/2]).
:- use_module(library(readutil), [read_line_to_string/2]).

% Session-local controller data. Only the world module writes match state.
start_match(Backend, Spawn, Session) :-
    once(prepare_match(Backend, Spawn, Session)).

prepare_match(Backend, Spawn, Session) :-
    ( Spawn == random -> initialize_world ; initialize_world(Spawn) ),
    new_adversary(Bot),
    world_snapshot(State),
    observe(player, State, [], PlayerMemory, View),
    observe(ai, State, [], AiMemory, AiView),
    flag(relic_interaction_session, Id, Id+1),
    Session = session{backend:Backend, bot:Bot, player:PlayerMemory, ai:AiMemory, id:Id,
                      engine:ready, view:View, ai_view:AiView, ai_trace:none, mission:none}.

play_turn(Command, Session, Next, Events) :-
    once(step_match(Command, Session, Next, Events)).

step_match(Command, Session, Next, Events) :-
    Session.view.status == running,
    world_snapshot(Before),
    Before.tick =:= Session.view.tick,
    ( once(player_action(Command, Session.view.position, PlayerAction)) ->
        Feedback = []
    ; PlayerAction = wait, Feedback = [rejected(player, invalid_command)]
    ),
    observe(ai, Before, Session.ai, _, AiObserved),
    AiView = AiObserved.put(mission, Session.mission),
    adversary_action(AiView, Session.backend, Session.bot, Bot0, AiAction, PlannedWith, Intent),
    ( PlannedWith == ready -> Engine = Session.engine ; Engine = PlannedWith ),
    apply_round(PlayerAction, AiAction, AllEvents),
    world_snapshot(After),
    memberchk(ai-actor(AiPosition,_), After.actors),
    public_events(AllEvents, Public),
    append(Feedback, Public, Events),
    ( memberchk(refreshed, AllEvents) ->
        invalidate_memory(Session.player, PreviousPlayer), invalidate_memory(Session.ai, PreviousAi),
        refresh_adversary(Bot0, Bot)
    ; memberchk(dungeon_event(portal_activation), AllEvents) ->
        forget_portals(Session.player, PreviousPlayer), forget_portals(Session.ai, PreviousAi),
        refresh_adversary(Bot0, Bot)
    ; PreviousPlayer = Session.player, PreviousAi = Session.ai,
      adversary_feedback([attempt(AiAction,Intent.room,AiView.position,AiPosition)|AllEvents], Bot0, Bot)
    ),
    observe(player, After, PreviousPlayer, PlayerMemory, View),
    observe(ai, After, PreviousAi, AiMemory, AiAfter),
    next_mission(Session.mission, Intent, AllEvents, AiView, AiAfter, Mission),
    include(ai_event(AiAction), AllEvents, AiEvents),
    private_ai_turn(AiView, AiAction, Private),
    Trace = Intent.put(_{action:AiAction, from:AiView.position, to:AiAfter.position,
                          events:AiEvents, private_intel:Private}),
    Next = Session.put(_{bot:Bot, player:PlayerMemory, ai:AiMemory, engine:Engine,
                          view:View, ai_view:AiAfter, ai_trace:Trace, mission:Mission}).

next_mission(_, _, Events, Before, After, none) :-
    ( Before.room \== After.room
    ; Before.treasure \== After.treasure
    ; memberchk(refreshed, Events)
    ; memberchk(dungeon_event(portal_activation), Events)
    ), !.
next_mission(Previous, Intent, _, _, _, Mission) :-
    ( get_dict(mission, Intent, Selected), Selected \== none -> Mission = Selected
    ; Mission = Previous ).

ai_event(attack, dropped(player)) :- !.
ai_event(_, intel_bought(ai)) :- !, fail.
ai_event(_, Event) :- compound(Event), arg(1, Event, ai).

private_ai_turn(_, buy(intel), true) :- !.
private_ai_turn(View, _, Flag) :-
    ( View.treasure == unknown, View.trade.intel \== none -> Flag = true ; Flag = false ).

map_view(Map) :-
    findall(_{id:Room, bounds:[L,T,R,B], base:Base},
            ( room(Room, bounds(L,T,R,B)),
              ( base(Actor, Room, _) -> Base = Actor ; Base = none )
            ), Rooms),
    findall(_{rooms:[A,B], axis:Axis, fixed:Fixed, low:Low, high:High},
            ( passage(A, B, doorway(Axis, Fixed, Low, High)), A @< B ), Doors),
    findall(Room, relic_spawn(_,Room,_,_), Candidates), list_to_set(Candidates, OpeningRooms),
    map_profile(Profile), length(Rooms, Count),
    Map = map{rooms:Rooms, doors:Doors, profile:Profile, room_count:Count, opening_rooms:OpeningRooms}.

start :-
    ( absolute_file_name(path(pyperplan), Exe, [access(execute), file_errors(fail)]) ->
        Backend = command(Exe, [])
    ; Backend = none ),
    start_match(Backend, dungeon(random), Session),
    commands,
    show(Session.view),
    play_console(Session).

commands :-
    writeln('n/s/east/w | move X Y | interact/e | attack | use stun/reach | wait | look | help | quit'),
    writeln('Other commands: take | take_item | take_coin | open_chest | teleport | gold | shop | buy PRODUCT'),
    game_parameter(attack_radius, Base), game_parameter(boosted_attack_radius, Boosted),
    format('Attack range: ~g (~g with reach potion).~n', [Base, Boosted]).

show(View) :-
    View.gear = gear(Bag,Reach),
    format('Tick ~w  ~w  ~w  treasure=~w  enemy=~w  status=~w~n',
           [View.tick, View.room, View.position, View.treasure, View.enemy, View.status]),
    format('inventory=~w  stun=~w  reach=~w~n', [Bag, View.stun, Reach]).

show_services(View) :-
    format('gold=~w  nearby=~w~n', [View.trade.gold,View.trade.services]),
    forall(member(Offer,View.trade.offers),
           format('~w  price=~w  stock=~w~n', [Offer.product,Offer.price,Offer.stock])),
    ( memberchk(thief,View.trade.services) ->
        game_parameter(price(intel),Price), format('intel  price=~w~n',[Price])
    ; true ),
    ( View.trade.intel = intel(Room,At,Remaining) ->
        format('private intel: ~w ~w  remaining=~w~n',[Room,At,Remaining])
    ; true ).

play_console(Session) :-
    ( Session.view.status \== running -> true
    ; write('> '), flush_output,
      read_line_to_string(user_input, Line),
      ( Line == end_of_file -> true
      ; ( once(text_command(Line, Command)) -> true ; Command = invalid ),
        console_command(Command, Session)
      )
    ).

console_command(quit, _) :- !.
console_command(help, Session) :- !, commands, play_console(Session).
console_command(look, Session) :- !, show(Session.view), play_console(Session).
console_command(gold, Session) :- !, format('gold=~w~n',[Session.view.trade.gold]), play_console(Session).
console_command(shop, Session) :- !, show_services(Session.view), play_console(Session).
console_command(interact, Session) :- !,
    interaction_options(Session.view, Options),
    ( Options = [option(Action,_,_,ready,false,none)] -> console_command(Action, Session)
    ; memberchk(option(_,_,_,ready,_,_), Options) ->
        show_interactions(Options),
        write('Choose a number or press Enter to cancel: '), flush_output,
        read_line_to_string(user_input, Line),
        ( string(Line), number_string(Index, Line), integer(Index), Index > 0,
          nth1(Index, Options, option(Selected,_,_,ready,_,_)) ->
            console_command(Selected, Session)
        ; play_console(Session) )
    ; ( Options == [] -> writeln('No nearby interaction.') ; show_interactions(Options) ),
      play_console(Session) ).
console_command(Command, Session) :-
    play_turn(Command, Session, Next, Events),
    forall(member(Event, Events), writeln(Event)),
    show(Next.view),
    play_console(Next).

show_interactions(Options) :-
    forall(nth1(Index, Options, option(Action,Type,At,Status,_,Offer)),
           ( functor(Action, Name, _),
             format('~w. ~w ~w at ~w [~w]', [Index,Name,Type,At,Status]),
             ( Offer == none -> true ; format(' ~w', [Offer]) ), nl )).
