:- module(relic_rush_agent_audit, [serve_audit/0]).

:- use_module('../src/ui_bridge', []).
:- use_module('../src/world', [world_snapshot/1]).
:- use_module('../src/world_map', [npc/3]).
:- use_module('../src/config', [game_parameter/2]).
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
              Response = Stats.put(_{ok:true,player_rooms:PS,ai_rooms:AS,opening:Opening})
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
                  player_hits:0,ai_hits:0,trap_triggers:0,trap_stun_ticks:0,same_victim_streak:0},
        opening_signature(State, Opening),
        After = record(State,Stats,[Next.view.room],[Next.ai_view.room],Opening,windows(0,0),streak(none,0))
    ; Before = record(Old,Stats,Players,Opponents,Opening,Windows,Streak),
      world_snapshot(State),
      sort([Next.view.room|Players],P), sort([Next.ai_view.room|Opponents],A),
      counters(State,Old,Session,Next,Stats,Economy),
      combat(Line,Json,Next.ai_trace,Economy,Updated,Windows,Remaining,Streak,Latest),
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
    discovered(Next.ai_view,Stats.ai_discovery,AD),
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

combat(Line, Json, Trace, Stats, Updated, windows(P0,A0), windows(P1,A1), Previous, Latest) :-
    atom_json_dict(Line, Request, [value_string_as(atom)]),
    atom_json_dict(Json, Reply, [value_string_as(atom)]),
    ( Request.action == attack -> PlayerAttack = 1 ; PlayerAttack = 0 ),
    ( Trace.action == attack -> AiAttack = 1 ; AiAttack = 0 ),
    ( member(Event, Reply.events), Event.kind == dropped ->
        Victim = Event.actor,
        ( Victim == ai -> PlayerHit = 1, AiHit = 0 ; PlayerHit = 0, AiHit = 1 ),
        update_streak(Victim, Previous, Latest)
    ; PlayerHit = 0, AiHit = 0, Latest = Previous ),
    ( member(TrapEvent, Reply.events), TrapEvent.kind == trapped, TrapEvent.actor == player -> PTrap = 1 ; PTrap = 0 ),
    ( memberchk(trapped(ai), Trace.events) -> ATrap = 1 ; ATrap = 0 ),
    trap_window(P0, PTrap, P1, PTick), trap_window(A0, ATrap, A1, ATick),
    Latest = streak(_,Count),
    PA is Stats.player_attacks+PlayerAttack, AA is Stats.ai_attacks+AiAttack,
    PH is Stats.player_hits+PlayerHit, AH is Stats.ai_hits+AiHit,
    Traps is Stats.trap_triggers+PTrap+ATrap, Ticks is Stats.trap_stun_ticks+PTick+ATick,
    Max is max(Stats.same_victim_streak,Count),
    Updated = Stats.put(_{player_attacks:PA,ai_attacks:AA,player_hits:PH,ai_hits:AH,
                          trap_triggers:Traps,trap_stun_ticks:Ticks,same_victim_streak:Max}).

update_streak(Victim, streak(Previous,N), streak(Victim,Count)) :-
    ( Victim == Previous -> Count is N+1 ; Count = 1 ).

% Count the played rounds covered by a trap window, including overlapping stuns.
trap_window(Before, Trigger, After, Tick) :-
    Tick is min(1,Before),
    ( Trigger =:= 1 -> game_parameter(trap_stun_ticks, After)
    ; After is max(0, Before-1) ).
