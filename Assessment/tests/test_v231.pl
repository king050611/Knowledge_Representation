:- use_module('../src/config', [game_parameter/2]).
:- use_module('../src/world', [initialize_world/0, world_snapshot/1]).
:- use_module('../src/world_map', [npc/3]).
:- use_module('../src/round_rules', [resolve_round/5, attack_status/5]).
:- use_module('../src/knowledge_base', [observe/5]).
:- use_module('../src/interaction', [interaction_options/2]).
:- use_module('../src/game', [start_match/3]).
:- use_module('../src/player', [text_command/2]).
:- use_module('../src/npc_trade', [trade_turn/6]).
:- use_module('../src/ui_bridge', []).
:- use_module(library(http/json), [atom_json_dict/3]).

:- begin_tests(v231).

test(attack_bounds_and_pickup_are_independent) :-
    classic_state([],carried(ai),State),
    forall(member(Gap-Reach-Expected,[4-0-ready,5-0-ready,5.01-0-attack_out_of_range,
                                      15-3-ready,15.01-3-attack_out_of_range]),
           ( X is 50+Gap,
             St = State.put(_{actors:[player-actor(position(50,50),0),ai-actor(position(X,50),0)],
                              equipment:[player-gear([],Reach,none),ai-gear([],0,none)]}),
             attack_status(player,St,ai,_,Expected) )),
    assertion(game_parameter(pickup_radius,10)).

test(attack_distinguishes_wall_barrier_carry_and_stun) :-
    classic_state([],carried(ai),State),
    Walls = State.put(actors,[player-actor(position(98,72),0),ai-actor(position(102,72),0)]),
    attack_status(player,Walls,ai,_,attack_wall),
    Barrier = fixture(barrier(sample),barrier(active),position(52,54)),
    Close = [player-actor(position(50,50),0),ai-actor(position(55,50),0)],
    attack_status(player,State.put(_{fixtures:[Barrier],actors:Close}),ai,_,attack_blocked),
    attack_status(player,State.put(treasure,ground(position(52,50),hidden)),_,_,no_target),
    Stunned = State.put(actors,[player-actor(position(50,50),1),ai-actor(position(60,50),0)]),
    attack_status(player,Stunned,_,_,stunned).

test(player_and_ai_hit_at_the_same_boundary) :-
    classic_state([],carried(ai),Initial),
    Actors = [player-actor(position(50,50),0),ai-actor(position(55,50),0)],
    State = Initial.put(actors,Actors),
    resolve_round(State,attack,wait,_,[dropped(ai)]),
    resolve_round(State.put(treasure,carried(player)),wait,attack,_,[dropped(player)]).

test(relic_action_comes_only_from_the_actors_observation) :-
    classic_state([],ground(position(60,50),hidden),Initial),
    State = Initial.put(actors,[player-actor(position(50,50),0),ai-actor(position(250,150),0)]),
    observe(player,State,[],_,View),
    interaction_options(View,[option(take,relic,position(60,50),ready,false,none)]),
    observe(ai,State,[],_,Ai), assertion(Ai.treasure == unknown), interaction_options(Ai,[]),
    resolve_round(State,take,wait,After,[picked(player)]),
    assertion(After.treasure == carried(player)),
    resolve_round(State.put(treasure,ground(position(61,50),hidden)),take,wait,_,[rejected(player,no_relic)]).

test(unknown_items_offer_only_pickup_and_keep_their_identity) :-
    Items = [fixture(item(a),item(trap),position(48,50)),fixture(item(b),item(reach),position(52,50))],
    classic_state(Items,ground(position(150,250),hidden),State),
    observe(player,State,[],_,Hidden), interaction_options(Hidden, Options),
    assertion(Options == [option(take_item(item(a)),unknown,position(48,50),ready,false,none),
                          option(take_item(item(b)),unknown,position(52,50),ready,false,none)]),
    resolve_round(State,take_item(item(b)),wait,Taken,[item_taken(player,reach)]),
    assertion(Taken.consumed == [item(b)]),
    resolve_round(State,take_item(item(missing)),wait,Untouched,[rejected(player,no_item)]),
    assertion(Untouched.consumed == []).

test(exact_coin_and_chest_choices_use_distinct_ids, [cleanup(initialize_world)]) :-
    start_match(none,dungeon(seed(42)),_), world_snapshot(Initial),
    Fixtures = [fixture(coin(a),coin,position(46,250)),fixture(coin(b),coin,position(54,250)),
                fixture(chest(a),chest(closed,reach),position(50,260))],
    State = Initial.put(fixtures,Fixtures),
    observe(player,State,[],_,View), interaction_options(View,Options),
    assertion(length(Options,3)),
    resolve_round(State,take_coin(coin(b)),wait,Core,[]),
    once(trade_turn(State,take_coin(coin(b)),wait,Core,After,[coin_taken(player,1)])),
    assertion(After.consumed == [coin(b)]),
    resolve_round(State,open_chest(chest(a)),wait,Opened,[opened(player)]),
    assertion(Opened.opened == [chest(a)]).

