:- module(relic_rush_tactics, [choose_tactic/6, choose_tactic/7, interception/2]).

:- use_module(config, [game_parameter/2]).
:- use_module(roster, [carrying/1, chasing/1]).
:- use_module(world_map, [base/3, room_at/3, within_sight/3, distance/3, passage/3,
                          connected/2, cardinal_target/3, clear_segment/2]).
:- use_module(facilities, [closest_fixture/5, attack_path/4, attack_reach/2]).

choose_tactic(View, Target, Goal, Action, Purpose, Reason) :-
    choose_tactic(View, Target, Goal, Action, Purpose, Reason, _).

choose_tactic(View, Target, Goal, Action, Purpose, Reason, Mission) :-
    route_utility(View, Goal, RouteValue),
    findall(Key-choice(A,P,R,M),
            ( tactic(View, Target, Goal, A, P, R, Opportunity, Cost, Risk),
              game_parameter(tactic_score(P), Relevance),
              Utility is Relevance+Opportunity-Cost-Risk, Utility > RouteValue,
              mission_for(View, P, A, M),
              Key is -Utility ),
            Candidates),
    keysort(Candidates, [_-choice(Action,Purpose,Reason,Mission)|_]).

route_utility(View, Goal, Value) :-
    ( Goal == deliver, threatened(View) -> Value = 2
    ; Goal == search, View.tick < 30 -> Value = 6
    ; Goal == search -> Value = 4
    ; Value = 7 ).

tactic(View, Target, _, Action, portal, Reason, Saved, Cost, 0) :-
    useful_portal(View, Target, Action, Reason, Saved, Cost).
tactic(View, _, search, Action, supply, Reason, Benefit, Cost, 0) :-
    intel_budget(View, Trade),
    intel_action(View, Trade, Action, Reason, Benefit, Cost).
tactic(View, _, search, Action, supply, Reason, Benefit, Cost, Risk) :-
    game_parameter(supply_deadline, Deadline), View.tick < Deadline,
    View.gear = gear(Bag,_), length(Bag, Size),
    game_parameter(inventory_capacity, Capacity), Size < Capacity,
    supply_action(View, Bag, Action, Reason, Benefit, Cost),
    ( View.enemy \== none -> Risk = 3 ; Risk = 0 ).

mission_for(View, Purpose, move(At), mission(Purpose,At,Until)) :-
    memberchk(Purpose, [supply,portal]), !,
    ( get_dict(mission, View, mission(Purpose,At,Previous)) ->
        View.tick < Previous, Until = Previous
    ; game_parameter(tactical_budget, Budget), Until is View.tick+Budget ).
mission_for(_, _, _, none).

threatened(View) :-
    View.enemy_stun =:= 0,
    game_parameter(boosted_attack_radius, Radius),
    attack_path(View.position, View.enemy, Radius, ready).

supply_action(View, _, take_item, take_local_potion, 1, 1) :-
    game_parameter(pickup_radius, Radius),
    closest_fixture(View.position, Radius, View.interactions, item(unknown), _).
supply_action(View, _, open_chest, open_local_supply, 3, 2) :-
    game_parameter(interaction_radius, Radius),
    member(fixture(_,chest(closed),At), View.fixtures),
    within_sight(View.position, At, Radius), !.
supply_action(View, _, move(At), approach_supply, 0, Cost) :-
    member(fixture(_,Kind,At), View.fixtures),
    memberchk(Kind, [chest(closed),item(unknown)]),
    local_approach(View, At, Cost).
supply_action(View, Bag, buy(Product), merchant_purchase, 2, 1) :-
    get_dict(trade, View, Trade), memberchk(merchant,Trade.ready),
    member(Offer,Trade.offers), Offer.stock > 0, Offer.price =< Trade.gold,
    Product = Offer.product, \+ memberchk(Product,Bag).
supply_action(View, _, move(At), approach_merchant, 1, Cost) :-
    get_dict(trade, View, Trade), Trade.gold >= 2,
    member(service(merchant,_,At),View.services),
    local_approach(View, At, Cost).
supply_action(View, _, take_coin, collect_coin, 1, 1) :-
    get_dict(trade, View, Trade), Trade.gold < 3,
    game_parameter(pickup_radius, Radius),
    closest_fixture(View.position, Radius, View.fixtures, coin, _).
intel_action(_, Trade, buy(intel), buy_intel, 5, 1) :-
    memberchk(thief, Trade.ready).
intel_action(View, _, move(At), approach_thief, 3, Cost) :-
    member(service(thief,_,At),View.services),
    local_approach(View, At, Cost).

intel_budget(View, Trade) :-
    View.treasure == unknown, View.tick < 205,
    get_dict(trade, View, Trade), Trade.intel == none,
    game_parameter(price(intel), Price), Trade.gold >= Price.

