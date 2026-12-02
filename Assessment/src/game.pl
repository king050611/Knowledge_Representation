:- module(relic_rush_game, [start/0, start_match/3, play_turn/4, map_view/1]).

:- use_module(world, [initialize_world/0, initialize_world/1, world_snapshot/1, apply_round/3]).
:- use_module(world_map, [room/2, passage/3, base/3]).
:- use_module(knowledge_base, [observe/5, public_events/2, invalidate_memory/2, forget_portals/2]).
:- use_module(adversary, [new_adversary/1, refresh_adversary/2, adversary_feedback/3,
                         adversary_action/7]).
:- use_module(player, [player_action/3, text_command/2]).
:- use_module(facilities, [gear_details/5]).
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
    Session = session{backend:Backend, bot:Bot, player:PlayerMemory, ai:AiMemory,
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
    Trace = Intent.put(_{action:AiAction, from:AiView.position, to:AiAfter.position,
                          events:AiEvents}),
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
ai_event(attack, defended(player,_)) :- !.
ai_event(_, Event) :- compound(Event), arg(1, Event, ai).

map_view(Map) :-
    findall(_{id:Room, bounds:[L,T,R,B], base:Base},
            ( room(Room, bounds(L,T,R,B)),
              ( base(Actor, Room, _) -> Base = Actor ; Base = none )
            ), Rooms),
    findall(_{axis:Axis, fixed:Fixed, low:Low, high:High},
            ( passage(A, B, doorway(Axis, Fixed, Low, High)), A @< B ), Doors),
    Map = map{rooms:Rooms, doors:Doors}.

start :-
    ( absolute_file_name(path(pyperplan), Exe, [access(execute), file_errors(fail)]) ->
        Backend = command(Exe, [])
    ; Backend = none ),
    start_match(Backend, random, Session),
    commands,
    show(Session.view),
    play_console(Session).

commands :-
    writeln('n/s/e/w | move X Y | take | attack | take_item | use stun/reach/shield/detection | break | guard | inspect | open_chest | teleport | wait | look | help | quit').

show(View) :-
    View.gear = gear(Bag,Reach,_),
    gear_details(View.gear, _, Guard, Shield, _),
    format('Tick ~w  ~w  ~w  treasure=~w  enemy=~w  status=~w~n',
           [View.tick, View.room, View.position, View.treasure, View.enemy, View.status]),
    format('inventory=~w  stun=~w  reach=~w  guard=~w  shield=~w~n',
           [Bag, View.stun, Reach, Guard, Shield]).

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
console_command(Command, Session) :-
    play_turn(Command, Session, Next, Events),
    forall(member(Event, Events), writeln(Event)),
    show(Next.view),
    play_console(Next).
