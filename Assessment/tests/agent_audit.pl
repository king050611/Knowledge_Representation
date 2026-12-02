:- module(relic_rush_agent_audit, [serve_audit/0]).

:- use_module('../src/ui_bridge', []).
:- use_module('../src/world', [world_snapshot/1]).
:- use_module('../src/world_map', [npc/3]).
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
              Record = record(_,Stats,Player,AI),
              length(Player,PS), length(AI,AS),
              Response = Stats.put(_{ok:true,player_rooms:PS,ai_rooms:AS})
          ; Response = _{ok:false,error:'Audit is only available after the match'} ),
          atom_json_dict(Json,Response,[width(0)]), Next = Session, Updated = Record
      ; relic_rush_ui_bridge:request_json(Line,Backend,Session,Next,Json),
        record(Next,Session,Record,Updated) ),
      writeln(Json), flush_output, replay(Backend,Next,Updated)
    ).

audit_request(Line) :-
    catch(atom_json_dict(Line, Request, [value_string_as(atom)]), _, fail),
    is_dict(Request),
    get_dict(command, Request, audit).

record(Next, Session, Before, After) :-
    ( Next == Session -> After = Before
    ; Next.view.tick =:= 0 ->
        world_snapshot(State),
        Stats = _{ai_merchant:0,ai_thief:0,gold_gained:0,gold_spent:0,
                  potions_bought:0,intel_bought:0,locks_released:0,
                  player_discovery:0,ai_discovery:0},
        After = record(State,Stats,[Next.view.room],[Next.ai_view.room])
    ; Before = record(Old,Stats,Players,Opponents),
      world_snapshot(State),
      sort([Next.view.room|Players],P), sort([Next.ai_view.room|Opponents],A),
      counters(State,Old,Session,Next,Stats,Updated),
      After = record(State,Updated,P,A) ).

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
