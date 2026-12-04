:- use_module('../src/round_rules', [resolve_round/5, relic_pickup_status/6]).
:- use_module('../src/world_map', [clear_segment/2]).
:- use_module('../src/game', [start_match/3, play_turn/4]).
:- use_module('../src/world', [initialize_world/1, apply_round/3, room_contents/2,
                               relic_state/1, world_snapshot/1]).
:- use_module('../src/knowledge_base', [observe/5]).
:- use_module('../src/facilities', [empty_equipment/1]).
:- use_module('../src/player', [player_action/3]).
:- use_module(library(plunit)).

:- begin_tests(round).

test(crossing_a_wall_is_blocked_even_with_legal_endpoints) :-
    Player = position(95,80), Ai = position(105,80),
    assertion(\+ clear_segment(Player,Ai)),
    fixture(0,Player,Ai,ground(position(150,250),hidden),Before),
    resolve_round(Before, move(Ai), move(Player), After, Events),
    assertion(Events == [rejected(player,wall),rejected(ai,wall)]),
    assertion(After.actors == Before.actors).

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

test(pickup_feedback_matches_the_round_at_and_beyond_the_limit) :-
    Treasure = ground(position(150,50), hidden),
    Far = position(141.3,44.6),
    fixture(0, Far, position(250,150), Treasure, Before),
    relic_pickup_status(Far, 0, position(150,50), Distance, 10, out_of_range),
    assertion(abs(Distance-10.238) < 0.01),
    resolve_round(Before, take, wait, FarEnd, [rejected(player,no_relic)]),
    assertion(FarEnd.treasure == Treasure),
    Near = position(140,50),
    fixture(0, Near, position(250,150), Treasure, Close),
    relic_pickup_status(Near, 0, position(150,50), 10.0, 10, ready),
    resolve_round(Close, take, wait, Picked, [picked(player)]),
    assertion(Picked.treasure == carried(player)).

test(reach_boost_leaves_potion_pickup_at_ten) :-
    Treasure = ground(position(170,50),hidden),
    Potion = fixture(item(room4),item(stun),position(150,50)),
    Gear = [player-gear([],3),ai-gear([],0)],
    fixture(0,position(139,50),position(250,150),Treasure,Far),
    resolve_round(Far.put(_{fixtures:[Potion],equipment:Gear}),take_item,wait,Outside,
                  [rejected(player,no_item)]),
    assertion(Outside.consumed == []),
    fixture(0,position(140,50),position(250,150),Treasure,Near),
    resolve_round(Near.put(_{fixtures:[Potion],equipment:Gear}),take_item,wait,Inside,
                  [item_taken(player,stun)]),
    assertion(Inside.consumed == [item(room4)]).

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

test(entering_reveals_distant_objects_in_that_room_to_each_actor) :-
    fixture(0,position(102,250),position(198,250),ground(position(150,270),hidden),Before),
    Fixtures = [fixture(item(room5),item(trap),position(144,225)),
                fixture(chest(room5),chest(closed,reach),position(172,275)),
                fixture(item(room4),item(stun),position(150,50))],
    State = Before.put(_{types:[room5-trap], fixtures:Fixtures}),
    observe(player, State, [], _, Player), observe(ai, State, [], _, Ai),
    assertion(Player.enemy == position(198,250)), assertion(Ai.enemy == position(102,250)),
    assertion(Player.treasure == ground(position(150,270),seen)),
    assertion(Ai.treasure == Player.treasure),
    assertion(Player.fixtures == [fixture(unknown,item(unknown),position(144,225)),
                                   fixture(unknown,chest(closed),position(172,275))]),
    assertion(Ai.fixtures == Player.fixtures), assertion(Player.types == [room5-item]).

test(room_vision_does_not_increase_attack_range) :-
    fixture(0,position(102,250),position(198,250),carried(ai),Before),
    resolve_round(Before, attack, wait, After, [rejected(player,attack_out_of_range)]),
    assertion(After.treasure == carried(ai)).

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
    apply_round(wait, move(position(175,250)), []),
    world_snapshot(Moved),
    memberchk(ai-actor(position(X,250),0),Moved.actors), assertion(X =:= 160),
    assertion(Moved.treasure == ground(position(150,250),public)).

