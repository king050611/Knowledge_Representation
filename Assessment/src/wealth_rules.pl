:- module(relic_rush_wealth_rules,
          [ new_state/3, resolve_wealth_round/6, wealth_rule/2, contestant/2,
            runner/3, interaction_choices/3, attack_check/3, visible/3,
            boss_eligible/2, boss_target/3, remaining/3 ]).

:- use_module(config, [game_parameter/2]).
:- use_module(world_map, [select_map/1, room/2, room_at/3, room_center/2, base/3,
                          within_sight/3, distance/3, safe_drop/2, passage/3]).
:- use_module(round_rules, [movement_step/5, travel_in_order/3]).
:- use_module(facilities, [attack_path/4, attack_reach/2]).
:- use_module(planner, [plan_route/5]).
:- use_module(library(random), [getrand/1, setrand/1, random_between/3, random_member/2,
                               random_permutation/2]).

wealth_rule(boss_speed, 9).
wealth_rule(boss_radius, 11).
wealth_rule(boss_stun, 10).
wealth_rule(boss_cooldown, 10).
wealth_rule(boss_drop_percent, 60).
wealth_rule(merchant_price, 3).
wealth_rule(vision_price, 2).
wealth_rule(vision_ticks, 30).
wealth_rule(steal_percent, 50).
wealth_rule(steal_fee_percent, 40).
wealth_rule(trap_stun, 6).
wealth_rule(trap_gold_percent, 30).
wealth_rule(attack_gold_percent, 25).
wealth_rule(ai_goal, 12).

contestant(player, ai).
contestant(ai, player).

new_state(Profile, Seed, State) :-
    once(select_map(Profile)),
    ( Seed == random -> random_between(0,2147483647,Chosen) ; integer(Seed), Chosen = Seed ),
    getrand(Previous),
    setup_call_cleanup(set_random(seed(Chosen)), initial_state(Profile, Chosen, State), setrand(Previous)).

initial_state(Profile, Seed, State) :-
    initial_runner(player, Player), initial_runner(ai, Ai),
    relocate(merchant, none, Merchant), relocate(thief, none, Thief),
    findall(Room, (room(Room,_), \+ base(_,Room,_)), Rooms),
    random_member(BossRoom, Rooms), room_center(BossRoom, BossAt),
    starting_loot(Rooms, Chests, Piles, NextPile),
    game_parameter(max_ticks, Limit), getrand(Random),
    State = wealth{profile:Profile, seed:Seed, tick:0, limit:Limit, status:running,
                   actors:[player-Player,ai-Ai], boss:boss{at:BossAt,target:none},
                   npcs:[merchant-Merchant,thief-Thief], chests:Chests, piles:Piles,
                   next_pile:NextPile, random:Random}.

initial_runner(Id, Runner) :-
    once(base(Id, _, At)), game_parameter(initial_gold, Gold),
    Runner = runner{at:At, gold:Gold, bag:[], profit:false, reach_until:0, sight_until:0,
                    stunned_until:0, immune_until:0, boss_until:0, attack_until:0,
                    explored:false, exited:false}.

starting_loot(Rooms, Chests, Piles, NextPile) :-
    length(Rooms, Count), BonusCount is Count//2,
    random_permutation(Rooms, Shuffled),
    length(DoubleChests, BonusCount), append(DoubleChests, _, Shuffled),
    maplist(room_chests(DoubleChests), Rooms, Groups), append(Groups, Chests),
    findall(Pile, (nth1(Key, Rooms, Room), starting_coins(Room, Key, Pile)), Piles),
    NextPile is Count+1.

room_chests(DoubleChests, Room, [First|More]) :-
    initial_chest(Room, 1, -18, First),
    ( memberchk(Room, DoubleChests) -> initial_chest(Room, 2, 18, Second), More = [Second]
    ; More = [] ).

initial_chest(Room, Slot, Offset, chest(Key, position(X,Y), closed)) :-
    atomic_list_concat([Room,Slot], '-', Key),
    room_center(Room, position(CX,CY)),
    random_between(-19,19,DX), random_between(-4,4,DY),
    X is CX+DX, Y is CY+Offset+DY.

