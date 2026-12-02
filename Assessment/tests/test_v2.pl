:- use_module('../src/world').
:- use_module('../src/round_rules', [resolve_round/5]).
:- use_module('../src/knowledge_base', [observe/5, public_events/2]).
:- use_module('../src/room_contents', [update_fixtures/5, shuffle_contents/4, room_fixtures/2]).
:- use_module('../src/room_events', [room_event/5]).
:- use_module('../src/adversary', [new_adversary/1, adversary_action/7, adversary_feedback/3]).
:- use_module('../src/game', [start_match/3, play_turn/4]).
:- use_module('../src/ui_bridge', []).
:- use_module('../src/tactics', [choose_tactic/7, interception/2]).
:- use_module('../src/planner', [plan_route/5]).

:- begin_tests(v2).

test(guard_blocks_legal_hit_and_rejects_early_reuse) :-
    scenario(position(50,50), position(55,50), carried(player), [], Before),
    resolve_round(Before, guard, attack, Guarded, Events),
    assertion(memberchk(defended(player,guard), Events)),
    assertion(Guarded.treasure == carried(player)),
    resolve_round(Guarded.put(fixtures,[]), guard, attack, Hit, Next),
    assertion(memberchk(rejected(player,guard_cooldown), Next)),
    assertion(memberchk(dropped(player), Next)),
    assertion(memberchk(player-actor(position(50,50),5), Hit.actors)).

test(shield_works_for_one_later_hit) :-
    scenario(position(50,50), position(55,50), carried(player), [], Initial),
    Before = Initial.put(equipment, [player-gear([shield],0,none),ai-gear([],0,none)]),
    resolve_round(Before, use(shield), wait, Ready, _),
    resolve_round(Ready.put(fixtures,[]), wait, attack, Absorbed, Events),
    assertion(memberchk(defended(player,shield), Events)),
    resolve_round(Absorbed.put(fixtures,[]), wait, attack, Dropped, Next),
    assertion(memberchk(dropped(player), Next)),
    assertion(Dropped.treasure == ground(position(50,50),public)).

test(inspect_is_private_and_requires_range) :-
    At = position(54,50), Potions = [fixture(item(example),item(trap),At)],
    scenario(position(50,50), position(52,50), carried(ai), Potions, Before),
    resolve_round(Before, inspect, wait, Updated, Events),
    assertion(memberchk(inspected(player,trap), Events)),
    After = Updated.put(_{fixtures:Potions, types:Before.types}),
    observe(player, After, [], _, Player), observe(ai, After, [], _, Ai),
    assertion(memberchk(fixture(unknown,item(trap),At), Player.fixtures)),
    assertion(memberchk(fixture(unknown,item(unknown),At), Ai.fixtures)),
    scenario(position(40,50), position(52,50), carried(ai), Potions, Far),
    resolve_round(Far, inspect, inspect, _, Failed),
    assertion(memberchk(rejected(player,no_unknown_item), Failed)),
    public_events(Failed, Public),
    assertion(\+ memberchk(inspected(ai,_), Public)).

test(chest_order_state_and_multiple_item_ids) :-
    Chest = object(chest(test),chest(closed,detection),50,50),
    Extra = object(supply(test),item(shield),55,50),
    BeforeContents = [room1-contents(room1,normal,[Chest,Extra]),room2-contents(room2,normal,[])],
    room_fixtures(BeforeContents, Fixtures),
    scenario(position(48,50), position(53,50), carried(ai), Fixtures, Before),
    resolve_round(Before, open_chest, open_chest, Odd, OddEvents),
    assertion(memberchk(opened(player), OddEvents)),
    assertion(memberchk(rejected(ai,no_closed_chest), OddEvents)),
    resolve_round(Before.put(tick,1), open_chest, open_chest, _, EvenEvents),
    assertion(memberchk(opened(ai), EvenEvents)),
    update_fixtures([], [], Odd.opened, BeforeContents, Opened),
    shuffle_contents([room1,room3], [room3-contents(room3,normal,[])|Opened], Moved, _),
    room_fixtures(Moved, AfterFixtures),
    assertion(memberchk(fixture(chest(test),chest(open,detection),position(50,250)), AfterFixtures)),
    memberchk(fixture(reward(chest(test)),item(detection),position(RX,RY)), AfterFixtures),
    assertion(room_at(RX,RY,room3)),
    update_fixtures([reward(chest(test))], [], [], Moved, Consumed),
    room_fixtures(Consumed, Remaining),
    memberchk(fixture(supply(test),item(shield),position(SX,SY)), Remaining),
    assertion(room_at(SX,SY,room3)),
    assertion(position(RX,RY) \== position(SX,SY)),
    assertion(\+ memberchk(fixture(reward(chest(test)),_,_), Remaining)),
    room_fixtures(Opened, OpenFixtures),
    resolve_round(Before.put(fixtures,OpenFixtures), open_chest, wait, Again, Repeated),
    assertion(Again.opened == []),
    assertion(memberchk(rejected(player,no_closed_chest), Repeated)).

