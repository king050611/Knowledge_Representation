:- use_module('../src/round_rules', [resolve_round/5]).
:- use_module('../src/world_map', [clear_segment/2]).
:- use_module('../src/game', [start_match/3, play_turn/4]).
:- use_module('../src/world', [initialize_world/1, apply_round/3, room_contents/2,
                               relic_state/1, world_snapshot/1]).
:- use_module('../src/knowledge_base', [observe/5]).
:- use_module('../src/facilities', [empty_equipment/1]).
:- use_module('../src/player', [player_action/3]).
:- use_module(library(plunit)).

:- begin_tests(round).

test(crossing_a_wall_is_blocked_even_with_legal_endpoints, [fail]) :-
    clear_segment(position(95, 80), position(105, 80)).

test(open_door_accepts_the_crossing) :-
    clear_segment(position(95, 250), position(105, 250)).

test(hit_cancels_movement_and_moves_drop_off_the_door_line) :-
    fixture(0, position(100, 250), position(97, 250), carried(player), Before),
    resolve_round(Before, move(position(109, 250)), attack, After, Events),
    assertion(Events == [dropped(player)]),
    assertion(After.actors == [player-actor(position(100, 250), 5), ai-actor(position(97, 250), 0)]),
    assertion(After.treasure == ground(position(103, 250), public)).

test(legal_delivery_beats_attack_and_timeout) :-
    fixture(299, position(50, 201), position(47, 201), carried(player), Before),
    resolve_round(Before, move(position(50, 193)), attack, After, Events),
    assertion(After.status == won(player)), assertion(After.tick == 300),
    assertion(Events == [won(player)]).

test(opponent_base_does_not_deliver) :-
    fixture(0, position(250, 201), position(250, 150), carried(player), Before),
    resolve_round(Before, move(position(250, 193)), wait, After, _),
    assertion(After.status == running), assertion(After.treasure == carried(player)).

test(deadline_without_delivery_is_a_draw) :-
    fixture(299, position(50, 150), position(250, 150), ground(position(150, 250), hidden), Before),
    resolve_round(Before, wait, wait, After, _),
    assertion(After.status == draw), assertion(After.tick == 300).

test(pickup_ties_follow_tick_priority) :-
    fixture(0, position(149, 250), position(151, 250), ground(position(150, 250), hidden), Before),
    resolve_round(Before, take, take, Odd, _),
    resolve_round(Before.put(tick, 1), take, take, Even, _),
    assertion(Odd.treasure == carried(player)), assertion(Even.treasure == carried(ai)).

test(refresh_uses_final_positions_and_moves_the_floor_relic) :-
    initialize_world(s02),
    Actors = [player-actor(position(104, 250), 0), ai-actor(position(250, 150), 0)],
    arrange_in_world(Actors, 29, hidden),
    apply_round(move(position(96, 250)), wait, Events),
    assertion(Events == [refreshed]),
    assertion(room_contents(room3, room3)),
    assertion(\+ room_contents(room5, room5)),
    assertion(\+ relic_state(ground(150, 250))),
    apply_round(wait, wait, NextEvents), assertion(NextEvents == []).

test(hidden_relic_and_rival_are_not_exposed_at_spawn) :-
    start_match(none, s02, Session),
    assertion(Session.view.enemy == none), assertion(Session.view.treasure == unknown),
    play_turn(wait, Session, Next, _), assertion(Next.view.tick == 1).

test(public_drop_is_visible_to_both_at_its_new_coordinates_after_refresh) :-
    initialize_world(s02),
    Actors = [player-actor(position(50,150),0), ai-actor(position(250,150),0)],
    arrange_in_world(Actors, 29, public),
    apply_round(wait, wait, [refreshed]),
    world_snapshot(State),
    assertion(State.treasure \== ground(position(150, 250), public)),
    observe(player, State, [], _, Player), observe(ai, State, [], _, Ai),
    assertion(Player.treasure == State.treasure), assertion(Player.treasure == Ai.treasure).

test(ai_drop_is_visible_on_the_attack_tick_with_five_turns_of_stun) :-
    initialize_world(s02),
    Actors = [player-actor(position(147,250),0), ai-actor(position(150,250),0)],
    arrange_in_world(Actors, 0, carried(ai)),
    apply_round(attack, move(position(159,250)), [dropped(ai)]),
    world_snapshot(After), observe(player, After, [], _, View),
    assertion(View.treasure == ground(position(150,250),public)),
    assertion(View.enemy_stun == 5), assertion(View.tick == 1),
    forall(between(1,5,_), apply_round(wait, move(position(159,250)), _)),
    world_snapshot(Recovered),
    assertion(Recovered.actors == [player-actor(position(147,250),0), ai-actor(position(150,250),0)]),
    apply_round(wait, move(position(159,250)), []),
    world_snapshot(Moved), assertion(memberchk(ai-actor(position(159,250),0),Moved.actors)).

