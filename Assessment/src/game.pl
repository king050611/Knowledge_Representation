:- module(relic_rush_game, [start/0, start/2, start_match/3, start_match/4, play_turn/4, map_view/1, player_view/2]).

:- use_module(world, [initialize_world/0, initialize_world/1, initialize_world/2, world_snapshot/1, apply_round/2, relic_spawn/4]).
:- use_module(world_map, [room/2, passage/3, base/3, map_profile/1]).
:- use_module(knowledge_base, [observe/5, public_events/2, invalidate_memory/2, forget_portals/2]).
:- use_module(adversary, [new_adversary/1, refresh_adversary/2, adversary_feedback/4,
                         adversary_action/7, planned_step/5]).
:- use_module(strategies, [team_schedule/3]).
:- use_module(player, [player_action/3, text_command/2]).
:- use_module(interaction, [interaction_options/2]).
:- use_module(config, [game_parameter/2]).
:- use_module(library(readutil), [read_line_to_string/2]).

% Session-local controller data. Only the world module writes match state.
start_match(Backend, Spawn, Session) :-
    once(prepare_match(Backend, Spawn, Session)).

prepare_match(Backend, Spawn, Session) :-
    ( Spawn == random -> initialize_world ; initialize_world(Spawn) ),
    create_session(Backend, classic, true, Session).

start_match(Backend, Opening, options(Mode, Partner, Coordination), Session) :-
    start_match(Backend,Opening,options(Mode,Partner,Coordination,auto),Session).
start_match(Backend, Opening, options(Mode, Partner, Coordination, Lineup), Session) :-
    once((initialize_world(Opening,match(Mode,Partner,Lineup)),
          create_session(Backend, Mode, Coordination, Session))).

create_session(Backend, Mode, Coordination, Session) :-
    world_snapshot(State),
    observe(player, State, [], PlayerMemory, View),
    ( get_dict(roster,State,Roster) -> true ; Roster = [ai-role(ai,computer,classic)] ),
    findall(Id-Brain,
            ( member(Id-role(_,computer,Strategy), Roster), start_brain(State,Id,Strategy,Brain) ), Brains),
    memberchk(ai-Primary, Brains),
    flag(relic_interaction_session, Id, Id+1),
    Session = session{backend:Backend, match_mode:Mode, coordination:Coordination,
                      player:PlayerMemory, id:Id, engine:ready, view:View,
                      ai_view:Primary.view, ai_trace:none, brains:Brains,
                      team_plan:none, team_planner:none, team_plans_started:0, decision_seconds:0}.

start_brain(State, Id, Strategy, Brain) :-
    new_adversary(Bot),
    observe(Id, State, [], Memory, View),
    Brain = brain{strategy:Strategy, memory:Memory, bot:Bot, mission:none,
                  view:View, trace:none, last_enemy:none, known_traps:[]}.

play_turn(Command, Session, Next, Events) :-
    once(step_match(Command, Session, Next, Events)).

step_match(Command, Session, Next, Events) :-
    Session.view.status == running,
    world_snapshot(Before),
    Before.tick =:= Session.view.tick,
    ( once(player_action(Command, Session.view.position, PlayerAction)) ->
        Feedback = []
    ; PlayerAction = wait, Feedback = [rejected(player, invalid_command)] ),
    get_time(Start),
    team_schedule(Session, TeamPlan, TeamPlanner),
    ( TeamPlanner == started -> Started is Session.team_plans_started+1
    ; Started = Session.team_plans_started ),
    Planning = Session.put(_{team_plan:TeamPlan,team_planner:TeamPlanner,team_plans_started:Started}),
    plan_bots(Session.brains, Planning, Before, [], Plans, Actions),
    get_time(End), DecisionSeconds is End-Start,
    apply_round([player-PlayerAction|Actions], AllEvents),
    world_snapshot(After),
    public_events(AllEvents, Public), append(Feedback, Public, Events),
    update_memory(AllEvents, Session.player, PreviousPlayer),
    observe(player, After, PreviousPlayer, PlayerMemory, View),
    maplist(update_brain(After,AllEvents), Plans, Brains),
    memberchk(ai-Primary, Brains),
    memberchk(ai-planned(_,_,_,_,_,PlannedWith,_), Plans),
    ( PlannedWith == ready -> Engine = Session.engine ; Engine = PlannedWith ),
    ( memberchk(refreshed,AllEvents) -> CurrentPlan = none ; CurrentPlan = TeamPlan ),
    Next = Planning.put(_{player:PlayerMemory, view:View, brains:Brains, team_plan:CurrentPlan, decision_seconds:DecisionSeconds,
                          ai_view:Primary.view, ai_trace:Primary.trace, engine:Engine}).