test(real_potions_and_traps_share_one_appearance_then_resolve_differently) :-
    initialize_world(s02),
    world_snapshot(Opening),
    memberchk(fixture(item(room1),item(Potion),PotionAt), Opening.fixtures),
    memberchk(fixture(item(room3),item(trap),TrapAt), Opening.fixtures),
    arrange_in_world([player-actor(PotionAt,0),ai-actor(position(250,150),0)], 0, hidden),
    world_snapshot(ItemState), observe(player, ItemState, [], _, ItemView),
    assertion(memberchk(fixture(unknown,item(unknown),PotionAt),ItemView.fixtures)),
    apply_round(take_item, wait, [item_taken(player,Potion)]),
    assertion(memberchk(Potion,[stun,reach])),
    world_snapshot(InBag), assertion(memberchk(player-gear([Potion],0),InBag.equipment)),
    assertion(\+ memberchk(fixture(item(room1),_,_),InBag.fixtures)),
    arrange_in_world([player-actor(TrapAt,0),ai-actor(position(250,150),0)], 1, hidden),
    world_snapshot(TrapState), observe(player, TrapState, [], _, TrapView),
    assertion(memberchk(room3-item,TrapView.types)),
    assertion(memberchk(fixture(unknown,item(unknown),TrapAt),TrapView.fixtures)),
    apply_round(take_item, wait, [trapped(player)]),
    world_snapshot(Triggered), assertion(memberchk(player-actor(TrapAt,6),Triggered.actors)),
    assertion(\+ memberchk(fixture(item(room3),_,_),Triggered.fixtures)).

test(trap_blocks_the_next_six_ticks_for_each_actor, [forall(member(Role,[player,ai]))]) :-
    initialize_world(s02),
    world_snapshot(Opening),
    memberchk(fixture(Id,item(trap),At), Opening.fixtures),
    selectchk(Role-_, Opening.actors, [Other-Actor]),
    arrange_in_world([Role-actor(At,0),Other-Actor], 0, hidden),
    actor_round(Role, take_item(Id), [trapped(Role)]),
    world_snapshot(Triggered),
    assertion(\+ memberchk(fixture(Id,_,_), Triggered.fixtures)),
    assertion(memberchk(Role-actor(At,6), Triggered.actors)),
    At = position(X,Y), MoveX is X+1,
    forall(between(1,6,Elapsed),
           ( actor_round(Role, move(position(MoveX,Y)), [rejected(Role,stunned)]),
             world_snapshot(After), observe(Role, After, [], _, View),
             Expected is 6-Elapsed, assertion(View.stun == Expected),
             assertion(View.position == At) )),
    actor_round(Role, move(position(MoveX,Y)), []),
    world_snapshot(Recovered),
    assertion(memberchk(Role-actor(position(MoveX,Y),0), Recovered.actors)),
    actor_round(Role, take_item(Id), [rejected(Role,no_item)]).

actor_round(player, Action, Events) :- apply_round(Action, wait, Events).
actor_round(ai, Action, Events) :- apply_round(wait, Action, Events).

test(diagonal_keyboard_direction_is_rejected, [fail]) :-
    player_action(direction(se), position(50,150), _).

test(both_actors_move_only_one_axis_toward_an_offset_target) :-
    fixture(0,position(50,150),position(250,150),ground(position(150,250),hidden),Before),
    resolve_round(Before, move(position(70,160)), move(position(240,130)), After, []),
    After.actors = [player-actor(position(PX,PY),0), ai-actor(position(AX,AY),0)],
    assertion(PX =:= 60), assertion(PY =:= 150),
    assertion(AX =:= 250), assertion(AY =:= 140).

test(an_offset_target_aligns_with_the_door_before_crossing) :-
    fixture(0, position(96,37), position(250,150), ground(position(150,50),hidden), Before),
    Goal = move(position(120,45)),
    resolve_round(Before, Goal, wait, Aligned, []),
    assertion(memberchk(player-actor(position(96,45),0),Aligned.actors)),
    resolve_round(Aligned.put(fixtures,[]), Goal, wait, Crossed, []),
    memberchk(player-actor(position(X,Y),0),Crossed.actors),
    assertion(X =:= 106), assertion(Y =:= 45).

test(a_stationary_opponent_allows_a_partial_approach_without_an_overlap) :-
    fixture(0,position(50,150),position(50,142),ground(position(150,250),hidden),Before),
    resolve_round(Before,wait,move(position(50,200)),After,[]),
    memberchk(ai-actor(position(X,Y),0),After.actors),
    assertion(X =:= 50), assertion(Y > 143), assertion(Y =< 149).

test(ordinary_attack_reaches_five_units) :-
    fixture(0,position(145,250),position(150,250),carried(ai),Before),
    resolve_round(Before,attack,wait,After,[dropped(ai)]),
    assertion(After.treasure == ground(position(150,250),public)).