test(real_potions_and_traps_share_one_appearance_then_resolve_differently) :-
    initialize_world(s02),
    arrange_in_world([player-actor(position(50,50),0),ai-actor(position(250,150),0)], 0, hidden),
    world_snapshot(ItemState), observe(player, ItemState, [], _, ItemView),
    assertion(memberchk(fixture(unknown,item(unknown),position(50,50)),ItemView.fixtures)),
    apply_round(take_item, wait, [item_taken(player,Potion)]),
    assertion(memberchk(Potion,[slow,reach])),
    world_snapshot(InBag), assertion(memberchk(player-gear([Potion],0,0,none),InBag.equipment)),
    assertion(\+ memberchk(fixture(item(room1),_,_),InBag.fixtures)),
    arrange_in_world([player-actor(position(50,250),0),ai-actor(position(250,150),0)], 1, hidden),
    world_snapshot(TrapState), observe(player, TrapState, [], _, TrapView),
    assertion(memberchk(room3-item,TrapView.types)),
    assertion(memberchk(fixture(unknown,item(unknown),position(50,250)),TrapView.fixtures)),
    apply_round(take_item, wait, [trapped(player)]),
    world_snapshot(Triggered), assertion(memberchk(player-actor(position(50,250),2),Triggered.actors)),
    assertion(\+ memberchk(fixture(item(room3),_,_),Triggered.fixtures)).

test(active_barrier_is_visible_blocks_movement_and_breaks_after_two_actions) :-
    initialize_world(s02),
    arrange_in_world([player-actor(position(64,60),0),ai-actor(position(250,150),0)], 0, hidden),
    world_snapshot(Before), observe(player, Before, [], _, View),
    assertion(memberchk(fixture(unknown,barrier(active),position(64,66)),View.fixtures)),
    apply_round(move(position(64,70)), wait, [rejected(player,barrier)]),
    world_snapshot(Blocked), memberchk(player-actor(position(_,Y),_),Blocked.actors), assertion(Y < 62),
    apply_round(break,wait,[breaking(player)]),
    apply_round(wait,wait,[]),
    apply_round(break,wait,[breaking(player)]),
    apply_round(break,wait,[broke(player)]),
    world_snapshot(Broken), assertion(memberchk(fixture(barrier(room1),barrier(destroyed),position(64,66)),Broken.fixtures)),
    apply_round(move(position(64,70)),wait,[]),
    world_snapshot(After), assertion(memberchk(player-actor(position(64,70),0),After.actors)).

test(diagonal_keyboard_move_has_the_same_distance_budget) :-
    fixture(0,position(50,150),position(250,150),ground(position(150,250),hidden),Before),
    once(player_action(direction(se),position(50,150),Move)),
    resolve_round(Before,Move,wait,After,[]),
    memberchk(player-actor(position(X,Y),0),After.actors),
    assertion(X > 50), assertion(Y > 150),
    assertion(abs(sqrt((X-50)^2+(Y-150)^2)-10) < 0.000001).

test(a_stationary_opponent_allows_a_partial_approach_without_an_overlap) :-
    fixture(0,position(50,150),position(50,142),ground(position(150,250),hidden),Before),
    resolve_round(Before,wait,move(position(50,200)),After,[]),
    memberchk(ai-actor(position(X,Y),0),After.actors),
    assertion(X =:= 50), assertion(Y > 143), assertion(Y =< 149).

test(reach_potion_allows_attack_at_five_units_on_next_turn) :-
    fixture(0,position(145,250),position(150,250),carried(ai),State),
    Before = State.put(equipment,[player-gear([reach],0,0,none),ai-gear([],0,0,none)]),
    resolve_round(Before,use(reach),wait,Boosted,[used(player,reach)]),
    resolve_round(Boosted.put(fixtures,[]),attack,wait,After,[dropped(ai)]),
    assertion(After.treasure == ground(position(150,250),public)).

arrange_in_world(Actors, Tick, Marker) :-
    once(retract(relic_rush_world:live_world(world(_,Contents,_,running,meta(_,Equipment,Opening))))),
    assertz(relic_rush_world:live_world(world(Actors,Contents,Tick,running,meta(Marker,Equipment,Opening)))).

fixture(Tick, Player, Ai, Treasure, State) :-
    empty_equipment(Equipment),
    State = state{tick:Tick, status:running, actors:[player-actor(Player,0),ai-actor(Ai,0)],
                  treasure:Treasure, equipment:Equipment, fixtures:[]}.

:- end_tests(round).
