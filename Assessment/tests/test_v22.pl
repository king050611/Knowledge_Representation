:- use_module('../src/world').
:- use_module('../src/world_map', [npc/3]).
:- use_module('../src/planner', [plan_route/5]).
:- use_module('../src/game', [map_view/1, start_match/3, play_turn/4]).
:- use_module('../src/round_rules', [resolve_round/5]).
:- use_module('../src/npc_trade', [trade_turn/6]).
:- use_module('../src/knowledge_base', [observe/5, public_events/2]).
:- use_module(library(http/json), [atom_json_dict/3]).
:- use_module(library(pairs), [pairs_keys_values/3]).
:- use_module('../src/ui_bridge', []).

:- begin_tests(v22).

test(dungeon_geometry_routes_and_protected_rooms,
     [setup(initialize_world(dungeon(seed(18)))), cleanup(initialize_world)]) :-
    map_view(Map),
    assertion(Map.room_count == 18),
    length(Map.doors, 20),
    forall(room(Room,_), once(plan_route(none, dungeon_player, Room, _, _))),
    forall((passage(A,B,Door), A @< B), legal_door(Door)),
    findall(Room, (base(_,Room,_);npc(_,Room,_)), Reserved),
    findall(Kind-Room-At,npc(Kind,Room,At),NPCs),
    shuffle_room_contents(Moves),
    findall(Kind-Room-At,npc(Kind,Room,At),NPCs),
    forall(member(A-B,Moves),
           assertion((\+ memberchk(A,Reserved), \+ memberchk(B,Reserved)))),
    world_snapshot(State),
    findall(End, member(fixture(End,portal(main,active),_),State.fixtures), Ends),
    msort(Ends, [portal(a),portal(b)]).

test(dungeon_spawn_and_seed_compatibility, [cleanup(initialize_world)]) :-
    initialize_world(dungeon(seed(42))),
    world_snapshot(A),
    findall(Kind-NpcRoom-At,npc(Kind,NpcRoom,At),NPCs),
    forall(relic_spawn(_,Room,X,Y),
           ( assertion(room_at(X,Y,Room)), assertion(\+ in_base(_,X,Y)),
             assertion(\+ npc(_,Room,_)) )),
    initialize_world,
    findall(Room,room(Room,_),Classic), length(Classic,8),
    initialize_world(dungeon(seed(42))),
    world_snapshot(B),
    findall(Kind-NpcRoom-At,npc(Kind,NpcRoom,At),NPCs),
    assertion(A == B).

test(dungeon_npcs_vary_between_openings_and_have_separate_legal_rooms, [cleanup(initialize_world)]) :-
    findall(Merchant-Thief,
            ( between(1,12,Seed), initialize_world(dungeon(seed(Seed))),
              findall(Kind-Room-position(X,Y),npc(Kind,Room,position(X,Y)),NPCs),
              NPCs = [merchant-Merchant-_,thief-Thief-_],
              assertion(Merchant \== Thief),
              forall(member(_-Room-position(X,Y), NPCs),
                     ( assertion(room_at(X,Y,Room)),
                       assertion(\+ base(_,Room,_)),
                       assertion(\+ relic_spawn(_,Room,_,_)) )) ),
            Openings),
    length(Openings,12), pairs_keys_values(Openings,Merchants,Thieves),
    sort(Merchants,[_,_|_]), sort(Thieves,[_,_|_]).

test(spawn_distance_is_balanced_over_door_centres,
     [setup(initialize_world(dungeon(seed(18)))), cleanup(initialize_world)]) :-
    base(player, PlayerRoom, Player), base(ai, AiRoom, AI),
    forall(relic_spawn(_,Room,X,Y),
           ( relic_rush_tactics:fastest_eta(Player,PlayerRoom,position(X,Y),Room,10,P),
             relic_rush_tactics:fastest_eta(AI,AiRoom,position(X,Y),Room,10,A),
             assertion(abs(P-A) =< 1) )).

