:- module(relic_rush_interaction, [interaction_options/2]).

:- use_module(config, [game_parameter/2]).
:- use_module(world_map, [within_sight/3]).
:- use_module(round_rules, [relic_pickup_status/6]).
:- use_module(npc_trade, [merchant_status/4]).

% Enumerate the acting player's filtered view. Object identities stay in Prolog.
interaction_options(View, Options) :-
    ( View.status == running -> findall(Option, interaction(View, Option), Options)
    ; Options = [] ).

interaction(View, option(take,relic,At,Status,false,none)) :-
    View.treasure = ground(At,_),
    relic_pickup_status(View.position, View.stun, At, Distance, Radius, Status),
    Distance =< Radius.
interaction(View, option(Action,Type,At,Status,Confirm,none)) :-
    member(fixture(Id,Kind,At), View.interactions),
    fixture_action(Kind, Name, Type, RangeKey, Confirm),
    game_parameter(RangeKey, Range), within_sight(View.position, At, Range),
    compound_name_arguments(Action, Name, [Id]),
    ( View.stun > 0 -> Status = stunned ; fixture_status(View, Kind, Name, Status) ).
interaction(View, option(buy(Product),Product,At,Status,true,Offer)) :-
    Trade = View.trade,
    member(Service, Trade.services), member(service(Service,_,At), View.services),
    service_offer(Service, View, Product, Offer, Result),
    ( memberchk(Service, Trade.ready) -> Status = Result ; Status = stunned ).

fixture_action(coin, take_coin, coin, pickup_radius, false).
fixture_action(item(unknown), take_item, unknown, pickup_radius, false).
fixture_action(chest(closed), open_chest, chest, interaction_radius, false).
fixture_action(portal(_,active), teleport, portal, interaction_radius, false).
fixture_action(barrier(active), break, barrier, interaction_radius, false).

fixture_status(View, _, teleport, portal_carry) :-
    View.treasure == carried(View.actor), game_parameter(portal_carry, false), !.
fixture_status(_, _, _, ready).

service_offer(merchant, View, Product, Offer, Status) :-
    member(Offer, View.trade.offers), Product = Offer.product,
    View.gear = gear(Bag,_,_), merchant_status(Bag, View.trade.gold, Offer, Status).
service_offer(thief, View, intel, Offer, Status) :-
    game_parameter(price(intel), Price), game_parameter(intel_lock_ticks, Duration),
    Offer = offer{price:Price,duration:Duration},
    ( View.trade.intel \== none -> Status = intel_unavailable
    ; View.treasure = carried(_) -> Status = intel_unavailable
    ; View.trade.gold < Price -> Status = insufficient_gold
    ; Status = ready ).