test(reach_potion_extends_attack_for_exactly_three_turns) :-
    fixture(0,position(135,250),position(150,250),carried(ai),State),
    Before = State.put(equipment,[player-gear([reach],0),ai-gear([],0)]),
    resolve_round(Before,attack,wait,_,[rejected(player,attack_out_of_range)]),
    resolve_round(Before,use(reach),wait,Boosted,[used(player,reach)]),
    resolve_round(Boosted.put(fixtures,[]),wait,wait,Second,[]),
    resolve_round(Second.put(fixtures,[]),wait,wait,Third,[]),
    resolve_round(Third.put(fixtures,[]),attack,wait,Hit,[dropped(ai)]),
    assertion(Hit.treasure == ground(position(150,250),public)),
    resolve_round(Third.put(fixtures,[]),wait,wait,Expired,[]),
    resolve_round(Expired.put(fixtures,[]),attack,wait,_,[rejected(player,attack_out_of_range)]).

test(stun_potion_applies_to_the_next_twelve_ticks) :-
    initialize_world(s02),
    Actors = [player-actor(position(143,250),0),ai-actor(position(150,250),0)],
    Gear = [player-gear([stun],0),ai-gear([],0)],
    arrange_in_world(Actors, 0, carried(ai), Gear),
    apply_round(use(stun),move(position(155,250)),[used(player,stun)]),
    world_snapshot(Stunned),
    assertion(Stunned.treasure == carried(ai)),
    assertion(memberchk(ai-actor(position(155,250),12),Stunned.actors)),
    assertion(memberchk(player-gear([],0),Stunned.equipment)),
    forall(between(1,12,_), apply_round(wait,move(position(160,250)),[rejected(ai,stunned)])),
    world_snapshot(Recovered), assertion(memberchk(ai-actor(position(155,250),0),Recovered.actors)),
    apply_round(wait,move(position(160,250)),[]),
    world_snapshot(Moved), assertion(memberchk(ai-actor(position(160,250),0),Moved.actors)).

test(stun_potion_reaches_an_unseen_opponent_across_the_map) :-
    start_match(none,s02,Session),
    assertion(Session.view.enemy == none),
    Actors = [player-actor(position(50,150),0),ai-actor(position(250,150),0)],
    Gear = [player-gear([stun],0),ai-gear([],0)],
    arrange_in_world(Actors, 0, hidden, Gear),
    play_turn(use(stun),Session,Next,[used(player,stun)]),
    assertion(Next.view.enemy == none),
    assertion(Next.ai_view.stun == 12),
    assertion(Next.view.gear == gear([],0)).

test(stun_potion_and_attack_add_to_the_remaining_time_in_either_order) :-
    fixture(0,position(145,250),position(150,250),carried(ai),State),
    Gear = [player-gear([stun],0),ai-gear([],0)],
    Before = State.put(equipment,Gear),
    resolve_round(Before,use(stun),wait,Dosed,[used(player,stun)]),
    resolve_round(Dosed.put(fixtures,[]),attack,wait,AfterAttack,[dropped(ai)]),
    assertion(memberchk(ai-actor(position(150,250),16),AfterAttack.actors)),
    resolve_round(Before,attack,wait,Hit,[dropped(ai)]),
    resolve_round(Hit.put(fixtures,[]),use(stun),wait,AfterPotion,[used(player,stun)]),
    assertion(memberchk(ai-actor(position(150,250),16),AfterPotion.actors)).

test(ai_uses_a_stun_potion_when_the_carrier_is_across_the_map) :-
    start_match(none,s02,Session),
    Actors = [player-actor(position(50,98),0),ai-actor(position(250,250),0)],
    Gear = [player-gear([],0),ai-gear([stun],0)],
    arrange_in_world(Actors, 0, carried(player), Gear),
    play_turn(wait,Session,Next,[used(ai,stun)]),
    assertion(Next.ai_trace.action == use(stun)), assertion(Next.view.stun == 12).

test(the_holder_moves_seven_units_and_the_other_actor_moves_ten) :-
    fixture(0,position(120,250),position(180,250),carried(player),State),
    Player = move(position(130,250)), Ai = move(position(170,250)),
    resolve_round(State,Player,Ai,PlayerCarried,[]),
    PlayerCarried.actors = [player-actor(position(PX,250),0),ai-actor(position(AX,250),0)],
    assertion(PX =:= 127), assertion(AX =:= 170),
    resolve_round(State.put(treasure,carried(ai)),Player,Ai,AiCarried,[]),
    AiCarried.actors = [player-actor(position(BX,250),0),ai-actor(position(CX,250),0)],
    assertion(BX =:= 130), assertion(CX =:= 173).

