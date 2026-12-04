:- use_module('../src/world', [initialize_world/0, initialize_world/2, world_snapshot/1, apply_round/2]).
:- use_module('../src/world_map', [npc/3, room/2, room_at/3, distance/3]).
:- use_module('../src/round_rules', [resolve_round/4]).
:- use_module('../src/npc_trade', [trade_turn/5]).
:- use_module('../src/roster', [turn_order/3]).
:- use_module('../src/knowledge_base', [observe/5]).
:- use_module('../src/strategies', [strategy_goal/4, risk_route/5, team_schedule/3]).
:- use_module('../src/planner', [plan_team/5]).
:- use_module('../src/game', [start_match/4, play_turn/4]).
:- use_module('../src/adversary', [new_adversary/1, adversary_action/7]).
:- use_module('../src/ui_bridge', []).
:- use_module(library(http/json)).

:- begin_tests(v24).

test(configured_roles_share_bases_and_have_independent_state,
     [forall(member(Mode-Count,[classic-2,challenge-3,team-4])),cleanup(initialize_world)]) :-
    initialize_world(dungeon(seed(19)),match(Mode,seeker)),
    world_snapshot(State),
    length(State.actors, Count),
    length(State.roster, Count),
    length(State.equipment, Count),
    length(State.trade.balances, Count),
    findall(At, member(_-actor(At,_), State.actors), Positions),
    sort(Positions, Unique), same_length(Positions,Unique),
    apply_round([], []), world_snapshot(After),
    assertion(After.tick == 1), assertion(After.roster == State.roster),
    assertion(After.actors == State.actors).

test(all_roles_rotate_first_and_only_one_picks_up, [setup(team_state(State)),cleanup(initialize_world)]) :-
    findall(First, (between(1,4,Tick), turn_order(State,Tick,[First|_])), Firsts),
    assertion(Firsts == [player,ai,ally,opponent]),
    Actions = [player-take,ai-take,ally-take,opponent-take],
    forall(nth0(BeforeTick, Firsts, Winner),
           ( resolve_round(State.put(tick,BeforeTick), Actions, After, [picked(Winner)]),
             assertion(After.treasure == carried(Winner)) )).

test(enemy_hit_wins_over_friendly_attempt, [setup(team_state(State)),cleanup(initialize_world)]) :-
    resolve_round(State.put(treasure,carried(ally)), [player-attack,ai-attack], Hit, Events),
    assertion(Events == [rejected(player,friendly_target),dropped(ally)]),
    assertion(memberchk(ally-actor(position(152,250),5),Hit.actors)).

test(simultaneous_hits_add_one_stun_and_cool_down_both_attackers,
     [setup(team_state(State)),cleanup(initialize_world)]) :-
    Before = State.put(treasure,carried(ally)),
    resolve_round(Before,[ai-attack,opponent-attack],After,[dropped(ally)]),
    assertion(memberchk(ally-actor(position(152,250),5),After.actors)),
    assertion(After.attack_ready_ticks == [ai-6,opponent-6]).

test(disjoint_moves_continue_during_a_collision, [setup(team_state(State)),cleanup(initialize_world)]) :-
    Actors = [player-actor(position(145,240),0),ai-actor(position(155,240),0),
              ally-actor(position(145,255),0),opponent-actor(position(155,265),0)],
    Actions = [player-move(position(155,240)),ai-move(position(145,240)),
               ally-move(position(155,255)),opponent-move(position(145,265))],
    resolve_round(State.put(actors,Actors),Actions,After,_),
    assertion(memberchk(ally-actor(position(155,255),0),After.actors)),
    assertion(memberchk(opponent-actor(position(145,265),0),After.actors)),
    forall((select(Id-actor(At,_),After.actors,Others), member(Other-actor(To,_),Others), Id @< Other),
           ( distance(At,To,Gap), assertion(Gap >= 1) )).

test(trap_and_stun_potion_update_independent_targets, [setup(team_state(State)),cleanup(initialize_world)]) :-
    selectchk(player-_,State.equipment,player-gear([stun],0),Equipment),
    Trap = fixture(trap(test),item(trap),position(152,250)),
    Before = State.put(_{equipment:Equipment,fixtures:[Trap]}),
    resolve_round(Before,[player-use(stun),ally-take_item(trap(test))],After,Events),
    assertion(Events == [used(player,stun),trapped(ally)]),
    assertion(memberchk(ally-actor(position(152,250),6),After.actors)),
    assertion(memberchk(ai-actor(position(154,250),12),After.actors)),
    assertion(memberchk(opponent-actor(position(156,250),0),After.actors)).