test(portal_keeps_carried_relic_and_checks_target) :-
    From = position(26,270), To = position(274,270),
    pair(From, To, Fixtures),
    scenario(From, position(250,150), carried(player), Fixtures, Before),
    resolve_round(Before, teleport, wait, After, Events),
    assertion(memberchk(teleported(player), Events)),
    assertion(memberchk(player-actor(To,0), After.actors)),
    assertion(After.treasure == carried(player)),
    scenario(From, To, carried(player), Fixtures, Occupied),
    resolve_round(Occupied, teleport, wait, _, Blocked),
    assertion(memberchk(rejected(player,portal_occupied), Blocked)),
    pair(From, position(250,150), BadPair),
    resolve_round(Before.put(fixtures,BadPair), teleport, wait, _, Invalid),
    assertion(memberchk(rejected(player,no_portal), Invalid)).

test(portal_pair_survives_one_endpoint_moving) :-
    Contents = [room1-contents(room1,normal,[object(portal(a),portal(pair,active),26,70)]),
                room3-contents(room3,normal,[]),
                room6-contents(room6,normal,[object(portal(b),portal(pair,active),74,70)])],
    shuffle_contents([room1,room3], Contents, Moved, _),
    room_fixtures(Moved, Fixtures),
    assertion(memberchk(fixture(portal(a),portal(pair,active),position(26,270)), Fixtures)),
    assertion(memberchk(fixture(portal(b),portal(pair,active),position(274,270)), Fixtures)).

test(seed_replays_after_other_matches) :-
    seeded_snapshot(6, A),
    once(initialize_world),
    seeded_snapshot(6, B),
    assertion(A =@= B),
    seeded_snapshot(23, C),
    assertion(A \=@= C).

test(events_skip_no_candidates_and_terminal_tick) :-
    room_event(15, [], [], [], Event),
    assertion(Event == none),
    once(initialize_world(seed(52))),
    forall(between(1,299,_), once(apply_round(wait,wait,_))),
    once(apply_round(wait,wait,Events)),
    assertion(\+ memberchk(dungeon_event(_), Events)),
    assertion(game_status(draw)),
    assertion(\+ apply_round(wait,wait,_)).

test(hundred_seeds_preserve_world_invariants) :-
    forall(between(1,100,Seed),
           ( once(initialize_world(seed(Seed))),
             forall(between(1,60,_), once(apply_round(wait,wait,_))),
             world_snapshot(State),
             findall(Id,member(fixture(Id,_,_),State.fixtures),Ids),
             sort(Ids,Unique), same_length(Ids,Unique),
             length(Unique, Count), assertion(Count =< 48),
             forall(member(fixture(_,_,position(X,Y)),State.fixtures),
                    assertion((legal_position(X,Y), \+ in_base(_,X,Y)))),
             findall(Relic,relic_state(Relic),Relics),
             assertion(Relics = [ground(X,Y)]),
             Relics = [ground(RX,RY)], assertion((legal_position(RX,RY), \+ in_base(_,RX,RY))) )).

test(ai_guards_against_visible_threat) :-
    scenario(position(50,50), position(55,50), carried(ai), [], Before),
    observe(ai, Before, [], _, View),
    new_adversary(Bot),
    once(adversary_action(View, none, Bot, _, guard, _, Intent)),
    assertion(Intent.reason == block_visible_attack).