starting_coins(Room, Key, pile(Key, position(X,Y), Gold)) :-
    room_center(Room, position(CX,Y)),
    random_between(-12,12,DX), X is CX+DX,
    random_between(1,2,Gold).

relocate(Kind, Previous, At) :-
    findall(Room, (room(Room,_), Room \== Previous), Choices),
    random_member(Room, Choices), room_center(Room, position(X,Y)),
    ( Kind == merchant -> PX is X-20 ; PX is X+20 ),
    At = position(PX,Y).

runner(State, Id, Runner) :- memberchk(Id-Runner, State.actors).

set_runner(State, Id, Runner, After) :-
    selectchk(Id-_, State.actors, Id-Runner, Actors),
    After = State.put(actors, Actors).

remaining(Tick, Until, Left) :- Left is max(0, Until-Tick).

at_room(position(X,Y), Room) :- once(room_at(X,Y,Room)).

visible(From, To, State) :-
    ( at_room(From,Room), at_room(To,Room) -> true
    ; game_parameter(vision_radius, Radius), within_sight(From,To,Radius) ),
    State.status == running.

interaction_choices(State, Id, Options) :-
    ( State.status == running, runner(State,Id,Runner), Runner.exited == false,
      State.tick >= Runner.stunned_until ->
        findall(Option, interaction(State,Id,Runner,Option), Options)
    ; Options = [] ).

interaction(State, Id, Runner, option(extract,extract,At,none)) :-
    Runner.explored == true, base(Id,Room,At), at_room(Runner.at,Room), State.status == running.
interaction(State, _, Runner, option(open(Key),chest,At,none)) :-
    member(chest(Key,At,closed), State.chests),
    game_parameter(interaction_radius, Radius), within_sight(Runner.at,At,Radius).
interaction(State, _, Runner, option(collect(Key),coin,At,none)) :-
    member(pile(Key,At,_), State.piles),
    game_parameter(pickup_radius, Radius), within_sight(Runner.at,At,Radius).
interaction(State, _, Runner, option(buy(fortune),fortune,At,Cost)) :-
    near_npc(State,merchant,Runner.at,At), wealth_rule(merchant_price,Cost).
interaction(State, _, Runner, option(buy(vision),vision,At,Cost)) :-
    near_npc(State,thief,Runner.at,At), wealth_rule(vision_price,Cost).
interaction(State, Id, Runner, option(buy(steal),steal,At,Fee)) :-
    near_npc(State,thief,Runner.at,At),
    contestant(Id, Other), runner(State,Other,Opponent), Opponent.exited == false,
    percentage(Runner.gold,steal_fee_percent,Fee).

near_npc(State, Kind, From, At) :-
    memberchk(Kind-At, State.npcs),
    game_parameter(trade_range, Radius), within_sight(From,At,Radius).

percentage(Gold, Rule, Amount) :-
    wealth_rule(Rule, Percent), Amount is Gold*Percent//100.

active(Runner, Tick) :- Runner.exited == false, Tick >= Runner.stunned_until.

attack_check(State, Id, Result) :-
    runner(State,Id,Actor), contestant(Id,Other), runner(State,Other,Target),
    ( Actor.exited == true -> Result = extracted
    ; State.tick < Actor.stunned_until -> Result = stunned
    ; State.tick < Actor.attack_until -> Result = attack_cooldown
    ; Target.exited == true -> Result = no_target
    ; reach_radius(State,Actor,Radius), attack_path(Actor.at,Target.at,Radius,Result) ).

reach_radius(State, Runner, Radius) :-
    remaining(State.tick, Runner.reach_until, Reach),
    attack_reach(gear([],Reach), Radius).

resolve_wealth_round(Before, Player, Ai, Boss, After, Events) :-
    Before.status == running,
    setup_call_cleanup(getrand(Previous),
        ( setrand(Before.random), once(wealth_round(Before,Player,Ai,Boss,Updated,Events)),
          getrand(Random), After = Updated.put(random,Random) ),
        setrand(Previous)).

