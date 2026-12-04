:- module(relic_rush_wealth_game,
          [ start/0, serve/0, begin_match/4, begin_match/6, advance_match/4, request_json/5 ]).

:- use_module(wealth_rules).
:- use_module(wealth_ai, [new_brain/2, next_actions/7, record_outcome/5, decision_trace/2]).
:- use_module(game, [map_view/1]).
:- use_module(world_map, [room_at/3, map_profile/1, select_map/1, distance/3]).
:- use_module(config, [game_parameter/2]).
:- use_module(player, [player_action/3, text_command/2]).
:- use_module(library(http/json)).
:- use_module(library(readutil), [read_line_to_string/2]).

begin_match(Backend, Profile, Seed, Session) :-
    begin_match(Backend,Profile,Seed,greedy,false,Session).

begin_match(Backend,Map,Seed,Requested,Debug,Session) :-
    once(new_state(Map,Seed,State)),
    strategy(Requested,State.seed,Profile), once(new_brain(Profile,Brain)),
    flag(wealth_match,Id,Id+1),
    Session = session{backend:Backend,world:State,brain:Brain,id:Id,ai_debug:Debug,
                      boss_activity:_{action:wait,target:none}}.

strategy(random,Seed,Profile) :- !,
    Index is Seed mod 3, nth0(Index,[greedy,hunter,survivor],Profile).
strategy(Profile,_,Profile).

advance_match(Command, Session, Next, Events) :-
    State = Session.world, State.status == running,
    session_map(State),
    runner(State,player,Player),
    ( once(normalize(Command,Player.at,Action)) -> true ; Action = invalid ),
    once(next_actions(State,Session.backend,Session.brain,Ai,Hunt,Brain,_)),
    resolve_wealth_round(State,Action,Ai,Hunt,After,Events),
    record_outcome(Events,State,After,Brain,Recorded),
    boss_activity(State, Hunt, After, Events, BossActivity),
    Next = Session.put(_{world:After,brain:Recorded,boss_activity:BossActivity}).

session_map(State) :-
    ( map_profile(State.profile) -> true ; select_map(State.profile) ).

normalize(move(X,Y), From, Action) :- player_action(move(X,Y),From,Action).
normalize(direction(Key), From, Action) :- player_action(direction(Key),From,Action).
normalize(use(stun,Target), _, use(stun,Target)) :- memberchk(Target,[opponent,boss]).
normalize(Action, _, Action) :-
    memberchk(Action,[wait,extract,use(fortune),
                      buy(vision),buy(steal),buy(fortune)]).
normalize(open(Key), _, open(Key)) :- atom(Key).
normalize(collect(Id), _, collect(Id)) :- integer(Id).

serve :-
    set_stream(user_input,encoding(utf8)), set_stream(user_output,encoding(utf8)),
    current_prolog_flag(argv,Args),
    ( Args = [Python] -> Backend = command(Python,['-m',pyperplan]) ; Backend = none ),
    serve_requests(Backend,none).

serve_requests(Backend, Session) :-
    read_line_to_string(user_input,Line),
    ( Line == end_of_file -> true
    ; request_json(Line,Backend,Session,Next,Json),
      writeln(Json), flush_output, serve_requests(Backend,Next) ).

request_json(Line, Backend, Session, Next, Json) :-
    ( catch(transaction((atom_json_dict(Line,Request,[value_string_as(atom)]),
                         handle(Request,Backend,Session,Next,Packet),
                         atom_json_dict(Json,Packet,[width(0)]))),
            _, fail) -> true
    ; Next = Session,
      atom_json_dict(Json,_{ok:false,error:'Invalid request or finished match'},[width(0)]) ).

handle(Request, Backend, _, Next, Response) :-
    Request.command == new, !, view_mode(Request,Mode),
    ( get_dict(profile,Request,Profile) -> memberchk(Profile,[classic,dungeon]) ; Profile = dungeon ),
    ( get_dict(seed,Request,Seed) -> integer(Seed) ; Seed = random ),
    ( get_dict(ai_profile,Request,Strategy) -> true ; Strategy = greedy ),
    ( get_dict(ai_debug,Request,Debug) -> memberchk(Debug,[true,false]) ; Debug = false ),
    begin_match(Backend,Profile,Seed,Strategy,Debug,Next),
    map_view(LegacyMap), del_dict(opening_rooms,LegacyMap,_,Map),
    reply(Next,Mode,[],Reply),
    Response = Reply.put(_{map:Map,max_ticks:Next.world.limit,seed:Next.world.seed}).
