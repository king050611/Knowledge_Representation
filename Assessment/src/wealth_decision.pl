:- module(relic_rush_wealth_decision, [profile/1, decide/6, assess_risk/2, threat/3, risk_way/5, hold_margin/1]).

:- use_module(config, [game_parameter/2]).
:- use_module(wealth_rules, [wealth_rule/2]).
:- use_module(world_map, [room/2, position_room/2, room_center/2, connected/2, distance/3, passage/3]).
:- use_module(planner, [plan_route/5]).
:- use_module(library(heaps)).
:- use_module(library(pairs), [pairs_values/2]).
:- table room_route/3.

profile(baseline).
profile(greedy).
profile(hunter).
profile(survivor).

hold_margin(0.32).

weights(greedy,   1.8,1.0,0.8,0.9,1.0).
weights(hunter,   1.35,0.95,1.8,1.0,1.0).
weights(survivor, 1.3,1.0,1.05,2.0,1.4).

decide(Profile, B, Held, Decision, Candidates, Reason) :-
    V = B.view,
    Home = V.exit_room, At = V.exit_at, travel_time(V.me.at,At,HomeEta),
    Available is V.limit-V.tick,
    ( V.me.exited == true -> Choice = wait, Reason = extracted, Candidates = []
    ; V.tick < V.me.stunned_until -> Choice = wait, Reason = stunned, Candidates = []
    ; Available > 2, Emergency = job(survive,_,stun_boss,_),
      candidate(B,HomeEta,Emergency,_) ->
        Choice = Emergency, Reason = critical_threat, Candidates = []
    ; V.me.explored == true, Available =< HomeEta+24 ->
        Choice = job(extract,Home,urgent_exit,[step(extract,At)]), Reason = deadline, Candidates = []
    ; findall(ranked(Score,Job,Factors),
              ( candidate(B,HomeEta,Job,Factors), eligible_goal(B,Job),
                score(Profile,B,Job,Factors,Score) ), Scored),
      best_options(Scored,Candidates),
      select_job(Candidates,Held,B,Choice,Reason)
    ),
    Decision = Choice.

best_options(Scored, Ordered) :-
    findall(key(N,Job)-Entry,
            ( member(Entry,Scored), Entry = ranked(Score,Job,_), N is -Score ), Keys),
    keysort(Keys,Sorted), pairs_values(Sorted,Ordered).

select_job([], _, _, wait, no_opportunity).
select_job([ranked(Top,Best,Factors)|Rest], Held, B, Choice, Reason) :-
    ( threat(B,B.view.room,critical),
      member(ranked(_,Escape,_),[ranked(Top,Best,Factors)|Rest]), Escape = job(survive,_,_,_) ->
        Choice = Escape, Reason = critical_threat
    ; B.feedback = failed(_) -> Choice = Best, Reason = action_failed
    ; Held \== none, member(ranked(Kept,Held,_),[ranked(Top,Best,Factors)|Rest]), hold_margin(Margin), Top-Kept =< Margin ->
        Choice = Held, Reason = retained_goal
    ; Choice = Best,
      ( Held \== none, \+ member(ranked(_,Held,_),Rest), Held \== Best ->
          Reason = target_changed
      ; Reason = highest_utility ) ).

candidate(B, _, job(loot,Room,Id,[step(collect(Id),At)]), values(Gold,0,0,Risk,Time)) :-
    member(fact(coin(Id,At,Gold),Tick),B.stock), B.view.tick-Tick =< 55,
    destination(B,At,Room,Time,Risk).
candidate(B, _, job(loot,Room,Id,[step(open(Id),At)]), values(Gain,1,0,Risk,Time)) :-
    member(fact(chest(Id,At,closed),_),B.stock),
    destination(B,At,Room,Time,RoomRisk),
    chest_risk(B,At,RoomRisk,Risk),
    ( B.view.me.profit == true -> Gain = 5.5 ; Gain = 3.5 ).
candidate(B, _, job(loot,Room,Id,[step(use(fortune),From),step(open(Id),At)]),
          values(5.5,1,0,Risk,Time)) :-
    B.view.me.profit == false, memberchk(fortune,B.view.me.bag), From = B.view.me.at,
    member(fact(chest(Id,At,closed),_),B.stock),
    destination(B,At,Room,Travel,RoomRisk), chest_risk(B,At,RoomRisk,Risk), Time is Travel+1.