wealth_round(Before, Player, Ai, Boss, After, Events) :-
    Tick is Before.tick+1,
    ( 1 is Tick mod 2 -> Ordered = [player-Player,ai-Ai] ; Ordered = [ai-Ai,player-Player] ),
    move_roles(Before,Ordered,Boss,Moved,TravelEvents),
    % 锁定撤离分数后，后续交易和攻击只作用于仍在地图上的角色。
    foldl(extraction(Before),Ordered,stage(Moved,[]),stage(Exited,ExitEvents)),
    foldl(resolve_action(Before),Ordered,stage(Exited,[]),stage(Acted,ActionEvents)),
    boss_phase(Before, Acted, Boss, Hunted, BossEvents),
    settlement(Hunted, Finished, ResultEvents),
    append([TravelEvents,ExitEvents,ActionEvents,BossEvents,ResultEvents],Events),
    After = Finished.

move_roles(Before, Ordered, hunt(Target,Step), Moved, Events) :-
    pairs_keys(Ordered, Priorities), append(Priorities,[boss],Order),
    findall(Id-Travel,
            ( member(Id-Action,Ordered), runner(Before,Id,Actor), Actor.exited == false,
              runner_proposal(Before,Actor,Action,Travel) ), Attempts),
    ( Step = move(Goal) ->
        wealth_rule(boss_speed,Speed), movement_step(Before.boss.at,Goal,Speed,BossAt,_)
    ; BossAt = Before.boss.at ),
    append(Attempts,[boss-travel(Before.boss.at,BossAt,none)],Proposals),
    include(on_map(Proposals),Order,Moving),
    travel_in_order(Moving,Proposals,Travel),
    memberchk(boss-travel(_,NewBoss,_),Travel),
    maplist(arrival(Travel),Before.actors,Actors),
    findall(rejected(Id,Reason),
            ( member(Id-travel(From,To,Blocked),Attempts), memberchk(Id-travel(_,End,_),Travel),
              ( Blocked \== none -> Reason = Blocked
              ; From == End, From \== To, Reason = collision ) ), Events),
    Tick is Before.tick+1,
    Moved = Before.put(_{actors:Actors, boss:boss{at:NewBoss,target:Target}, tick:Tick}).

on_map(Travel, Id) :- memberchk(Id-_,Travel).

runner_proposal(Before, Actor, move(Goal), travel(Actor.at,To,Blocked)) :- !,
    ( active(Actor,Before.tick) ->
        game_parameter(move_speed,Speed), movement_step(Actor.at,Goal,Speed,To,Blocked)
    ; To = Actor.at, Blocked = stunned ).
runner_proposal(_, Actor, _, travel(Actor.at,Actor.at,none)).

arrival(Travel, Id-Runner, Id-Next) :-
    ( memberchk(Id-travel(_,At,_),Travel) ->
        once(base(Id,Home,_)),
        ( at_room(At,Home) -> Explored = Runner.explored ; Explored = true ),
        Next = Runner.put(_{at:At,explored:Explored})
    ; Next = Runner ).

extraction(Before, Id-extract, stage(In,Events), stage(Out,Updated)) :- !,
    runner(Before,Id,Actor),
    ( Actor.exited == true -> Out = In, Result = rejected(Id,extracted)
    ; \+ active(Actor,Before.tick) -> Out = In, Result = rejected(Id,stunned)
    ; Actor.explored == true, once(base(Id,Room,_)), at_room(Actor.at,Room) ->
        set_runner(In,Id,Actor.put(exited,true),Out), Result = extracted(Id,Actor.gold)
    ; Out = In, Result = rejected(Id,no_exit) ),
    append(Events,[Result],Updated).
extraction(_, _, Stage, Stage).

resolve_action(Before, Id-Action, stage(In,Events), stage(Out,Updated)) :-
    ( memberchk(Action,[wait,extract]) ; Action = move(_) ), !,
    ( Action = move(_), runner(Before,Id,Actor), Actor.exited == true ->
        append(Events,[rejected(Id,extracted)],Updated)
    ; Updated = Events ),
    Out = In.