% 决策读取同一个回合快照。同阵营的公开任务可作为本轮后续分配的约束。
plan_bots([], _, _, _, [], []).
plan_bots([Id-Brain|Rest], Session, State, Assigned, [Id-Plan|Plans], [Id-Action|Actions]) :-
    observe(Id, State, Brain.memory, _, Observed),
    team_view(Session, Assigned, Observed, Shared),
    View = Shared.put(_{strategy:Brain.strategy, mission:Brain.mission,
                        last_enemy:Brain.last_enemy, known_traps:Brain.known_traps}),
    ( team_action(Session.team_plan, View, Brain.bot, Action, Intent) ->
        Bot = Brain.bot, Engine = team_pddl
    ; adversary_action(View, Session.backend, Brain.bot, Bot, Action, Engine, Intent) ),
    private_ai_turn(Observed, Action, Private),
    Plan = planned(Brain,Observed,Bot,Action,Intent.put(engine,Engine),Engine,Private),
    ( Private == false, reservation_purpose(Intent.purpose) ->
        Next = [Observed.side-Intent.room|Assigned]
    ; Next = Assigned ),
    plan_bots(Rest, Session, State, Next, Plans, Actions).

team_action(coordinated(Scout,Courier,At,[Step|_]), View, Bot, Action, Intent) :-
    memberchk(View.actor,[Scout,Courier]), View.stun =:= 0,
    arg(1,Step,Id),
    ( View.actor == Id ->
        ( View.treasure == unknown -> Planned = View.put(treasure,ground(At,seen)) ; Planned = View ),
        planned_step(Planned,Step,Bot,Action,Intent)
    ; Action = wait,
      Intent = intent{purpose:team_wait,room:View.room,route:[],reason:cooperative_plan,replanned:false} ).

player_view(Session, View) :- team_view(Session, [], Session.view, View).

team_view(Session, Assigned, Observed, View) :-
    ( Session.coordination == true, Session.match_mode \== classic ->
        findall(AllyView,
                ( member(Id-Brain,Session.brains), Id \== Observed.actor,
                  AllyView = Brain.view, AllyView.side == Observed.side ), BrainViews),
        ( Observed.side == player -> Friends = [Session.view|BrainViews] ; Friends = BrainViews ),
        foldl(share_observation, Friends, Observed, Combined),
        findall(Room, member(Observed.side-Room,Assigned), Rooms),
        findall(Room,
                ( member(Id-Brain,Session.brains), memberchk(seen(Id,_,Stun,_),Observed.allies),
                  Stun > 0, is_dict(Brain.trace), Brain.trace.private_intel == false,
                  Brain.trace.purpose == search, Room = Brain.trace.room ), OpenTasks),
        View = Combined.put(_{reserved:Rooms, open_tasks:OpenTasks})
    ; View = Observed ).

share_observation(Friend, Before, After) :-
    exclude(known_room(Before.types), Friend.types, AdditionalRooms),
    append(Before.types, AdditionalRooms, Known),
    exclude(known_portal(Before.portals), Friend.portals, AdditionalPortals),
    append(Before.portals, AdditionalPortals, Openings),
    ( Before.treasure == unknown, Friend.treasure = ground(_,_) -> Treasure = Friend.treasure
    ; Treasure = Before.treasure ),
    After = Before.put(_{types:Known,portals:Openings,treasure:Treasure}).

known_room(Types, Room-_) :- memberchk(Room-_, Types).
known_portal(Portals, portal_seen(Id,_,_,_)) :- memberchk(portal_seen(Id,_,_,_), Portals).