candidate(B, _, job(explore,Room,Room,[step(explore,At)]), values(0,4.5,0,Risk,Time)) :-
    room(Room,_), \+ memberchk(Room,B.view.spawn_rooms), \+ memberchk(Room,B.visited),
    room_center(Room,At), destination(B,At,Room,Time,Risk).
candidate(B, _, job(trade,Room,Service,[step(buy(Service),At)]), values(Gain,Info,Win,Risk,Time)) :-
    member(fact(npc(Kind,At),Tick),B.stock), B.view.tick-Tick =< 24,
    trade_value(B,Kind,Service,Gain,Info,Win),
    destination(B,At,Room,Time,Risk).
candidate(B, _, job(trade,Room,fortune(Id),Steps), values(8,1,2,Risk,Time)) :-
    trade_value(B,merchant,fortune,_,_,_), member(fact(npc(merchant,At),Tick),B.stock),
    B.view.tick-Tick =< 24, destination(B,At,Room,ToShop,ShopRisk),
    member(fact(chest(Id,Chest,closed),_),B.stock),
    position_room(Chest,ChestRoom), travel_time(At,Chest,ToChest),
    ToChest =< 45,
    risk_level(B,ChestRoom,ChestRisk), Time is ToShop+ToChest+2, Risk is max(ShopRisk,ChestRisk),
    Steps = [step(buy(fortune),At),step(use(fortune),At),step(open(Id),Chest)].
candidate(B, _, job(combat,Room,ambush,[step(use(stun,opponent),At)]), values(1,0,Win,Risk,1)) :-
    V = B.view, Room = V.room, At = V.me.at, memberchk(opponent,V.stun_targets),
    V.player = seen(Enemy,0), V.boss = seen(BossAt,player,0),
    wealth_rule(boss_radius,Radius), wealth_rule(boss_speed,Speed),
    walking_distance(BossAt,Enemy,Distance), Distance =< Radius+Speed,
    estimate_enemy(B,Estimate), Win is min(14,11.5+Estimate), risk_level(B,Room,Risk).
candidate(B, _, job(combat,Gate,intercept,[step(explore,At)]), values(0,2,Win,Risk,Time)) :-
    B.player_history = last(seen(Seen,Stun),Tick,vector(DX,DY)), B.view.tick-Tick =< 6,
    position_room(Seen,Here), Home = B.view.exit_room, B.view.exit_at = position(HX,HY),
    Seen = position(X,Y), DX*(HX-X)+DY*(HY-Y) > 0,
    room_route(Here,Home,Route), nth1(Index,Route,Gate), Index =< 3,
    Gate \== B.view.room, \+ memberchk(Gate,B.view.spawn_rooms),
    room_center(Gate,At), travel_time(Seen,At,EnemyTime),
    destination(B,At,Gate,Time,Risk),
    Arrival is EnemyTime+Stun-(B.view.tick-Tick),
    Time+1 < Arrival, Arrival-Time =< 14, Time < 23,
    % Contest known loot near the exit route or exploit a visible Minotaur chase.
    ( B.view.stun_targets \== [], B.view.boss = seen(_,player,0) -> Win = 10
    ; member(fact(coin(_,Coin,_),_),B.stock), position_room(Coin,Gate) -> Win = 7 ),
    Risk < 5.
candidate(B, _, job(combat,Room,contest(Id),[step(collect(Id),At)]),
          values(Gain,0,Win,Risk,Time)) :-
    B.view.player = seen(Enemy,0), member(fact(coin(Id,At,Amount),_),B.stock), Amount >= 3,
    position_room(Enemy,Room), destination(B,At,Room,Time,Risk),
    travel_time(Enemy,At,EnemyTime), EnemyTime < 7, Time =< EnemyTime+1,
    Gain is Amount*0.55, Win is min(7,1.2*Amount), Risk < 5.
candidate(B, _, job(survive,Room,stun_boss,[step(use(stun,boss),At)]), values(0,0,12,0,1)) :-
    V = B.view, Room = V.room, At = V.me.at, memberchk(boss,V.stun_targets),
    V.boss = seen(_,ai,0), threat(B,Room,critical).
