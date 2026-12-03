:- module(relic_rush_agent_audit, [serve_audit/0]).

:- use_module('../src/ui_bridge', []).
:- use_module('../src/world', [world_snapshot/1]).
:- use_module('../src/world_map', [npc/3]).
:- use_module('../src/config', [game_parameter/2]).
:- use_module(library(aggregate), [aggregate_all/3]).
:- use_module(library(http/json)).
:- use_module(library(readutil)).

% The test observer only returns aggregate counters after the match is over.
serve_audit :-
    set_stream(user_input,encoding(utf8)), set_stream(user_output,encoding(utf8)),
    current_prolog_flag(argv, Args),
    ( Args = [Python] -> Backend = command(Python,['-m',pyperplan]) ; Backend = none ),
    replay(Backend, none, none).

replay(Backend, Session, Record) :-
    read_line_to_string(user_input, Line),
    ( Line == end_of_file -> true
    ; ( audit_request(Line) ->
          ( is_dict(Session), Session.view.status \== running ->
              Record = record(_,Stats,Player,AI,Opening,_,_),
              length(Player,PS), length(AI,AS),
              ( Stats.player_discovery > 0 -> PD = 1 ; PD = 0 ),
              ( Stats.ai_discovery > 0 -> AD = 1 ; AD = 0 ),
              Response = Stats.put(_{ok:true,player_rooms:PS,ai_rooms:AS,opening:Opening,
                                     player_discoveries:PD,ai_discoveries:AD})
          ; Response = _{ok:false,error:'Audit is only available after the match'} ),
          atom_json_dict(Json,Response,[width(0)]), Next = Session, Updated = Record
      ; relic_rush_ui_bridge:request_json(Line,Backend,Session,Next,Json),
        record(Line,Json,Next,Session,Record,Updated) ),
      writeln(Json), flush_output, replay(Backend,Next,Updated)
    ).

audit_request(Line) :-
    catch(atom_json_dict(Line, Request, [value_string_as(atom)]), _, fail),
    is_dict(Request),
    get_dict(command, Request, audit).

record(Line, Json, Next, Session, Before, After) :-
    ( Next == Session -> After = Before
    ; Next.view.tick =:= 0 ->
        world_snapshot(State),
        Stats = _{ai_merchant:0,ai_thief:0,gold_gained:0,gold_spent:0,
                  potions_bought:0,intel_bought:0,locks_released:0,
                  player_discovery:0,ai_discovery:0,player_attacks:0,ai_attacks:0,
                  player_hits:0,ai_hits:0,ally_hits:0,trap_triggers:0,trap_stun_ticks:0,same_victim_streak:0,
                  duplicated_exploration:0,task_conflicts:0,takeovers:0,interception_hits:0,
                  team_plans:0,team_replans:0,team_planner_fallbacks:0,pddl_routes:0,
                  decision_seconds:0},
        findall(Id-0, member(Id-_,State.actors), EmptyWindows),
        opening_signature(State, Opening),
        After = record(State,Stats,[Next.view.room],[Next.ai_view.room],Opening,EmptyWindows,streak(none,0))
    ; Before = record(Old,Stats,Players,Opponents,Opening,Windows,Streak),
      world_snapshot(State),
      sort([Next.view.room|Players],P),
      findall(Room, (member(_-B,Next.brains), B.view.side == ai, Room = B.view.room), EnemyRooms),
      append(EnemyRooms,Opponents,AllRooms), sort(AllRooms,A),
      counters(State,Old,Session,Next,Stats,Economy),
      combat(Line,Json,Next,Economy,Combat,Windows,Remaining,Streak,Latest),
      coordination_counters(Session,Next,Combat,Updated),
      After = record(State,Updated,P,A,Opening,Remaining,Latest) ).