local_approach(View, position(X,Y), Cost) :-
    once(room_at(X,Y,View.room)),
    At = position(X,Y),
    game_parameter(interaction_radius, Range),
    distance(View.position, At, Gap), Gap > Range,
    actor_speed(View, Speed),
    leg_eta(View.position, At, Speed, Cost),
    game_parameter(tactical_budget, Budget), Cost =< Budget,
    once((cardinal_target(View.position,At,Axis), clear_segment(View.position,Axis))).

useful_portal(View, position(X,Y), Action, Reason, Saved, Cost) :-
    get_dict(portals, View, Portals), once(room_at(X,Y,Goal)),
    game_parameter(interaction_radius, Range),
    ( carrying(View) -> game_parameter(portal_carry, true) ; true ),
    member(fixture(Source,portal(Pair,active),Entrance), View.fixtures),
    member(portal_seen(Other,Pair,active,Destination), Portals), Other \== Source,
    Destination = position(PX,PY), once(room_at(PX,PY,Exit)),
    \+ ( distance(View.enemy, Destination, Gap), Gap < 1 ),
    ( closest_fixture(View.position, Range, View.fixtures, portal(_,active), fixture(Source,_,_)) ->
        Action = teleport, Reason = shorter_known_route, Cost = 1
    ; local_approach(View, Entrance, Approach),
      Action = move(Entrance), Reason = approach_portal, Cost is Approach+1 ),
    actor_speed(View, Speed),
    fastest_eta(View.position, View.room, position(X,Y), Goal, Speed, Walk),
    fastest_eta(Destination, Exit, position(X,Y), Goal, Speed, Remaining),
    Saved is Walk-Remaining-Cost, Saved >= 2.

interception(View, Target) :-
    chasing(View), View.enemy = position(X,Y),
    once(room_at(X,Y,EnemyRoom)), EnemyRoom \== View.room,
    base(View.enemy_side, Home, _), EnemyRoom \== Home,
    game_parameter(carry_speed, Carry), game_parameter(move_speed, Speed),
    findall(Eta-gate(Entry,Door),
            ( connected(Entry,Home), path(EnemyRoom,Entry,[Home],Route),
              doorway_center(Entry,Home,Door),
              eta_route(Route,View.enemy,Door,Carry,Travel),
              Eta is Travel+View.enemy_stun ), Choices),
    keysort(Choices, [EnemyEta-gate(Entry,Target)|Alternative]),
    ( Alternative = [OtherEta-_|_] -> OtherEta >= EnemyEta+3 ; true ),
    fastest_eta(View.position, View.room, View.enemy, EnemyRoom, Speed, Chase),
    fastest_eta(View.position, View.room, Target, Entry, Speed, Walk),
    interception_eta(View, Target, Entry, Speed, Walk, Intercept),
    ( get_dict(strategy,View,hunter) ->
        attack_reach(View.gear, Radius), Lead is max(1,2-ceiling(Radius/Speed))
    ; Lead = 2 ),
    Intercept+Lead =< EnemyEta, Intercept+1 < Chase.

interception_eta(View, Target, Room, Speed, Walk, Eta) :-
    findall(Travel,
            ( member(portal_seen(A,Pair,active,Entry), View.portals),
              member(portal_seen(B,Pair,active,Exit), View.portals), A \== B,
              Entry = position(X,Y), once(room_at(X,Y,View.room)),
              Exit = position(EX,EY), once(room_at(EX,EY,ExitRoom)),
              leg_eta(View.position,Entry,Speed,Approach),
              fastest_eta(Exit,ExitRoom,Target,Room,Speed,Remaining),
              Travel is Approach+1+Remaining ), Shortcuts),
    min_list([Walk|Shortcuts], Eta).

actor_speed(View, Speed) :-
    ( carrying(View) -> game_parameter(carry_speed, Speed)
    ; game_parameter(move_speed, Speed) ).

fastest_eta(From, Here, To, Goal, Speed, Eta) :-
    findall(Cost, (path(Here,Goal,[],Route), eta_route(Route,From,To,Speed,Cost)), Costs),
    min_list(Costs, Eta).

path(Goal, Goal, _, [Goal]) :- !.
path(Here, Goal, Seen, [Here|Rest]) :-
    connected(Here, Next), \+ memberchk(Next,[Here|Seen]),
    path(Next, Goal, [Here|Seen], Rest).

eta_route([_], From, To, Speed, Eta) :- leg_eta(From,To,Speed,Eta).
eta_route([Here,Next|Rest], From, To, Speed, Eta) :-
    doorway_center(Here,Next,Door),
    leg_eta(From,Door,Speed,Leg),
    eta_route([Next|Rest],Door,To,Speed,Remaining),
    Eta is Leg+Remaining.

leg_eta(position(X,Y), position(TX,TY), Speed, Eta) :-
    Eta is ceiling(abs(TX-X)/Speed)+ceiling(abs(TY-Y)/Speed).

doorway_center(A, B, Door) :-
    once(passage(A,B,doorway(Axis,Fixed,Low,High))),
    Mid is (Low+High)/2, doorway_target(Axis,Fixed,Mid,Door).

doorway_target(x, X, Y, position(X,Y)).
doorway_target(y, Y, X, position(X,Y)).