test(ai_uses_only_known_shortcut) :-
    From = position(20,50), To = position(240,250), pair(From, To, Fixtures),
    scenario(position(50,150), From, carried(ai), Fixtures, Before),
    observe(ai, Before, [], _, View),
    new_adversary(Bot),
    once(adversary_action(View, none, Bot, _, First, _, _)),
    assertion(First \== teleport),
    Known = [portal_seen(portal(b),pair,active,To)|View.portals],
    once(adversary_action(View.put(portals,Known), none, Bot, _, Second, _, Intent)),
    assertion(Second == teleport),
    assertion(Intent.reason == shorter_known_route).

test(external_failure_uses_bfs) :-
    once(plan_route(command('missing-relic-rush-planner',[]), room7, room5, Route, Engine)),
    assertion(Route == [room6,room5]),
    assertion(Engine == local).

test(contested_item_does_not_fall_through_to_nearby_trap) :-
    Fixtures = [fixture(item(b),item(trap),position(54,51)),
                fixture(item(a),item(stun),position(50,51))],
    scenario(position(50,50), position(50,52), carried(ai), Fixtures, Before),
    resolve_round(Before, take_item, take_item, After, Events),
    assertion(Events == [item_taken(player,stun),rejected(ai,item_contested)]),
    assertion(After.consumed == [item(a)]),
    assertion(memberchk(ai-actor(position(50,52),0), After.actors)).

test(equal_distance_uses_same_identity_in_either_fixture_order) :-
    Trap = fixture(item(z),item(trap),position(48,50)),
    Safe = fixture(item(a),item(shield),position(52,50)),
    scenario(position(90,50), position(50,50), carried(player), [Trap,Safe], Before),
    resolve_round(Before, wait, inspect, Inspected, Events),
    assertion(Events == [inspected(ai,shield)]),
    AIState = Inspected.put(_{fixtures:[Safe,Trap], types:Before.types, treasure:ground(position(160,260),hidden)}),
    observe(ai, AIState, [], _, View),
    new_adversary(Bot),
    once(adversary_action(View, none, Bot, _, Action, _, _)),
    assertion(Action == take_item),
    resolve_round(AIState, wait, Action, After, Picked),
    assertion(Picked == [item_taken(ai,shield)]),
    assertion(After.consumed == [item(a)]).

test(repeated_blocked_portal_switches_to_walking) :-
    From = position(20,50), To = position(240,250), pair(From, To, Fixtures),
    scenario(position(50,150), From, carried(ai), Fixtures, Before),
    observe(ai, Before, [], _, Partial),
    View = Partial.put(portals, [portal_seen(portal(b),pair,active,To)|Partial.portals]),
    new_adversary(Bot),
    Failed = [attempt(teleport,room1,From,From),rejected(ai,portal_occupied)],
    adversary_feedback(Failed, Bot, First),
    adversary_feedback(Failed, First, Second),
    once(adversary_action(View, none, Second, _, Action, _, _)),
    assertion(Action = move(_)).

test(stale_session_cannot_apply_a_second_turn) :-
    once(start_match(none, seed(31), Initial)),
    once(play_turn(wait, Initial, Next, _)),
    assertion(\+ play_turn(wait, Initial, _, _)),
    assertion(current_tick(1)),
    once(play_turn(wait, Next, _, _)),
    assertion(current_tick(2)).

test(invalid_json_keeps_session_and_world_at_the_same_tick) :-
    once(start_match(none, seed(18), Session)),
    relic_rush_ui_bridge:request_json('{"command":"turn","action":{"kind":"move","x":45}}',
                                     none, Session, Next, Json),
    assertion(Next == Session),
    assertion(sub_atom(Json, _, _, _, '"ok":false')),
    assertion(current_tick(0)),
    relic_rush_ui_bridge:request_json('{"command":"turn","action":"guard"}',
                                     none, Next, Played, _),
    assertion(Played.view.tick =:= 1),
    assertion(current_tick(1)).

test(ai_supply_approach_has_a_deadline_and_yields_to_visible_relic) :-
    Chest = position(73,50),
    scenario(position(50,150), position(50,50), ground(position(150,250),hidden),
             [fixture(chest(a),chest(closed,shield),Chest)], Before),
    observe(ai, Before.put(tick,40), [], _, View),
    Goal = position(150,250),
    once(choose_tactic(View, Goal, search, Action, Purpose, Reason, Mission)),
    assertion(Action == move(Chest)),
    assertion(Purpose == supply), assertion(Reason == approach_supply),
    Mission = mission(supply,Chest,Until),
    Expired = View.put(_{tick:Until, mission:Mission}),
    assertion(\+ choose_tactic(Expired, Goal, search, _, _, _, _)),
    assertion(\+ choose_tactic(View, Goal, collect, _, _, _, _)).