test(attack_cooldown_survives_refresh_and_cannot_be_removed_by_reach_potion) :-
    initialize_world(s02),
    Actors = [player-actor(position(147,250),0),ai-actor(position(150,250),0)],
    Gear = [player-gear([reach],0),ai-gear([],0)],
    arrange_in_world(Actors, 0, carried(ai), Gear),
    apply_round(attack,wait,[dropped(ai)]),
    world_snapshot(Hit),
    observe(player,Hit,[],_,Player), observe(ai,Hit,[],_,Ai),
    assertion(Player.attack_cooldown == 5), assertion(Ai.attack_cooldown == 0),
    shuffle_room_contents(_),
    apply_round(use(reach),wait,[used(player,reach)]),
    world_snapshot(Boosted),
    observe(player,Boosted,[],_,BoostedView),
    assertion(BoostedView.attack_cooldown == 4),
    arrange_in_world(Actors, 2, carried(ai)),
    apply_round(attack,wait,[rejected(player,attack_cooldown)]),
    forall(between(1,3,_), apply_round(wait,wait,[])),
    world_snapshot(Ready), assertion(Ready.attack_ready_ticks == []),
    apply_round(attack,wait,[dropped(ai)]),
    initialize_world(s02),
    world_snapshot(Restarted), assertion(Restarted.attack_ready_ticks == []).

test(stun_immunity_lasts_five_turns_and_still_allows_a_relic_drop) :-
    initialize_world(s02),
    Actors = [player-actor(position(150,250),1),ai-actor(position(146,250),0)],
    Gear = [player-gear([],0),ai-gear([stun,stun],0)],
    arrange_in_world(Actors, 0, hidden, Gear),
    apply_round(wait,wait,[]),
    world_snapshot(Recovered), observe(player,Recovered,[],_,View),
    assertion(View.stun == 0), assertion(View.stun_immunity == 5),
    apply_round(wait,use(stun),[used(ai,stun)]),
    world_snapshot(Resisted), observe(player,Resisted,[],_,Protected),
    assertion(Protected.stun == 0), assertion(Protected.stun_immunity == 4),
    shuffle_room_contents(_),
    apply_round(take,wait,[picked(player)]),
    forall(between(1,2,_), apply_round(wait,wait,[])),
    world_snapshot(Last), observe(player,Last,[],_,LastView),
    assertion(LastView.stun_immunity == 1),
    apply_round(wait,attack,[dropped(player)]),
    world_snapshot(Expired), observe(player,Expired,[],_,ExpiredView),
    assertion(ExpiredView.stun == 0), assertion(ExpiredView.stun_immunity == 0),
    apply_round(wait,use(stun),[used(ai,stun)]),
    world_snapshot(Stunned), observe(player,Stunned,[],_,StunnedView),
    assertion(StunnedView.stun == 12), assertion(StunnedView.stun_immunity == 0).

test(stun_immunity_stops_a_trap_from_restunning_the_actor) :-
    fixture(2,position(50,50),position(250,150),ground(position(150,250),hidden),State),
    Trap = fixture(item(trap),item(trap),position(52,50)),
    Before = State.put(_{fixtures:[Trap],stun_immune_until:[player-6]}),
    resolve_round(Before,take_item,wait,After,[trapped(player)]),
    assertion(memberchk(player-actor(position(50,50),0),After.actors)),
    assertion(After.consumed == [item(trap)]),
    assertion(After.stun_immune_until == [player-6]).

arrange_in_world(Actors, Tick, Marker) :-
    world_snapshot(State), arrange_in_world(Actors, Tick, Marker, State.equipment).

arrange_in_world(Actors, Tick, Marker, Equipment) :-
    once(retract(relic_rush_world:live_world(world(_,Contents,_,running,meta(_,_,Opening,ReadyTicks))))),
    assertz(relic_rush_world:live_world(world(Actors,Contents,Tick,running,meta(Marker,Equipment,Opening,ReadyTicks)))).

fixture(Tick, Player, Ai, Treasure, State) :-
    empty_equipment(Equipment),
    State = state{tick:Tick, status:running, actors:[player-actor(Player,0),ai-actor(Ai,0)],
                  treasure:Treasure, equipment:Equipment, fixtures:[]}.

:- end_tests(round).