counters(State, Old, Previous, Next, Stats, Updated) :-
    ( get_dict(trade,State,Trade), get_dict(trade,Old,Original) ->
        findall(Delta, (member(Role-Amount,Trade.balances),
                        memberchk(Role-Prior,Original.balances), Delta is Amount-Prior), Deltas),
        sum_list(Deltas, Net),
        findall(V,(member(I,Deltas), V is abs(I)), Volumes), sum_list(Volumes, Volume),
        Earned is (Volume+Net)//2, Spent is (Volume-Net)//2,
        findall(D,(member(Product-N,Trade.stock),memberchk(Product-O,Original.stock),D is O-N), Sales),
        sum_list(Sales, Purchases),
        ( Trade.lock \== none, Trade.lock \== Original.lock -> Locked = 1 ; Locked = 0 ),
        ( Original.lock \== none, Trade.lock \== Original.lock -> Released = 1 ; Released = 0 )
    ; Earned = 0, Spent = 0, Purchases = 0, Locked = 0, Released = 0 ),
    entered_service(merchant,Previous.ai_view,Next.ai_view,Merchant),
    entered_service(thief,Previous.ai_view,Next.ai_view,Thief),
    discovered(Next.view,Stats.player_discovery,PD),
    ( Stats.ai_discovery =:= 0,
        member(_-Brain,Next.brains), Brain.view.side == ai,
        discovered(Brain.view,0,FirstSeen), FirstSeen > 0 -> AD = FirstSeen
    ; AD = Stats.ai_discovery ),
    M is Stats.ai_merchant+Merchant, T is Stats.ai_thief+Thief,
    G is Stats.gold_gained+Earned, S is Stats.gold_spent+Spent,
    B is Stats.potions_bought+Purchases, I is Stats.intel_bought+Locked, L is Stats.locks_released+Released,
    Updated = Stats.put(_{ai_merchant:M,ai_thief:T,gold_gained:G,gold_spent:S,
                          potions_bought:B,intel_bought:I,locks_released:L,
                          player_discovery:PD,ai_discovery:AD}).

entered_service(Kind, Before, After, Count) :-
    ( Before.room \== After.room, npc(Kind,After.room,_) -> Count = 1 ; Count = 0 ).

discovered(View, Previous, Tick) :-
    ( Previous =:= 0, ( View.treasure = ground(_,_) ; View.trade.intel \== none ) ->
        Tick = View.tick
    ; Tick = Previous ).

% Compare the seeded starting state, excluding the removed fixture type.
opening_signature(State, Signature) :-
    include(shared_fixture, State.fixtures, Fixtures),
    findall(Kind-Room-At, npc(Kind,Room,At), NPCs),
    term_hash(State.actors-State.types-Fixtures-State.treasure-NPCs, Signature).

shared_fixture(fixture(_,Kind,_)) :-
    memberchk(Kind, [item(_),coin,chest(_,_),portal(_,_)]).

combat(Line, Json, Next, Stats, Updated, Windows, Remaining, Previous, Latest) :-
    atom_json_dict(Line, Request, [value_string_as(atom)]),
    atom_json_dict(Json, Reply, [value_string_as(atom)]),
    ( Request.action == attack -> PlayerAttack = 1 ; PlayerAttack = 0 ),
    aggregate_all(count, (member(_-B,Next.brains), B.trace.action == attack), AiAttacks),
    ( member(Event, Reply.events), Event.kind == dropped ->
        Victim = Event.actor,
        hit_source(Reply.events, Next, PlayerAttack, Victim, PlayerHit, AllyHit, AiHit),
        update_streak(Victim, Previous, Latest)
    ; PlayerHit = 0, AllyHit = 0, AiHit = 0, Latest = Previous ),
    maplist(trap_contribution(Reply.events,Next.brains), Windows, Remaining, Triggers, Ticks),
    sum_list(Triggers, TrapCount), sum_list(Ticks, TrapTicks),
    Latest = streak(_,Count), Max is max(Stats.same_victim_streak,Count),
    add_metrics(_{player_attacks:PlayerAttack,ai_attacks:AiAttacks,player_hits:PlayerHit,
                  ally_hits:AllyHit,ai_hits:AiHit,trap_triggers:TrapCount,trap_stun_ticks:TrapTicks},
                Stats.put(same_victim_streak,Max), Updated).