test(ally_can_deliver_before_enemy_attack, [setup(team_state(State)),cleanup(initialize_world)]) :-
    Actors = [player-actor(position(50,50),0),ai-actor(position(48,204),0),
              ally-actor(position(50,204),0),opponent-actor(position(250,150),0)],
    Before = State.put(_{actors:Actors, treasure:carried(ally)}),
    resolve_round(Before, [ally-move(position(50,196)),ai-attack], After, [won(player)]),
    assertion(After.status == won(player)),
    assertion(After.attack_ready_ticks == []),
    assertion(\+ resolve_round(After, [], _, _)).

test(last_merchant_item_is_committed_once, [cleanup(initialize_world)]) :-
    initialize_world(dungeon(seed(19)),match(team,seeker)),
    world_snapshot(State),
    once(npc(merchant,_,Position)),
    findall(Role-actor(Position,0), member(Role-_, State.actors), Actors),
    findall(Role-2, member(Role-_, State.actors), Balances),
    Trade = State.trade.put(balances,Balances),
    Before = State.put(_{actors:Actors,trade:Trade,tick:1}),
    Actions = [player-buy(stun),ai-buy(stun),ally-buy(stun),opponent-buy(stun)],
    once(trade_turn(Before, Actions, Before.put(tick,2), After, Events)),
    assertion(Events == [bought(ai,stun),rejected(ally,sold_out),
                        rejected(opponent,sold_out),rejected(player,sold_out)]),
    assertion(memberchk(ai-0,After.trade.balances)),
    assertion(memberchk(ally-2,After.trade.balances)).

test(seeker_prefers_unknown_and_changes_target_when_reserved, [cleanup(initialize_world)]) :-
    initialize_world(dungeon(seed(19)),match(team,seeker)),
    world_snapshot(State), observe(ally, State, [], _, Opening),
    findall(Room-normal, (room(Room,_), \+ memberchk(Room,[north_west,south_west])), Visited),
    View = Opening.put(_{room:west_gate,position:position(150,250),types:Visited,treasure:unknown}),
    once(strategy_goal(seeker,View,position(X,Y),search)), once(room_at(X,Y,First)),
    once(strategy_goal(seeker,View.put(reserved,[First]),position(U,V),search)),
    once(room_at(U,V,Second)), assertion(First \== Second).

test(hunter_intercepts_before_chasing, [cleanup(initialize_world)]) :-
    initialize_world(classic(seed(19)),match(classic,seeker)),
    world_snapshot(State),
    Actors = [player-actor(position(150,50),0),ai-actor(position(50,95),0)],
    observe(ai, State.put(_{actors:Actors,treasure:carried(player)}), [], _, View),
    once(strategy_goal(hunter,View.put(strategy,hunter),Intercept,intercept)),
    assertion(Intercept == position(50,100)).

test(runner_changes_paths_to_avoid_known_hazards_and_uses_known_portals, [cleanup(initialize_world)]) :-
    initialize_world(dungeon(seed(19)),match(team,runner)),
    world_snapshot(State), observe(ally, State, [], _, Opening),
    View = Opening.put(_{room:west_gate,position:position(150,250),enemies:[],portals:[]}),
    once(risk_route(View,west_gate,east_gate,[walk(First)|_],_)),
    once(risk_route(View.put(known_traps,[First]),west_gate,east_gate,Oneway,_)),
    assertion(\+ memberchk(walk(First),Oneway)),
    Portals = [portal_seen(a,pair,active,position(150,250)),
               portal_seen(b,pair,active,position(450,250))],
    once(risk_route(View.put(portals,Portals),west_gate,east_gate,Jump,Cost)),
    assertion(Jump == [jump(a,position(150,250),east_gate)]), assertion(Cost =:= 1).

test(team_selection_loads_runner_and_seeded_distinct_opponents, [cleanup(initialize_world)]) :-
    Team = options(team,runner,true),
    start_match(none,dungeon(seed(42)),Team,First),
    start_match(none,dungeon(seed(42)),Team,Second),
    assertion(First.brains =@= Second.brains),
    memberchk(ally-Ally, Second.brains), assertion(Ally.strategy == runner),
    memberchk(ai-Enemy, Second.brains), memberchk(opponent-Other,Second.brains),
    assertion(Enemy.strategy \== Other.strategy),
    play_turn(wait,Second,Next,_),
    assertion(Next.view.tick == 1),
    assertion(Next.view.position == Second.view.position),
    assertion(Next.brains \=@= Second.brains).

test(team_replays_with_the_same_seed_and_commands, [cleanup(initialize_world)]) :-
    replay_team(First),
    replay_team(Second),
    assertion(First == Second).

replay_team(Frames) :-
    start_match(none,dungeon(seed(42)),options(team,runner,true),Session),
    replay_team(20, Session, Frames).

replay_team(0, _, []) :- !.
replay_team(Ticks, Session, [Frame|Frames]) :-
    play_turn(wait, Session, Next, Events),
    world_snapshot(State),
    Frame = frame(State.actors,State.treasure,Events),
    Remaining is Ticks-1,
    replay_team(Remaining, Next, Frames).