candidate(B, _, job(survive,Room,Room,[step(explore,At)]), values(0,1,Win,Risk,Time)) :-
    V = B.view, risk_level(B,V.room,Here), Here >= 5,
    connected(V.room,Room), room_center(Room,At), destination(B,At,Room,Time,Risk),
    Risk < Here, Win is Here+3.
candidate(B, Eta, job(extract,Home,home,[step(extract,At)]), values(0,0,Win,Risk,Eta)) :-
    V = B.view, V.me.explored == true, Home = V.exit_room, At = V.exit_at,
    risk_level(B,Home,Risk), risk_level(B,V.room,CurrentDanger),
    estimate_enemy(B,Enemy),
    Known is min(32,V.me.gold), Lead is min(6,max(0,V.me.gold-Enemy)),
    Remaining is V.limit-V.tick-Eta, Urgency is max(0, 7-Remaining/9),
    Win is Known/3+Lead+Urgency+CurrentDanger*Known/22+max(0,V.me.gold-16)/3.

chest_risk(B,At,RoomRisk,Risk) :-
    ( B.view.player = seen(Enemy,_), distance(Enemy,At,Gap), Gap < 30 -> Race = 1 ; Race = 0 ),
    Risk is RoomRisk+1+Race.

trade_value(B,merchant,fortune,2,0,1) :-
    V = B.view, wealth_rule(merchant_price,Price), V.me.gold >= Price, V.me.profit == false, \+ memberchk(fortune,V.me.bag),
    game_parameter(inventory_capacity,Capacity), length(V.me.bag,Size), Size < Capacity,
    member(fact(chest(_,_,closed),_),B.stock).
trade_value(B,thief,vision,0,4,2) :-
    V = B.view, wealth_rule(vision_price,Price), V.me.gold >= Price, V.me.sight_until =< V.tick,
    V.boss == unknown, V.limit-V.tick > 25.
trade_value(B,thief,steal,Gain,0,Win) :-
    V = B.view, V.player \== retired, V.me.gold >= 2,
    estimate_enemy(B,Enemy), Fee is V.me.gold*0.4, Theft is Enemy*0.5,
    Gain is Theft-Fee, Gain > 1, Win is min(5,Theft/2).

% Estimate opponent wealth from elapsed time, sightings and trade feedback.
estimate_enemy(B, Estimate) :-
    V = B.view, ( B.player_history = last(_,_,_) -> Bonus = 2 ; Bonus = 0 ),
    Estimate is min(14, max(1,1+V.tick/16+Bonus-3*B.steals)).

destination(B,At,Room,Time,Risk) :-
    position_room(At,Room), V = B.view, travel_time(V.me.at,At,Time),
    Time+1 < V.limit-V.tick, risk_level(B,Room,Risk).

travel_time(From,To,Time) :-
    walking_distance(From,To,Distance), game_parameter(move_speed,Speed),
    Time is Distance/Speed.

walking_distance(From,To,Distance) :-
    position_room(From,Here), position_room(To,Goal), room_route(Here,Goal,Route),
    room_distance(From,Here,Route,To,Distance).

room_distance(At,_,[],To,Distance) :- distance(At,To,Distance).
room_distance(At,Here,[Hop|Route],To,Distance) :-
    door_center(Here,Hop,Door), distance(At,Door,Gap),
    room_distance(Door,Hop,Route,To,Rest),
    Distance is Gap+Rest+5.

:- table door_center/3.
door_center(From,To,Point) :-
    once(passage(From,To,doorway(Axis,Fixed,Low,High))),
    Middle is (Low+High)/2,
    ( Axis == x -> Point = position(Fixed,Middle) ; Point = position(Middle,Fixed) ).

room_route(Start,Goal,Route) :- plan_route(none,Start,Goal,Route,_).

threat(B, Room, Level) :-
    risk_level(B,Room,Risk),
    ( Risk >= 8 -> Level = critical ; Risk >= 5 -> Level = high
    ; Risk >= 3 -> Level = medium ; Risk >= 1 -> Level = unknown ; Level = low ).