resolve_action(Before, Id-Action, stage(In,Events), stage(Out,Updated)) :-
    runner(Before,Id,Actor),
    ( Actor.exited == true -> Out = In, Result = rejected(Id,extracted)
    ; \+ active(Actor,Before.tick) -> Out = In, Result = rejected(Id,stunned)
    ; perform(Action,Id,Before,In,Out,Result) ),
    append(Events,[Result],Updated).

perform(open(Key), Id, Before, In, Out, Result) :- !,
    ( accessible(Before,Id,open(Key)), selectchk(chest(Key,At,closed),In.chests,chest(Key,At,open),Chests) ->
        random_between(1,10,Roll), chest_reward(Roll,Id,In.put(chests,Chests),Out,Reward),
        Result = opened(Id,Reward)
    ; Out = In, Result = rejected(Id,no_chest) ).
perform(collect(Key), Id, Before, In, Out, Result) :- !,
    ( accessible(Before,Id,collect(Key)), selectchk(pile(Key,_,Coins),In.piles,Piles) ->
        add_gold(In.put(piles,Piles),Id,Coins,Out), Result = collected(Id,Coins)
    ; Out = In, Result = rejected(Id,no_coin) ).
perform(buy(Product), Id, Before, In, Out, Result) :- !,
    purchase(Product,Id,Before,In,Out,Result).
perform(use(Potion), Id, Before, In, Out, Result) :- !,
    runner(In,Id,Actor),
    ( selectchk(Potion,Actor.bag,Bag), apply_potion(Potion,Id,Before,In,Actor.put(bag,Bag),Out) ->
        Result = used(Id,Potion)
    ; Out = In, Result = rejected(Id,no_potion) ).
perform(attack, Id, Before, In, Out, Result) :- !,
    attack_check(Before,Id,Check), contestant(Id,Other), runner(In,Other,Target),
    ( Check \== ready -> Out = In, Result = rejected(Id,Check)
    ; Target.exited == true -> Out = In, Result = rejected(Id,no_target)
    ; runner(In,Id,Actor),
      game_parameter(attack_cooldown_ticks,Cooldown), Ready is In.tick+Cooldown,
      set_runner(In,Id,Actor.put(attack_until,Ready),Spent),
      percentage(Target.gold,attack_gold_percent,Loss),
      game_parameter(stun_ticks,Duration),
      add_gold(Spent,Other,-Loss,Reduced),
      stun(Reduced,Other,Before.tick,Duration,Hit),
      add_pile(Hit,Target.at,Loss,Out),
      Result = hit(Id,Other,Loss) ).
perform(_, Id, _, State, State, rejected(Id,invalid_command)).

accessible(State, Id, Action) :-
    interaction_choices(State,Id,Options), memberchk(option(Action,_,_,_),Options).

chest_reward(Roll, Id, In, Out, coins(Gain)) :- Roll =< 5, !,
    random_between(3,8,Gold), runner(In,Id,Actor),
    ( Actor.profit == true -> Gain is Gold*2 ; Gain = Gold ),
    Balance is Actor.gold+Gain,
    set_runner(In,Id,Actor.put(_{gold:Balance,profit:false}),Out).
chest_reward(Roll, Id, In, Out, Reward) :- Roll =< 8, !,
    random_member(Potion,[fortune,stun,reach]), runner(In,Id,Actor),
    ( bag_space(Actor) -> give_potion(In,Id,Potion,Out), Reward = potion(Potion)
    ; add_pile(In,Actor.at,1,Out), Reward = full_bag ).
chest_reward(9, Id, In, Out, trap(gold,Loss)) :- !,
    runner(In,Id,Actor), percentage(Actor.gold,trap_gold_percent,Computed),
    Loss is min(Actor.gold,max(1,Computed)), add_gold(In,Id,-Loss,Out).
chest_reward(_, Id, In, Out, trap(stun,Ticks)) :-
    wealth_rule(trap_stun,Duration), Previous is In.tick-1,
    stun(In,Id,Previous,Duration,Out),
    runner(Out,Id,Actor), remaining(In.tick,Actor.stunned_until,Ticks).

bag_space(Actor) :- game_parameter(inventory_capacity, Size), length(Actor.bag, Count), Count < Size.
give_potion(State, Id, Potion, Out) :-
    runner(State,Id,Actor), set_runner(State,Id,Actor.put(bag,[Potion|Actor.bag]),Out).