test(coin_pickup_uses_tick_priority_and_survives_shuffle,
     [setup(initialize_world(dungeon(seed(13)))), cleanup(initialize_world)]) :-
    world_snapshot(Before),
    assertion(Before.trade.balances == [player-1,ai-1]),
    member(fixture(Id,coin,position(X,Y)), Before.fixtures), !,
    PX is X-10, AX is X+2,
    set_positions(position(PX,Y), position(AX,Y)),
    apply_round(take_coin,take_coin,Events),
    assertion(Events == [coin_taken(player,1),rejected(ai,coin_contested)]),
    shuffle_room_contents(_),
    world_snapshot(After), Trade = After.trade,
    assertion(Trade.balances == [player-2,ai-1]),
    assertion(\+ memberchk(fixture(Id,coin,_),After.fixtures)).

set_positions(Player, AI) :-
    once(retract(relic_rush_world:live_world(world(_,Contents,Tick,Status,Meta)))),
    assertz(relic_rush_world:live_world(world([player-actor(Player,0),ai-actor(AI,0)],
                                           Contents,Tick,Status,Meta))).

set_balances(Balances) :-
    once(retract(relic_rush_world:live_world(world(Actors,Contents,Tick,Status,
                                                 meta(Marker,Gear,with_trade(Opening,Trade),ReadyTicks))))),
    Funded = Trade.put(balances,Balances),
    assertz(relic_rush_world:live_world(world(Actors,Contents,Tick,Status,
                                            meta(Marker,Gear,with_trade(Opening,Funded),ReadyTicks)))).

test(last_merchant_item_is_atomic,
     [setup(initialize_world(dungeon(seed(42)))), cleanup(initialize_world)]) :-
    npc(merchant, _, position(X,Y)), AX is X+2,
    set_positions(position(X,Y),position(AX,Y)),
    set_balances([player-3,ai-3]),
    apply_round(buy(stun),buy(stun),Events),
    assertion(Events == [bought(player,stun),rejected(ai,sold_out)]),
    world_snapshot(After),
    assertion(After.trade.balances == [player-1,ai-3]),
    assertion(memberchk(stun-0,After.trade.stock)),
    assertion(memberchk(player-gear([stun],0),After.equipment)).

test(merchant_rejections_do_not_spend_gold,
     [setup(initialize_world(dungeon(seed(42)))), cleanup(initialize_world)]) :-
    world_snapshot(Opening),
    check_merchant_rejection(Opening, merchant_out_of_range),
    npc(merchant,_,At), Actors = [player-actor(At,0),ai-actor(position(550,250),0)],
    Near = Opening.put(actors, Actors),
    check_merchant_rejection(Near, insufficient_gold),
    Full = Near.put(equipment,[player-gear([stun,reach],0),ai-gear([],0)]),
    check_merchant_rejection(Full, bag_full),
    Stunned = Near.put(actors,[player-actor(At,1),ai-actor(position(550,250),0)]),
    check_merchant_rejection(Stunned, stunned).

check_merchant_rejection(Before, Reason) :-
    once(resolve_round(Before, buy(stun), wait, Resolved, _)),
    once(trade_turn(Before, buy(stun), wait, Resolved, After, Events)),
    assertion(Events == [rejected(player,Reason)]),
    assertion(After.trade == Before.trade).

test(intel_is_private_locks_only_target_room_and_expires,
     [setup(initialize_world(dungeon(nw))), cleanup(initialize_world)]) :-
    npc(thief,_,Den), set_positions(Den,position(550,250)),
    set_balances([player-3,ai-1]),
    apply_round(buy(intel),wait,[intel_bought(player)]),
    world_snapshot(Paid),
    once(observe(player,Paid,[],_,Player)), once(observe(ai,Paid,[],_,AI)),
    assertion(Player.trade.intel == intel(north_archive,position(292,150),60)),
    assertion(AI.trade.intel == none),
    assertion(AI.treasure == unknown),
    public_events([intel_bought(ai)], []),
    shuffle_room_contents(Moves),
    assertion(Moves \= []),
    forall(member(A-B,Moves), assertion((A \== north_archive,B \== north_archive))),
    apply_round(buy(intel),wait,[rejected(player,intel_unavailable)]),
    world_snapshot(Rejected), assertion(Rejected.trade.balances == [player-1,ai-1]),
    forall(between(1,59,_), once(apply_round(wait,wait,_))),
    world_snapshot(Expired), assertion(Expired.trade.lock == none),
    initialize_world(dungeon(ne)),
    world_snapshot(New), assertion(New.trade.lock == none).