handle(Request, _, Session, Session, Response) :-
    Request.command == view, is_dict(Session), !,
    view_mode(Request,Mode), reply(Session,Mode,[],Response).
handle(Request, _, Session, Next, Response) :-
    Request.command == turn, is_dict(Session),
    view_mode(Request,Mode),
    dispatch(Request.action,Session,Next,Events),
    reply(Next,Mode,Events,Response).

view_mode(Request, Mode) :-
    ( get_dict(mode,Request,Requested) -> Requested == player ; true ), Mode = player.

dispatch(Input, Session, Next, Events) :-
    is_dict(Input), get_dict(kind,Input,interact), !,
    ( get_dict(session,Input,Id), Id == Session.id,
      get_dict(tick,Input,Tick), Tick == Session.world.tick,
      get_dict(id,Input,Index), integer(Index), Index > 0,
      interaction_choices(Session.world,player,Options), nth1(Index,Options,option(Action,_,_,_)) ->
        advance_match(Action,Session,Next,Events)
    ; Next = Session, Events = [rejected(player,stale_interaction)] ).
dispatch(Input, Session, Next, Events) :-
    ( input_action(Input,Action) -> true ; Action = invalid ),
    advance_match(Action,Session,Next,Events).

input_action(Input, move(X,Y)) :- is_dict(Input), Input.kind == move, X = Input.x, Y = Input.y.
input_action(Input, direction(Key)) :- is_dict(Input), Input.kind == direction, Key = Input.direction.
input_action(Input, use(stun,Target)) :-
    is_dict(Input), Input.kind == use, Input.potion == stun, !,
    get_dict(target,Input,Target).
input_action(Input, use(Potion)) :- is_dict(Input), Input.kind == use, Potion = Input.potion.
input_action(Input, Action) :- atom(Input), Action = Input.

reply(Session, Mode, Events, Packet) :-
    State = Session.world, session_map(State), Tick = State.tick, runner(State,player,Player), runner(State,ai,Ai),
    Player.at = position(X,Y), once(room_at(X,Y,Room)),
    coordinates(Player.at,Position),
    remaining(Tick,Player.stunned_until,Stun), remaining(Tick,Player.immune_until,Immune),
    remaining(Tick,Player.sight_until,Sight), remaining(Tick,Player.boss_until,Protection),
    extraction_point(State,ExitRoom,_),
    Watch = Player.exited,
    visibility(State, Player, Ai, Sight, Watch, Enemy, Boss),
    spectator_activity(Watch, Session, Ai, Spectator),
    boss_pass_through_left(State,player,Phasing),
    ( Enemy == null -> EnemyStun = 0, EnemyPhasing = 0
    ; remaining(Tick,Ai.stunned_until,EnemyStun), boss_pass_through_left(State,ai,EnemyPhasing) ),
    interaction_choices(State,player,Options),
    stun_targets(State,player,StunTargets),
    findall(Choice,(nth1(Index,Options,Option),choice_json(Index,Option,Choice)),Choices),
    findall(Fixture, seen_fixture(State,Player.at,Fixture), Fixtures),
    findall(Npc, seen_npc(State,Player.at,Npc), Npcs),
    findall(Event, event_json(Events,Event), Messages),
    game_parameter(pickup_radius,Pickup),
    status_packet(State, Status, Winner, Scores),
    findall(Spawn,spawn_room(State,_,Spawn),Spawns),
    Public = _{ok:true,mode:Mode,tick:Tick,status:Status,winner:Winner,scores:Scores,
               position:Position,room:Room,gold:Player.gold,exited:Player.exited,
               exit_room:ExitRoom,spawn_rooms:Spawns,spectator:Spectator,
               inventory:Player.bag,fortune:Player.profit,sight:Sight,stun_targets:StunTargets,
               stun:Stun,stun_immunity:Immune,boss_protection:Protection,
               boss_phasing:Phasing, enemy:Enemy,enemy_stun:EnemyStun,enemy_boss_phasing:EnemyPhasing,
               enemy_exited:Ai.exited,boss:Boss,fixtures:Fixtures,npcs:Npcs,
               interactions:Choices,interaction_session:Session.id,events:Messages,
               ranges:_{pickup:Pickup},ai_profile:Session.brain.profile},
    ( Session.ai_debug == true ->
        decision_trace(Session.brain,Trace), Packet = Public.put(ai_decision,Trace)
    ; Packet = Public ).