reservation_purpose(search).
reservation_purpose(takeover).
reservation_purpose(supply).
reservation_purpose(intercept).
reservation_purpose(pursue).

update_brain(After, Events, Id-planned(Brain,Before,Bot0,Action,Intent,_,Private), Id-Next) :-
    update_memory(Events, Brain.memory, Previous),
    observe(Id, After, Previous, Memory, Observed),
    ( memberchk(refreshed,Events) ; memberchk(dungeon_event(portal_activation),Events) ), !,
    refresh_adversary(Bot0, Bot),
    finish_brain(Id, Events, Brain, Before, Observed, Memory, Bot, Action, Intent, Private, Next).
update_brain(After, Events, Id-planned(Brain,Before,Bot0,Action,Intent,_,Private), Id-Next) :-
    observe(Id, After, Brain.memory, Memory, Observed),
    Attempt = attempt(Action,Intent.room,Before.position,Observed.position),
    adversary_feedback(Id, [Attempt|Events], Bot0, Bot),
    finish_brain(Id, Events, Brain, Before, Observed, Memory, Bot, Action, Intent, Private, Next).

finish_brain(Id, Events, Brain, Before, Observed, Memory, Bot, Action, Intent, Private, Next) :-
    next_mission(Brain.mission, Intent, Events, Before, Observed, Mission),
    include(ai_event(Id,Action), Events, OwnEvents),
    Trace = Intent.put(_{action:Action, from:Before.position, to:Observed.position,
                         events:OwnEvents, private_intel:Private}),
    ( Observed.enemy \== none -> Last = last(Observed.enemy,Observed.tick) ; Last = Brain.last_enemy ),
    ( memberchk(refreshed,Events) -> Traps = []
    ; memberchk(trapped(Id),Events) -> sort([Before.room|Brain.known_traps],Traps)
    ; Traps = Brain.known_traps ),
    Next = Brain.put(_{memory:Memory, view:Observed, trace:Trace, bot:Bot, mission:Mission,
                       last_enemy:Last, known_traps:Traps}).

update_memory(Events, Before, After) :-
    ( memberchk(refreshed,Events) -> invalidate_memory(Before,After)
    ; memberchk(dungeon_event(portal_activation),Events) -> forget_portals(Before,After)
    ; After = Before ).

next_mission(_, _, Events, Before, After, none) :-
    ( Before.room \== After.room
    ; Before.treasure \== After.treasure
    ; memberchk(refreshed, Events)
    ; memberchk(dungeon_event(portal_activation), Events)
    ), !.
next_mission(Previous, Intent, _, _, _, Mission) :-
    ( get_dict(mission, Intent, Selected), Selected \== none -> Mission = Selected
    ; Mission = Previous ).

ai_event(Id, _, intel_bought(Id)) :- !, fail.
ai_event(_, attack, dropped(_)) :- !.
ai_event(Id, _, Event) :- compound(Event), arg(1, Event, Id).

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

start :- start(classic, seeker).

start(Mode, Partner) :-
    ( absolute_file_name(path(pyperplan), Exe, [access(execute), file_errors(fail)]) ->
        Backend = command(Exe, [])
    ; Backend = none ),
    start_match(Backend, dungeon(random), options(Mode,Partner,true), Session),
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
    format('inventory=~w  stun=~w  stun_immunity=~w  reach=~w  attack_cooldown=~w~n',
           [Bag, View.stun, View.stun_immunity, Reach, View.attack_cooldown]).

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
console_command(look, Session) :- !, player_view(Session,View), show(View), play_console(Session).
console_command(gold, Session) :- !, format('gold=~w~n',[Session.view.trade.gold]), play_console(Session).
console_command(shop, Session) :- !, show_services(Session.view), play_console(Session).
console_command(interact, Session) :- !,
    player_view(Session, View), interaction_options(View, Options),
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
    player_view(Next,View), show(View),
    play_console(Next).

show_interactions(Options) :-
    forall(nth1(Index, Options, option(Action,Type,At,Status,_,Offer)),
           ( functor(Action, Name, _),
             format('~w. ~w ~w at ~w [~w]', [Index,Name,Type,At,Status]),
             ( Offer == none -> true ; format(' ~w', [Offer]) ), nl )).