apply_potion(fortune, Id, _, In, Actor, Out) :-
    set_runner(In,Id,Actor.put(profit,true),Out).
apply_potion(reach, Id, _, In, Actor, Out) :-
    game_parameter(reach_potion_ticks,Ticks), Until is In.tick+Ticks,
    set_runner(In,Id,Actor.put(reach_until,Until),Out).
apply_potion(stun, Id, Before, In, Actor, Out) :-
    contestant(Id,Other), runner(In,Other,Target), Target.exited == false,
    game_parameter(stun_potion_ticks,Ticks),
    set_runner(In,Id,Actor,Used), stun(Used,Other,Before.tick,Ticks,Out).

purchase(Product, Id, Before, In, Out, Result) :-
    ( service(Product,Kind), runner(Before,Id,Actor),
      near_npc(Before,Kind,Actor.at,At), memberchk(Kind-At,In.npcs) ->
        deal(Product,Id,In,Traded,Result),
        ( Result = bought(_,_,_,_) ->
            at_room(At,Room), relocate(Kind,Room,Next),
            selectchk(Kind-At,Traded.npcs,Kind-Next,Npcs),
            Out = Traded.put(npcs,Npcs)
        ; Out = Traded )
    ; Out = In, Result = rejected(Id,no_service) ).

service(fortune, merchant).
service(vision, thief).
service(steal, thief).

deal(fortune, Id, In, Out, Result) :-
    runner(In,Id,Actor), wealth_rule(merchant_price,Price),
    ( Actor.gold < Price -> Out = In, Result = rejected(Id,insufficient_gold)
    ; \+ bag_space(Actor) -> Out = In, Result = rejected(Id,bag_full)
    ; add_gold(In,Id,-Price,Paid), give_potion(Paid,Id,fortune,Out),
      Result = bought(Id,fortune,Price,0) ).
deal(vision, Id, In, Out, Result) :-
    runner(In,Id,Actor), wealth_rule(vision_price,Price),
    ( Actor.gold < Price -> Out = In, Result = rejected(Id,insufficient_gold)
    ; wealth_rule(vision_ticks,Duration), Until is In.tick+Duration, Gold is Actor.gold-Price,
      set_runner(In,Id,Actor.put(_{gold:Gold,sight_until:Until}),Out),
      Result = bought(Id,vision,Price,0) ).
deal(steal, Id, In, Out, Result) :-
    runner(In,Id,Actor), contestant(Id,Other), runner(In,Other,Target),
    percentage(Actor.gold,steal_fee_percent,Fee), percentage(Target.gold,steal_percent,Stolen),
    ( ( Target.exited == true ; Stolen =:= 0 ) -> Out = In, Result = rejected(Id,nothing_to_steal)
    ; add_gold(In,Other,-Stolen,Debited),
      Delta is Stolen-Fee, add_gold(Debited,Id,Delta,Out),
      Result = bought(Id,steal,Fee,Stolen) ).

add_gold(In, Id, Delta, Out) :-
    runner(In,Id,Actor), Gold is Actor.gold+Delta,
    set_runner(In,Id,Actor.put(gold,Gold),Out).

add_pile(In, At, Gold, Out) :-
    ( Gold =:= 0 -> Out = In
    ; safe_drop(At,Position), Key = In.next_pile, Next is Key+1,
      Out = In.put(_{piles:[pile(Key,Position,Gold)|In.piles],next_pile:Next}) ).

stun(In, Id, BeforeTick, Duration, Out) :-
    runner(In,Id,Actor),
    ( BeforeTick >= Actor.immune_until ; BeforeTick < Actor.stunned_until ), !,
    stun_runner(In,Id,Actor,Duration,Out).
stun(In, _, _, _, In).

stun_runner(In, Id, Actor, Duration, Out) :-
    Until is max(Actor.stunned_until,In.tick+Duration),
    game_parameter(stun_immunity_ticks,Immunity), Immune is Until+Immunity,
    ( In.tick < Actor.boss_until ->
        wealth_rule(boss_cooldown,Cooldown), BossUntil is max(Actor.boss_until,Until+Cooldown)
    ; BossUntil = Actor.boss_until ),
    set_runner(In,Id,Actor.put(_{stunned_until:Until,immune_until:Immune,boss_until:BossUntil}),Out).

