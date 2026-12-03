:- module(relic_rush_trade, [initial_trade/1, initial_trade/2, trade_turn/6, trade_turn/5, trade_view/3, locked_room/2,
                            merchant_status/4]).

:- use_module(config, [game_parameter/2]).
:- use_module(roster, [turn_order/3]).
:- use_module(world_map, [npc/3, within_sight/3, room_at/3]).
:- use_module(facilities, [action_target/3, target_fixture/6]).

initial_trade(Trade) :- initial_trade([player,ai], Trade).
initial_trade(Actors, trade{balances:Balances, stock:[reach-2,stun-1], lock:none}) :-
    game_parameter(initial_gold, Gold),
    findall(Actor-Gold, member(Actor,Actors), Balances).

% Transactions run after movement and relic interactions, before environment changes.
trade_turn(Before, Player, Ai, After, Final, Events) :-
    trade_turn(Before, [player-Player,ai-Ai], After, Final, Events).

trade_turn(Before, Actions, After, Final, Events) :-
    ( get_dict(trade, Before, Trade) ->
        expire_lock(After, Trade, CurrentTrade),
        Current = After.put(trade, CurrentTrade),
        ( After.status = won(_) -> Final = Current, Events = []
        ; turn_order(Before, After.tick, Order),
          trade_actions(Order, Actions, Before, Current, Final, Events) )
    ; Final = After,
      findall(rejected(Role,trade_unavailable),
              ( member(Role-Action,Actions), trade_action(Action) ), Events) ).

trade_actions([], _, _, State, State, []).
trade_actions([Actor|Rest], Actions, Before, In, Out, Events) :-
    ( memberchk(Actor-Action, Actions) -> transact(Actor-Action, Before, In, Next, First)
    ; Next = In, First = [] ),
    trade_actions(Rest, Actions, Before, Next, Out, Later),
    append(First, Later, Events).

transact(Actor-Action, Before, In, Out, Events) :-
    ( trade_action(Action) ->
        memberchk(Actor-actor(Position,Stun), Before.actors),
        ( Stun > 0 -> Out = In, Events = [rejected(Actor,stunned)]
        ; execute(Action, Actor, Position, Before, In, Out, Events) )
    ; Out = In, Events = [] ).

trade_action(Action) :- action_target(Action, take_coin, _).
trade_action(buy(_)).

expire_lock(After, Trade, Updated) :-
    ( Trade.lock = lock(_,_,At,Until), After.status == running,
      After.tick < Until, After.treasure = ground(At,_) -> Updated = Trade
    ; Updated = Trade.put(lock,none) ).

execute(Action, Actor, Position, Before, In, Out, Events) :-
    action_target(Action, take_coin, Target), !,
    game_parameter(pickup_radius, Radius),
    ( target_fixture(Target, Position, Radius, Before.fixtures, coin, fixture(Id,coin,_)) ->
        ( memberchk(Id, In.consumed) -> Out = In, Events = [rejected(Actor,coin_contested)]
        ; game_parameter(coin_reward, Amount), balance_delta(Actor, Amount, In.trade, Trade),
          Out = In.put(_{trade:Trade, consumed:[Id|In.consumed]}),
          Events = [coin_taken(Actor,Amount)] )
    ; Out = In, Events = [rejected(Actor,no_coin)] ).
execute(buy(intel), Actor, Position, Before, In, Out, Events) :- !,
    intel_result(Actor, Position, Before, In, Out, Events).
execute(buy(Product), Actor, Position, _, In, Out, Events) :-
    Trade = In.trade, memberchk(Actor-Gold,Trade.balances),
    memberchk(Actor-gear(Bag,Reach), In.equipment),
    ( \+ near_service(merchant, Position) -> Result = merchant_out_of_range
    ; \+ memberchk(Product-_, Trade.stock) -> Result = unknown_product
    ; memberchk(Product-Count0, Trade.stock), game_parameter(price(Product),Price0),
      merchant_status(Bag, Gold, offer{stock:Count0,price:Price0}, Result) ),
    ( Result == ready ->
        game_parameter(price(Product),Price), Debit is -Price,
        balance_delta(Actor, Debit, Trade, Paid),
        select(Product-Count, Paid.stock, Product-Remaining, Stock), Remaining is Count-1,
        select(Actor-gear(Bag,Reach), In.equipment, Actor-gear([Product|Bag],Reach), Equipment),
        Out = In.put(_{equipment:Equipment,trade:Paid.put(stock,Stock)}),
        Events = [bought(Actor,Product)]
    ; Out = In, Events = [rejected(Actor,Result)] ).

merchant_status(Bag, Gold, Offer, Status) :-
    game_parameter(inventory_capacity, Capacity), length(Bag, Size),
    ( Offer.stock =:= 0 -> Status = sold_out
    ; Size >= Capacity -> Status = bag_full
    ; Gold < Offer.price -> Status = insufficient_gold
    ; Status = ready ).

near_service(Service, Position) :-
    npc(Service, _, At), game_parameter(trade_range, Radius), within_sight(Position, At, Radius).

intel_result(Actor, Position, Before, In, Out, Events) :-
    Trade = In.trade, memberchk(Actor-Gold, Trade.balances),
    game_parameter(price(intel), Price),
    ( \+ near_service(thief, Position) -> Result = thief_out_of_range
    ; Trade.lock \== none -> Result = intel_unavailable
    ; \+ same_ground(Before, In, _, _) -> Result = intel_unavailable
    ; Gold < Price -> Result = insufficient_gold
    ; Result = ok ),
    ( Result == ok ->
        same_ground(Before, In, At, Room),
        game_parameter(intel_lock_ticks, Duration), Until is In.tick+Duration,
        Debit is -Price, balance_delta(Actor, Debit, Trade, Paid),
        Out = In.put(trade, Paid.put(lock,lock(Actor,Room,At,Until))),
        Events = [intel_bought(Actor)]
    ; Out = In, Events = [rejected(Actor,Result)] ).

same_ground(Before, After, At, Room) :-
    After.status == running,
    Before.treasure = ground(At,_), After.treasure = ground(At,_),
    At = position(X,Y), once(room_at(X,Y,Room)).

balance_delta(Actor, Delta, Trade, Updated) :-
    select(Actor-Amount, Trade.balances, Actor-Next, Balances),
    Next is Amount+Delta, Next >= 0,
    Updated = Trade.put(balances,Balances).

trade_view(Actor, State, View) :-
    ( get_dict(trade, State, Trade) ->
        memberchk(Actor-Gold, Trade.balances),
        memberchk(Actor-actor(Position,Stun), State.actors),
        findall(Kind, near_service(Kind,Position), Near),
        ( memberchk(merchant,Near) ->
            findall(offer{product:Product,price:Price,stock:Count},
                    ( member(Product-Count,Trade.stock), game_parameter(price(Product),Price) ), Offers)
        ; Offers = [] ),
        ( Stun > 0 -> Ready = [] ; Ready = Near ),
        private_intel(Actor, State.tick, Trade.lock, Intel),
        View = trade_view{gold:Gold,services:Near,ready:Ready,offers:Offers,intel:Intel}
    ; View = trade_view{gold:0,services:[],ready:[],offers:[],intel:none} ).

private_intel(Actor, Tick, lock(Actor,Room,At,Until), intel(Room,At,Remaining)) :-
    Remaining is Until-Tick, Remaining > 0, !.
private_intel(_, _, _, none).

locked_room(Trade, Room) :- Trade.lock = lock(_,Room,_,_).
