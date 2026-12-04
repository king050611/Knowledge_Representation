:- use_module('../src/wealth_game', [begin_match/6, advance_match/4]).
:- use_module('../src/wealth_rules', [runner/3, interaction_choices/3, extraction_point/3, spawn_room/3, visible/3]).
:- use_module('../src/world_map', [room/2, room_center/2, room_at/3, distance/3]).
:- use_module('../src/planner', [plan_route/5]).
:- use_module('../src/adversary', [crossing_target/5]).
:- use_module(library(http/json)).

:- initialization(main, main).

main([Map,First,Count,Strategy|Options]) :-
    atom_number(First,Seed), atom_number(Count,N), N > 0,
    ( Options = [Python] -> Backend = command(Python,['-m',pyperplan]) ; Backend = none ),
    Last is Seed+N-1,
    forall(between(Seed,Last,S),
           ( trial(Map,S,Strategy,Backend,Result),
             json_write_dict(current_output,Result,[width(0)]), nl, flush_output )).

trial(Map,Seed,Strategy,Backend,Result) :-
    begin_match(Backend,Map,Seed,Strategy,false,Session),
    Log = log{hits:0,loss:0,trades:0,stuns:0,goals:_{explore:0,loot:0,combat:0,
                                                     trade:0,survive:0,extract:0}},
    run_match(Session,[],Log,End,Totals),
    runner(End.world,ai,Ai), runner(End.world,player,Player),
    Stats = End.brain.stats,
    length(End.brain.visited,Rooms),
    ( Ai.exited == true -> Gold = Ai.gold ; Gold = null ),
    ( End.world.status = won(Winner) -> true ; Winner = draw ),
    Result = Totals.put(_{seed:Seed,map:Map,strategy:Strategy,tick:End.world.tick,
                          winner:Winner,extracted:Ai.exited,gold:Gold,
                          opponent_extracted:Player.exited,rooms:Rooms,attacks:0,
                          plans:Stats.plans,replans:Stats.replans,switches:Stats.switches,
                          external:Stats.external,pddl:Stats.pddl,turns:Stats.turns,
                          decision_ms:Stats.decision_ms,planning_ms:Stats.planning_ms}).

run_match(Session,_,Log,Session,Log) :- Session.world.status \== running, !.
run_match(Session,Visited,Log,End,Totals) :-
    World = Session.world, runner(World,player,Player), point_room(Player.at,Room),
    sort([Room|Visited],Known),
    scripted_action(World,Player,Room,Known,Command),
    advance_match(Command,Session,Next,Events),
    count_intent(Next.brain.intent,Log,WithIntent),
    foldl(count_event,Events,WithIntent,Updated),
    run_match(Next,Known,Updated,End,Totals).

% 固定对手只使用规则允许的交互、公开地图和当前位置的视野。
scripted_action(W,P,Here,Visited,Action) :-
    extraction_point(W,Home,Exit), interaction_choices(W,player,Options),
    ( P.exited == true -> Action = wait
    ; P.stunned_until > W.tick -> Action = wait
    ; P.explored == true, (P.gold >= 12 ; W.tick >= 185) ->
        ( memberchk(option(extract,_,_,_),Options) -> Action = extract
        ; move_toward(P.at,Here,Home,Exit,Action) )
    ; member(option(Item,Type,_,_),Options), memberchk(Type,[coin,chest]) ->
        Action = Item
    ; visible_target(W,P.at,Target), point_room(Target,Room) ->
        move_toward(P.at,Here,Room,Target,Action)
    ; explore_target(W,Here,Visited,Room,Target) ->
        move_toward(P.at,Here,Room,Target,Action)
    ; P.explored == true ->
        ( Here == Home -> Action = extract ; move_toward(P.at,Here,Home,Exit,Action) )
    ; Action = wait ).

visible_target(W,At,Target) :-
    findall(Gap-Point, (loot_at(W,Point), visible(At,Point,W), distance(At,Point,Gap)), Loot),
    keysort(Loot,[_-Target|_]).

loot_at(W,At) :- member(pile(_,At,_),W.piles).
loot_at(W,At) :- member(chest(_,At,closed),W.chests).

explore_target(W,Here,Known,Room,At) :-
    findall(Len-R, (room(R,_), \+ spawn_room(W,_,R), \+ memberchk(R,Known),
                    plan_route(none,Here,R,Route,_), length(Route,Len)), Options),
    keysort(Options,[_-Room|_]), room_center(Room,At).

point_room(position(X,Y),Room) :- once(room_at(X,Y,Room)).

move_toward(_,Room,Room,position(X,Y),move(X,Y)) :- !.
move_toward(At,From,To,_,move(X,Y)) :-
    plan_route(none,From,To,[Next|_],_),
    crossing_target(From,Next,At,none,position(X,Y)).

count_intent(shop,Log,Next) :- !, count_intent(trade,Log,Next).
count_intent(fortune,Log,Next) :- !, count_intent(loot,Log,Next).
count_intent(stun,Log,Next) :- !, count_intent(combat,Log,Next).
count_intent(Intent,Log,Next) :-
    ( get_dict(Intent,Log.goals,Count) ->
        Value is Count+1, Next = Log.put(goals,Log.goals.put(Intent,Value))
    ; Next = Log ).

count_event(boss_hit(ai,Lost),Log,Next) :- !,
    Hits is Log.hits+1, Loss is Log.loss+Lost, Next = Log.put(_{hits:Hits,loss:Loss}).
count_event(opened(ai,trap(gold,Lost)),Log,Next) :- !,
    Loss is Log.loss+Lost, Next = Log.put(loss,Loss).
count_event(bought(ai,_,_,_),Log,Next) :- !, Trades is Log.trades+1, Next = Log.put(trades,Trades).
count_event(used_stun(ai,_),Log,Next) :- !, Uses is Log.stuns+1, Next = Log.put(stuns,Uses).
count_event(_,Log,Log).