boss_eligible(State, Id) :-
    member(Id-Actor,State.actors), Actor.exited == false, State.tick >= Actor.boss_until.

boss_target(State, Prior, Target) :-
    ( boss_eligible(State,Prior), \+ returned_to_hunt(State) -> Target = Prior
    ; findall(Distance-Id,
              ( boss_eligible(State,Id), runner(State,Id,Actor), hunt_distance(State.boss.at,Actor.at,Distance) ),
              Choices),
      ( keysort(Choices,[_-Target|_]) -> true ; Target = none ) ).

returned_to_hunt(State) :-
    member(_-Runner,State.actors), Runner.exited == false,
    Runner.boss_until > 0, Runner.boss_until =:= State.tick.

hunt_distance(From, To, Score) :-
    at_room(From,Here), at_room(To,Goal), plan_route(none,Here,Goal,Route,_),
    route_distance(Route,Here,From,To,Score).

route_distance([], _, From, To, Score) :- axial_distance(From,To,Score).
route_distance([Next|Rest], Here, From, To, Score) :-
    once(passage(Here,Next,doorway(Axis,Fixed,Low,High))), Mid is (Low+High)/2,
    ( Axis == x -> Door = position(Fixed,Mid) ; Door = position(Mid,Fixed) ),
    axial_distance(From,Door,Leg), route_distance(Rest,Next,Door,To,Remaining),
    Score is Leg+Remaining.

axial_distance(position(X,Y), position(A,B), Distance) :- Distance is abs(X-A)+abs(Y-B).

boss_phase(Before, In, hunt(Locked,_), Out, Events) :-
    ( Locked \== none, boss_attack_target(Before,In,Locked,Target,Actor) ->
        percentage(Actor.gold,boss_drop_percent,Loss), add_gold(In,Target,-Loss,Reduced),
        runner(Reduced,Target,Debited), wealth_rule(boss_stun,Stun),
        stun_runner(Reduced,Target,Debited,Stun,Stunned),
        runner(Stunned,Target,Disabled), wealth_rule(boss_cooldown,Cooldown),
        Protected is Disabled.stunned_until+Cooldown,
        set_runner(Stunned,Target,Disabled.put(boss_until,Protected),Immunity),
        add_pile(Immunity,Actor.at,Loss,Dropped),
        boss_target(Dropped,none,Next),
        Out = Dropped.put(boss,Dropped.boss.put(target,Next)),
        Events = [boss_hit(Target,Loss)]
    ; Out = In, Events = [] ).

boss_attack_target(Before, In, Locked, Target, Actor) :-
    ( boss_attackable(Before,In,Locked,Actor) -> Target = Locked
    ; findall(Gap-Id-Runner,
              ( boss_attackable(Before,In,Id,Runner), distance(In.boss.at,Runner.at,Gap) ),
              Nearby),
      keysort(Nearby,[_-Target-Actor|_]) ).

boss_attackable(Before, In, Id, Runner) :-
    boss_eligible(Before,Id), runner(In,Id,Runner), Runner.exited == false,
    wealth_rule(boss_radius,Radius), within_sight(In.boss.at,Runner.at,Radius).

settlement(In, Out, Events) :-
    runner(In,player,Player), runner(In,ai,Ai),
    ( In.tick >= In.limit ; Player.exited == true, Ai.exited == true ), !,
    winner(Player,Ai,Status),
    Out = In.put(status,Status), Events = [settled(Status)].
settlement(State, State, []).

winner(Player,Ai,Status) :-
    ( Player.exited == true, Ai.exited == true ->
        compare(Order,Player.gold,Ai.gold), ranking(Order,Status)
    ; Player.exited == true -> Status = won(player)
    ; Ai.exited == true -> Status = won(ai)
    ; Status = draw ).

ranking(>, won(player)).
ranking(<, won(ai)).
ranking(=, draw).