test(selected_portal_and_barrier_keep_their_source_identity) :-
    Fixtures = [fixture(portal(a),portal(first,active),position(48,50)),
                fixture(portal(b),portal(second,active),position(52,50)),
                fixture(portal(c),portal(first,active),position(140,250)),
                fixture(portal(d),portal(second,active),position(240,250)),
                fixture(barrier(a),barrier(active),position(50,55)),
                fixture(barrier(b),barrier(active),position(55,50)),
                fixture(barrier(far),barrier(active),position(61,50))],
    classic_state(Fixtures,ground(position(150,250),hidden),State),
    observe(player,State,[],_,View), interaction_options(View,Options),
    assertion(memberchk(option(teleport(portal(b)),portal,position(52,50),ready,false,none),Options)),
    assertion(memberchk(option(break(barrier(b)),barrier,position(55,50),ready,false,none),Options)),
    assertion(\+ memberchk(option(break(barrier(far)),_,_,_,_,_),Options)),
    resolve_round(State,break(barrier(far)),wait,_,[rejected(player,no_barrier)]),
    resolve_round(State,teleport(portal(b)),wait,Teleported,[teleported(player)]),
    assertion(memberchk(player-actor(position(240,250),0),Teleported.actors)),
    resolve_round(State,break(barrier(b)),wait,First,[breaking(player)]),
    resolve_round(First.put(fixtures,Fixtures),break(barrier(b)),wait,Last,[broke(player)]),
    assertion(Last.broken == [barrier(b)]).

test(trade_requires_confirmation_and_uses_current_eligibility, [cleanup(initialize_world)]) :-
    start_match(none,dungeon(seed(42)),_), world_snapshot(Initial),
    npc(merchant,_,Merchant), Merchant = position(X,Y), NearX is X-10, FarX is X-11,
    Market = Initial.put(actors,[player-actor(position(NearX,Y),0),ai-actor(position(550,250),0)]),
    observe(player,Market,[],_,View), interaction_options(View,Options),
    assertion(memberchk(option(buy(reach),reach,Merchant,ready,true,
                              offer{product:reach,price:1,stock:2}),Options)),
    assertion(memberchk(option(buy(stun),stun,Merchant,insufficient_gold,true,_),Options)),
    Far = Market.put(actors,[player-actor(position(FarX,Y),0),ai-actor(position(550,250),0)]),
    observe(player,Far,[],_,Outside), interaction_options(Outside,FarOptions),
    assertion(\+ memberchk(option(buy(_),_,_,_,_,_),FarOptions)),
    npc(thief,_,Thief), Thief = position(TX,TY), NearTX is TX-10,
    Den = Initial.put(actors,[player-actor(position(NearTX,TY),0),ai-actor(position(550,250),0)]),
    observe(player,Den,[],_,Unfunded), interaction_options(Unfunded,Unavailable),
    assertion(memberchk(option(buy(intel),intel,Thief,insufficient_gold,true,_),Unavailable)),
    Funded = Den.put(trade,Den.trade.put(balances,[player-2,ai-1])),
    observe(player,Funded,[],_,AtThief), interaction_options(AtThief,Offers),
    assertion(memberchk(option(buy(intel),intel,Thief,ready,true,offer{price:2,duration:60}),Offers)).

test(stale_and_unavailable_protocol_choices_leave_the_tick_unchanged, [cleanup(initialize_world)]) :-
    start_match(none,dungeon(seed(42)),Session),
    Bad = '{"command":"turn","action":{"kind":"interact","id":1,"tick":0,"session":-1}}',
    relic_rush_ui_bridge:request_json(Bad,none,Session,Next,Json),
    assertion(Next == Session),
    atom_json_dict(Json,Packet,[value_string_as(atom)]),
    assertion(Packet.interactions == []), assertion(Packet.tick == 0),
    assertion(\+ get_dict(guard,Packet,_)),
    assertion(memberchk(_{kind:rejected,actor:player,reason:stale_interaction},Packet.events)).

test(merchant_confirmation_commits_once_and_replaying_selection_is_rejected, [cleanup(initialize_world)]) :-
    start_match(none,dungeon(seed(42)),Initial),
    npc(merchant,_,position(X,Y)), PX is X-10,
    Actors = [player-actor(position(PX,Y),0),ai-actor(position(550,250),0)],
    once(retract(relic_rush_world:live_world(world(_,Contents,0,running,Meta)))),
    assertz(relic_rush_world:live_world(world(Actors,Contents,0,running,Meta))),
    world_snapshot(State), observe(player,State,[],Memory,View),
    Session = Initial.put(_{view:View,player:Memory}),
    relic_rush_ui_bridge:request_json('{"command":"view"}',none,Session,Session,BeforeJson),
    atom_json_dict(BeforeJson,Before,[value_string_as(atom)]),
    assertion(Before.tick == 0), assertion(Before.trade.gold == 1),
    member(Choice,Before.interactions), Choice.type == reach, !,
    Request = _{command:turn,action:_{kind:interact,id:Choice.id,tick:0,session:Before.interaction_session}},
    atom_json_dict(Line,Request,[]),
    relic_rush_ui_bridge:request_json(Line,none,Session,Paid,ResultJson),
    atom_json_dict(ResultJson,Result,[value_string_as(atom)]),
    assertion(Result.tick == 1), assertion(Result.trade.gold == 0),
    assertion(Result.inventory == [reach]),
    assertion(memberchk(_{product:reach,price:1,stock:1},Result.trade.offers)),
    relic_rush_ui_bridge:request_json(Line,none,Paid,Paid,ReplayJson),
    atom_json_dict(ReplayJson,Replay,[value_string_as(atom)]),
    assertion(Replay.tick == 1), assertion(Replay.trade.gold == 0),
    assertion(memberchk(_{kind:rejected,actor:player,reason:stale_interaction},Replay.events)).

test(console_shortcuts_distinguish_interaction_and_east) :-
    once(text_command("e", interact)), once(text_command("interact", interact)),
    once(text_command("east", direction(e))), assertion(\+ text_command("guard",_)).

classic_state(Fixtures,Treasure,State) :-
    findall(Room-normal,relic_rush_map:room(Room,_),Types),
    State = state{tick:0,status:running,types:Types,fixtures:Fixtures,treasure:Treasure,
                  actors:[player-actor(position(50,50),0),ai-actor(position(60,50),0)],
                  equipment:[player-gear([],0,none),ai-gear([],0,none)]}.

:- end_tests(v231).