assess_risk(Belief,Updated) :-
    findall(Room-Risk,(room(Room,_),infer_risk(Belief,Room,Risk)),Values),
    dict_pairs(RiskMap,risk,Values),
    Updated = Belief.put(risks,RiskMap).

risk_level(B,Room,Risk) :-
    ( get_dict(risks,B,Map) -> get_dict(Room,Map,Risk)
    ; infer_risk(B,Room,Risk) ).

infer_risk(B, Room, Risk) :-
    V = B.view,
    ( V.me.boss_until > V.tick -> Risk = 0
    ; boss_evidence(B,Sighting,Age), Age =< 12 ->
        Sighting = seen(At,Target,Stun),
        ( V.room == Room -> Focus = V.me.at ; room_center(Room,Focus) ),
        wealth_rule(boss_speed,Speed), wealth_rule(boss_radius,Radius),
        ( walking_distance(At,Focus,Gap) -> ETA is max(0,(Gap-Radius)/Speed) ; ETA = 50 ),
        findall(Next,connected(Room,Next),Exits), length(Exits,ExitCount),
        Danger is max(0,9-ETA-Age/2-Stun), GoldFactor is min(2,V.me.gold/10),
        ( Target == player -> Offset = 3 ; Offset = 0 ),
        ( ExitCount =< 1, Danger >= 2 -> Trapped = 1 ; Trapped = 0 ),
        ( Danger > 0 -> Risk is max(0,Danger+GoldFactor+Trapped-Offset) ; Risk = 0 )
    ; Risk = 2 ).

boss_evidence(B, Current, 0) :- Current = B.view.boss, Current \== unknown, !.
boss_evidence(B, Current, Age) :- B.boss_history = last(Current,Tick,_), Age is B.view.tick-Tick.

eligible_goal(B, job(Class,Room,Id,_)) :-
    \+ ( get_dict(retry,B,retry(Class,Room,Id,Until)), B.view.tick < Until ).

score(Profile,B,job(Class,_,_,_),values(G,I,P,R,T),Score) :-
    V = B.view, weights(Profile,WG,WI,WP,WR,WT),
    strategic_adjustment(Profile,B,Class,Adjustment),
    ThreatFactor is min(2,1+V.me.gold/20),
    TimeFactor is 1+max(0,1-(V.limit-V.tick)/90),
    PoorFactor is 1+max(0,1-V.me.gold/10)*0.25,
    Score is WG*PoorFactor*min(1,G/8)+WI*min(1,I/5)+WP*min(1,P/14)
             - WR*ThreatFactor*min(1,R/10)-WT*TimeFactor*min(1,T/45)+Adjustment.

strategic_adjustment(Profile,B,extract,Bonus) :-
    exit_reserve(Profile,Reserve), estimate_enemy(B,Enemy),
    Lead is B.view.me.gold-max(Reserve,Enemy+2),
    Bonus is min(0.72,max(0,0.40+Lead/18)), !.
strategic_adjustment(_,_,_,0).

exit_reserve(greedy,22).
exit_reserve(hunter,16).
exit_reserve(survivor,12).

risk_way(B, Start, Goal, Route, Cost) :-
    empty_heap(Empty), add_to_heap(Empty,0,node(Start,[]),Queue),
    dijkstra(Queue,[],B,Goal,Reversed,Cost), reverse(Reversed,Route).

dijkstra(Queue, Seen, B, Goal, Route, Cost) :-
    get_from_heap(Queue,Distance,node(Room,Path),Rest),
    ( memberchk(Room,Seen) -> dijkstra(Rest,Seen,B,Goal,Route,Cost)
    ; Room == Goal -> Route = Path, Cost = Distance
    ; findall(Next,connected(Room,Next),Neighbors),
      foldl(queue_edge(B,Distance,Path),Neighbors,Rest,Updated),
      dijkstra(Updated,[Room|Seen],B,Goal,Route,Cost) ).

queue_edge(B, Distance, Path, Next, In, Out) :-
    risk_level(B,Next,Risk),
    ( memberchk(Next,B.visited) -> Unknown = 0 ; Unknown = 2 ),
    Cost is Distance+10+3*Risk+Unknown,
    add_to_heap(In,Cost,node(Next,[Next|Path]),Out).