test(intel_purchase_refunded_by_rejection_if_other_actor_picks_same_tick,
     [setup(initialize_world(dungeon(nw))), cleanup(initialize_world)]) :-
    npc(thief,_,Den), set_positions(Den,position(292,150)),
    set_balances([player-2,ai-1]),
    apply_round(buy(intel),take,Events),
    assertion(memberchk(picked(ai),Events)),
    assertion(memberchk(rejected(player,intel_unavailable),Events)),
    world_snapshot(After), assertion(After.trade.balances == [player-2,ai-1]),
    assertion(After.trade.lock == none),
    apply_round(buy(intel),wait,Again),
    assertion(memberchk(rejected(player,intel_unavailable),Again)).

test(pickup_releases_lock_without_moving_ground_relic,
     [setup(initialize_world(dungeon(nw))), cleanup(initialize_world)]) :-
    npc(thief,_,Den), set_positions(Den,position(550,250)),
    set_balances([player-3,ai-1]),
    apply_round(buy(intel),wait,_),
    set_positions(Den,position(292,150)),
    apply_round(wait,take,_),
    world_snapshot(After),
    assertion(After.treasure == carried(ai)),
    assertion(After.trade.lock == none).

test(purchase_at_refresh_keeps_public_relic_public,
     [setup(initialize_world(dungeon(nw))), cleanup(initialize_world)]) :-
    npc(thief,_,Den), set_positions(Den,position(550,250)),
    set_balances([player-3,ai-1]),
    once(retract(relic_rush_world:live_world(world(Actors,Contents,0,running,meta(hidden,Gear,Opening,ReadyTicks))))),
    assertz(relic_rush_world:live_world(world(Actors,Contents,29,running,meta(public,Gear,Opening,ReadyTicks)))),
    apply_round(buy(intel),wait,Events),
    assertion(Events == [intel_bought(player),refreshed]),
    world_snapshot(After),
    assertion(After.treasure == ground(position(292,150),public)),
    once(observe(ai,After,[],_,AI)),
    assertion(AI.treasure == ground(position(292,150),public)),
    assertion(AI.trade.intel == none).

test(shared_view_redacts_opponent_intel_and_trade_result, [cleanup(initialize_world)]) :-
    once(start_match(none,dungeon(nw),Session)),
    npc(thief,_,Den), set_positions(position(50,250),Den),
    set_balances([player-1,ai-3]),
    once(play_turn(wait,Session,Next,Events)),
    assertion(Next.ai_trace.action == buy(intel)),
    assertion(Next.ai_view.trade.intel == intel(north_archive,position(292,150),60)),
    assertion(Events == []),
    once(relic_rush_ui_bridge:request_json('{"command":"view","mode":"shared"}',none,Next,Same,Json)),
    assertion(Same == Next),
    atom_json_dict(Json,Packet,[value_string_as(atom)]),
    assertion(Packet.trade.intel == null),
    assertion(Packet.trade.gold == 1),
    assertion(Packet.treasure.kind == unknown),
    assertion(Packet.ai.trace.goal == null),
    assertion(Packet.ai.trace.events == []).

test(buyer_packet_has_own_intel_and_query_spends_no_tick, [cleanup(initialize_world)]) :-
    once(start_match(none,dungeon(nw),Session)),
    npc(thief,_,Den), set_positions(Den,position(550,250)),
    set_balances([player-3,ai-1]),
    once(relic_rush_ui_bridge:request_json('{"command":"turn","action":{"kind":"buy","product":"intel"}}',
                                         none,Session,Paid,Response)),
    atom_json_dict(Response,Packet,[value_string_as(atom)]),
    assertion(Packet.trade.gold == 1),
    assertion(Packet.trade.intel.position == [292,150]),
    once(relic_rush_ui_bridge:request_json('{"command":"view"}',none,Paid,_,_)),
    assertion(current_tick(1)).

legal_door(doorway(x, X, Low, High)) :-
    assertion(High-Low =:= 20),
    forall(member(Y,[Low,High]), (findall(Room, room_at(X,Y,Room), [_]))).
legal_door(doorway(y, Y, Low, High)) :-
    assertion(High-Low =:= 20),
    forall(member(X,[Low,High]), (findall(Room, room_at(X,Y,Room), [_]))).

:- end_tests(v22).