hit_source(Events, _, 1, Victim, 1, 0, 0) :-
    Victim \== player, \+ (member(E,Events), E.kind == rejected, E.actor == player), !.
hit_source(_, Next, _, Victim, 0, 1, 0) :-
    member(ally-B,Next.brains), B.trace.action == attack,
    \+ memberchk(rejected(ally,_),B.trace.events), memberchk(dropped(Victim),B.trace.events), !.
hit_source(_, _, _, _, 0, 0, 1).

trap_contribution(Events, Brains, Id-Before, Id-After, Trigger, Tick) :-
    ( ( Id == player, member(Event,Events), Event.kind == trapped, Event.actor == player
      ; memberchk(Id-B,Brains), memberchk(trapped(Id),B.trace.events) ) -> Trigger = 1
    ; Trigger = 0 ),
    trap_window(Before, Trigger, After, Tick).

coordination_counters(Previous, Next, Stats, Updated) :-
    findall(Side-Purpose-Room,
            ( member(_-B,Next.brains), Side = B.view.side, T = B.trace, T.private_intel == false,
              Purpose = T.purpose, memberchk(Purpose,[search,takeover,supply,intercept]), Room = T.room ),
            Tasks),
    findall(Side-Room, (member(Side-Purpose-Room,Tasks), memberchk(Purpose,[search,takeover])), Exploration),
    repeated_count(Tasks, Conflicts), repeated_count(Exploration, Duplicates),
    aggregate_all(count, (member(Id-B,Next.brains), B.trace.purpose == takeover,
                          memberchk(Id-Old,Previous.brains), \+ same_task(Old.trace,B.trace)), Takeovers),
    aggregate_all(count, (member(Id-B,Next.brains), B.trace.action == attack,
                          memberchk(Id-Old,Previous.brains),is_dict(Old.trace),Old.trace.purpose == intercept,
                          \+ memberchk(rejected(Id,_),B.trace.events),memberchk(dropped(_),B.trace.events)), Intercepts),
    aggregate_all(count, (member(_-B,Next.brains), B.trace.replanned == true, B.trace.engine == pddl), Routes),
    ( Next.team_planner == started -> Plans = 1
    ; Plans = 0 ),
    ( Plans =:= 1, Previous.team_plans_started > 0 -> Replans = 1 ; Replans = 0 ),
    ( Next.team_planner == fallback -> Failed = 1 ; Failed = 0 ),
    add_metrics(_{duplicated_exploration:Duplicates,task_conflicts:Conflicts,takeovers:Takeovers,
                  interception_hits:Intercepts,pddl_routes:Routes,team_plans:Plans,
                  team_replans:Replans,team_planner_fallbacks:Failed,decision_seconds:Next.decision_seconds},
                Stats, Updated).

same_task(Old, New) :- is_dict(Old), Old.purpose == New.purpose, Old.room == New.room.

repeated_count(Items, Count) :-
    sort(Items,Unique), length(Items,Total), length(Unique,Actual), Count is Total-Actual.

add_metrics(Values, Stats, Updated) :-
    dict_pairs(Values,_,Pairs), foldl(add_metric,Pairs,Stats,Updated).

add_metric(Key-Delta, Stats, Updated) :-
    get_dict(Key,Stats,Previous), Next is Previous+Delta, put_dict(Key,Stats,Next,Updated).

update_streak(Victim, streak(Previous,N), streak(Victim,Count)) :-
    ( Victim == Previous -> Count is N+1 ; Count = 1 ).

% Count the played rounds covered by a trap window, including overlapping stuns.
trap_window(Before, Trigger, After, Tick) :-
    Tick is min(1,Before),
    ( Trigger =:= 1 -> game_parameter(trap_stun_ticks, After)
    ; After is max(0, Before-1) ).