visibility(State, Player, Ai, Sight, Watch, Enemy, Boss) :-
    ( Ai.exited == false, ( Watch == true ; can_locate(State,Player.at,Ai.at,Sight) ) ->
        coordinates(Ai.at,Enemy)
    ; Enemy = null ),
    ( ( Watch == true ; can_locate(State,Player.at,State.boss.at,Sight) ) ->
        coordinates(State.boss.at,At), wealth_rule(boss_radius,Radius),
        boss_stun_left(State,Stun),
        Boss = _{position:At,target:State.boss.target,radius:Radius,stun:Stun}
    ; Boss = null ).

spectator_activity(false, _, _, null).
spectator_activity(true, Session, Ai, _{ai:_{action:Action,blocked:Blocked},boss:Boss}) :-
    Brain = Session.brain,
    ( Ai.exited == true -> Action = extract
    ; Brain.intent == stunned -> Action = stunned
    ; Brain.selected == ready -> Action = wait
    ; functor(Brain.selected,Action,_) ),
    ( ( Brain.result = failed(_) ; Action == move, Brain.blocked > 0 ) -> Blocked = true
    ; Blocked = false ),
    Boss = Session.boss_activity.

boss_activity(Before, hunt(Locked,Step), After, Events, _{action:Action,target:Target}) :-
    ( memberchk(boss_hit(Victim,_),Events) -> Action = hit, Target = Victim
    ; Target = Locked,
      ( Step = move(_) ->
          distance(Before.boss.at,After.boss.at,Gap),
          ( Gap > 0 -> Action = move ; Action = blocked )
      ; boss_stun_left(After,Stun), Stun > 0 -> Action = stunned
      ; Action = wait )
    ).

can_locate(State, From, To, Sight) :-
    ( Sight > 0 -> true ; visible(From,To,State) ).

choice_json(Index, option(_,Type,At,Cost), Choice) :-
    coordinates(At,Position),
    ( Type == extract -> Confirm = true, Price = null
    ; Cost == none -> Confirm = false, Price = null ; Confirm = true, Price = Cost ),
    Choice = _{id:Index,type:Type,position:Position,confirm:Confirm,
               status:ready,offer:Price}.

seen_fixture(State, From, Fixture) :-
    member(chest(_,At,Condition),State.chests),
    visible(From,At,State), coordinates(At,Position),
    Fixture = _{kind:chest,state:Condition,position:Position}.
seen_fixture(State, From, Fixture) :-
    member(pile(_,At,Gold),State.piles),
    visible(From,At,State), coordinates(At,Position),
    Fixture = _{kind:coin,amount:Gold,position:Position}.

seen_npc(State, From, _{kind:Kind,position:Position}) :-
    member(Kind-At,State.npcs), visible(From,At,State), coordinates(At,Position).

coordinates(position(X,Y), [X,Y]).

status_packet(State, running, null, null) :- State.status == running, !.
status_packet(State, Status, Winner, Scores) :-
    ( State.status = won(Winner) -> Status = won ; Status = draw, Winner = null ),
    runner(State,player,Player), runner(State,ai,Ai),
    score(Player,P), score(Ai,A),
    Scores = _{player:P,ai:A}.

score(Runner, Gold) :- ( Runner.exited == true -> Gold = Runner.gold ; Gold = null ).

event_json(Events, Packet) :-
    member(Event,Events), visible_event(Event,Packet).

visible_event(rejected(player,Reason), _{kind:rejected,reason:Reason}).
visible_event(opened(player,Reward), Packet) :- loot_json(Reward,Packet).
visible_event(collected(player,Amount), _{kind:collected,amount:Amount}).
visible_event(used(player,Potion), _{kind:used,potion:Potion}).
visible_event(used_stun(player,Target), _{kind:used_stun,target:Target}).
visible_event(used_stun(ai,opponent), _{kind:stunned_by_ai}).
visible_event(bought(player,Product,Cost,Gain), _{kind:bought,product:Product,cost:Cost,amount:Gain}).
visible_event(boss_hit(player,Amount), _{kind:boss_hit,amount:Amount}).
visible_event(extracted(player,Gold), _{kind:extracted,actor:player,amount:Gold}).
visible_event(extracted(ai,_), _{kind:extracted,actor:ai}).
visible_event(settled(_), _{kind:settled}).

loot_json(coins(Gold), _{kind:chest_coins,amount:Gold}).
loot_json(potion(Potion), _{kind:chest_potion,potion:Potion}).
loot_json(trap(Kind,Amount), _{kind:trap,trap:Kind,amount:Amount}).
loot_json(full_bag, _{kind:chest_full}).