test(ai_approaches_a_known_useful_portal_before_using_it) :-
    At = position(42,50), Exit = position(240,250), pair(At, Exit, Fixtures),
    scenario(position(50,150), position(20,50), carried(ai), Fixtures, Before),
    observe(ai, Before, [], _, Seen),
    Goal = position(250,150),
    assertion(\+ choose_tactic(Seen, Goal, deliver, _, portal, _, _)),
    Known = Seen.put(portals, [portal_seen(portal(b),pair,active,Exit)|Seen.portals]),
    once(choose_tactic(Known, Goal, deliver, Action, Purpose, Reason, _)),
    assertion(Action == move(At)),
    assertion(Purpose == portal), assertion(Reason == approach_portal),
    once(choose_tactic(Known.put(position,At), Goal, deliver, Jump, _, _, _)),
    assertion(Jump == teleport).

test(ai_intercepts_when_the_gate_beats_chasing_the_current_position) :-
    Carrier = position(150,50),
    scenario(Carrier, position(50,95), carried(player), [], NearGate),
    observe(ai, NearGate, [], _, Guarding),
    once(interception(Guarding, Target)),
    assertion(Target == position(50,100)),
    scenario(Carrier, position(240,50), carried(player), [], NearCarrier),
    observe(ai, NearCarrier, [], _, Pursuing),
    assertion(\+ interception(Pursuing, _)).

test(guard_does_not_spend_an_active_shield) :-
    scenario(position(50,50),position(55,50),carried(player),[],Initial),
    Equipped = [player-gear([],0,kit(none,0,2,[])),ai-gear([],0,none)],
    resolve_round(Initial.put(equipment,Equipped), guard, attack, Guarded, First),
    assertion(memberchk(defended(player,guard), First)),
    resolve_round(Guarded.put(fixtures,[]), wait, attack, _, Second),
    assertion(memberchk(defended(player,shield), Second)).

test(portal_under_attack_drops_relic_near_the_origin) :-
    From = position(26,270), Exit = position(274,270), pair(From,Exit,Fixtures),
    scenario(From,position(29,270),carried(player),Fixtures,Before),
    resolve_round(Before, teleport, attack, After, Events),
    assertion(memberchk(rejected(player,portal_blocked), Events)),
    assertion(memberchk(dropped(player), Events)),
    assertion(memberchk(player-actor(From,5), After.actors)),
    After.treasure = ground(position(X,Y),public),
    assertion(room_at(X,Y,room3)).

test(simultaneous_teleport_uses_tick_priority_for_one_exit) :-
    Entrance = position(26,270), Exit = position(274,270), pair(Entrance,Exit,Fixtures),
    P0 = position(24,270), A0 = position(28,270),
    scenario(P0,A0,carried(player),Fixtures,Before),
    resolve_round(Before, teleport, teleport, Odd, OddEvents),
    assertion(Odd.actors == [player-actor(Exit,0),ai-actor(A0,0)]),
    assertion(memberchk(teleported(player), OddEvents)),
    resolve_round(Before.put(tick,1), teleport, teleport, Even, EvenEvents),
    assertion(Even.actors == [player-actor(P0,0),ai-actor(Exit,0)]),
    assertion(memberchk(teleported(ai), EvenEvents)).

scenario(Player, Ai, Treasure, Fixtures, State) :-
    findall(Room-normal, room(Room,_), Types),
    State = state{tick:0, status:running, actors:[player-actor(Player,0),ai-actor(Ai,0)],
                  treasure:Treasure, fixtures:Fixtures, types:Types,
                  equipment:[player-gear([],0,none),ai-gear([],0,none)]}.

pair(First,Second,[fixture(portal(a),portal(pair,active),First),
                   fixture(portal(b),portal(pair,active),Second)]).

seeded_snapshot(Seed, snapshot(States,Events)) :-
    once(initialize_world(seed(Seed))),
    findall(State-Event,
            ( between(1,61,_), once(apply_round(wait,wait,Event)), world_snapshot(State) ), Pairs),
    pairs_keys_values(Pairs, States, Events).

:- end_tests(v2).