test(challenge_protocol_reports_three_roles_and_hides_enemies, [cleanup(initialize_world)]) :-
    relic_rush_ui_bridge:request_json(
        '{"command":"new","match_mode":"challenge","seed":42}',
        none,none,Session,Json),
    atom_json_dict(Json,Packet,[value_string_as(atom)]),
    assertion(Packet.ok == true), assertion(Packet.match_mode == challenge),
    length(Packet.characters,3),
    forall((member(Role,Packet.characters), Role.side == ai),
           assertion(Role.position == null)),
    relic_rush_ui_bridge:request_json('{"command":"turn","action":"wait"}',
                                      none,Session,_,Reply),
    atom_json_dict(Reply,Turn,[value_string_as(atom)]),
    assertion(Turn.tick == 1).

test(team_uses_public_observations_and_can_take_over_public_tasks, [cleanup(initialize_world)]) :-
    start_match(none,dungeon(seed(42)),options(team,seeker,true),Session),
    memberchk(ai-Enemy, Session.brains), memberchk(opponent-Other, Session.brains),
    Public = Other.view.put(_{types:[north_west-item],
                              trade:Other.view.trade.put(intel,intel(north_archive,position(250,150),50))}),
    Trace = trace{private_intel:false,purpose:search,room:north_west},
    Updated = Other.put(_{view:Public,trace:Trace}),
    selectchk(opponent-_,Session.brains,opponent-Updated,Brains),
    At = position(550,254),
    Observed = Enemy.view.put(allies,[seen(opponent,At,1,ai)]),
    Match = Session.put(brains,Brains),
    relic_rush_game:team_view(Match, [], Observed, Shared),
    assertion(Shared.trade.intel == none), assertion(Shared.treasure == unknown),
    assertion(memberchk(north_west-item,Shared.types)),
    assertion(Shared.open_tasks == [north_west]),
    new_adversary(Bot),
    once(adversary_action(Shared,none,Bot,_,_,_,Intent)),
    assertion(Intent.purpose == takeover),
    assertion(Intent.room == north_west),
    selectchk(opponent-_,Brains,opponent-Updated.put(trace,Trace.put(private_intel,true)),Private),
    relic_rush_game:team_view(Match.put(brains,Private), [], Observed, Masked),
    assertion(Masked.open_tasks == []).

test(invalidated_team_plan_uses_fallback_and_rate_limits_retries, [cleanup(initialize_world)]) :-
    Backend = command('relic-rush-missing-planner',[]),
    open_team_objective(Backend, Session, At),
    Good = coordinated(ai,opponent,At,[move(ai,dungeon_ai,east_gate)]),
    team_schedule(Session.put(team_plan,Good), Kept, reused),
    assertion(Kept == Good),
    Stale = coordinated(ai,opponent,At,[move(ai,south_east,east_gate)]),
    team_schedule(Session.put(team_plan,Stale), Timer, fallback),
    assertion(Timer == cooldown(5)),
    team_schedule(Session.put(team_plan,Timer), Timer, none).

test(external_cooperation_requires_two_actors_and_a_surveyed_room,
     [condition(getenv('RELIC_RUSH_TEST_PLANNER_PYTHON',_)),cleanup(initialize_world)]) :-
    getenv('RELIC_RUSH_TEST_PLANNER_PYTHON',Python),
    Backend = command(Python,['-m',pyperplan]),
    open_team_objective(Backend, Session, At),
    once(plan_team(Backend,ai-dungeon_ai,opponent-dungeon_ai,
                   objective(north_east,dungeon_ai),Steps)),
    once(append(_, [explore_room(ai,north_east)|Later], Steps)),
    memberchk(take_relic(opponent,north_east),Later),
    last(Steps,deliver_relic(opponent,dungeon_ai)),
    once(team_schedule(Session, coordinated(Scout,Courier,At,Proposed), started)),
    assertion(Scout \== Courier),
    once(team_schedule(Session.put(team_plan,coordinated(Scout,Courier,At,Proposed)), _, reused)).

open_team_objective(Backend, Session, At) :-
    start_match(Backend,dungeon(seed(42)),options(challenge,seeker,true,[seeker,runner]), Opening),
    At = position(450,150),
    memberchk(ai-Brain,Opening.brains),
    Public = Brain.view.put(treasure,ground(At,seen)),
    selectchk(ai-_,Opening.brains,ai-Brain.put(view,Public),Brains),
    Session = Opening.put(brains,Brains).

team_state(State) :-
    initialize_world(classic(seed(19)),match(team,seeker)),
    world_snapshot(Opening),
    Actors = [player-actor(position(150,250),0),ai-actor(position(154,250),0),
              ally-actor(position(152,250),0),opponent-actor(position(156,250),0)],
    State = Opening.put(_{actors:Actors,treasure:ground(position(153,250),public),fixtures:[]}).

:- end_tests(v24).