start :-
    ( absolute_file_name(path(pyperplan),Exe,[access(execute),file_errors(fail)]) ->
        Backend = command(Exe,[])
    ; Backend = none ),
    begin_match(Backend,dungeon,random,Session),
    help, show(Session), console(Session).

help :-
    writeln('n/s/east/w | move X Y | interact/e | use stun [ai|boss] / use fortune | wait | look | help | quit'),
    writeln('Collect floor coins and open chests. At the thief, use interact or buy steal.'),
    writeln('Go to the shared extraction room and choose Extract.').

show(Session) :-
    reply(Session,player,[],View),
    format('Tick ~w | ~w ~w | gold=~w | bag=~w | stun=~w | sight=~w | AI=~w | boss=~w~n',
           [View.tick,View.room,View.position,View.gold,View.inventory,View.stun,
            View.sight,View.enemy,View.boss]),
    format('Extraction room: ~w~n',[View.exit_room]),
    ( is_dict(View.spectator) ->
        format('AI last action: ~w | Minotaur last action: ~w (target ~w)~n',
               [View.spectator.ai.action,View.spectator.boss.action,View.spectator.boss.target])
    ; true ),
    ( View.exited == true -> writeln('You have extracted. Wait for the opponent or the deadline.') ; true ),
    ( View.status == running -> true
    ; format('Result ~w | winner=~w | scores=~w~n',[View.status,View.winner,View.scores]) ).

console(Session) :-
    ( Session.world.status \== running -> true
    ; runner(Session.world,player,Player), Player.exited == true ->
        finish_after_exit(Session,Final), show(Final)
    ; write('> '), flush_output, read_line_to_string(user_input,Line),
      ( Line == end_of_file -> true
      ; once(console_input(Line,Command)), console_action(Command,Session) ) ).

finish_after_exit(Session, Session) :- Session.world.status \== running, !.
finish_after_exit(Session, Final) :-
    advance_match(wait,Session,Next,_), finish_after_exit(Next,Final).

console_input(Line, use(fortune)) :- string_lower(Line,"use fortune"), !.
console_input(Line, buy(steal)) :- string_lower(Line,"buy steal"), !.
console_input(Line, use(stun,Target)) :-
    string_lower(Line,Lower), split_string(Lower," \t"," \t",["use","stun",Name]),
    stun_command_target(Name,Target), !.
console_input(Line, Command) :- text_command(Line,Command), !.
console_input(_, invalid).

stun_command_target("ai", opponent).
stun_command_target("boss", boss).

console_action(quit, _) :- !.
console_action(help, Session) :- !, help, console(Session).
console_action(look, Session) :- !,
    show(Session), reply(Session,player,[],View),
    format('visible chests and coins=~w | NPCs=~w~n',[View.fixtures,View.npcs]),
    console(Session).
console_action(gold, Session) :- !, show(Session), console(Session).
console_action(use(stun), Session) :- !,
    stun_targets(Session.world,player,Targets),
    ( Targets == [] -> writeln('No stun potion or available target.'), console(Session)
    ; forall(nth1(I,Targets,Target),
             ( (Target == opponent -> Label = ai ; Label = boss), format('~w. ~w~n',[I,Label]) )),
      write('Select a stun target, or press Enter to cancel: '), flush_output,
      read_line_to_string(user_input,Line),
      ( string(Line), number_string(I,Line), integer(I), I > 0, nth1(I,Targets,Chosen) ->
          console_action(use(stun,Chosen),Session)
      ; console(Session) ) ).
console_action(interact, Session) :- !,
    interaction_choices(Session.world,player,Choices),
    ( Choices = [option(Action,Kind,_,none)], Kind \== extract -> console_action(Action,Session)
    ; Choices == [] -> writeln('No nearby interaction.'), console(Session)
    ; forall(nth1(I,Choices,option(_,Kind,At,Cost)),
             format('~w. ~w at ~w | cost=~w~n',[I,Kind,At,Cost])),
      write('Select a number, or press Enter to cancel: '), flush_output,
      read_line_to_string(user_input,Line),
      ( string(Line), number_string(I,Line), integer(I), I > 0,
        nth1(I,Choices,option(Action,_,_,_)) -> console_action(Action,Session)
      ; console(Session) ) ).
console_action(Action, Session) :-
    advance_match(Action,Session,Next,Events),
    forall(event_json(Events,Event),writeln(Event)),
    show(Next), console(Next).
