:- use_module('../src/wealth_rules').
:- use_module('../src/wealth_ai', [new_brain/1,next_actions/7]).
:- use_module('../src/wealth_knowledge', [observe_ai/3]).
:- use_module('../src/wealth_game', [begin_match/4,advance_match/4,request_json/5]).
:- use_module('../src/world_map', [base/3,room_at/3,within_sight/3]).
:- use_module(library(http/json), [atom_json_dict/3]).
:- use_module(library(plunit)).

:- begin_tests(wealth).

test(two_competitors_two_neutrals_and_one_boss) :-
    new_state(dungeon,42,First), new_state(dungeon,42,Second),
    assertion(First == Second),
    assertion(First.actors = [player-_,ai-_]),
    assertion(First.npcs = [merchant-_,thief-_]),
    assertion(First.boss.target == none),
    assertion(length(First.piles,7)),
    assertion(length(First.chests,10)),
    assertion(First.next_pile == 8).

test(exit_room_is_seeded_shared_and_excludes_both_spawns) :-
    findall(Room,
            ( between(1,12,Seed), new_state(dungeon,Seed,State),
              extraction_point(State,Room,At), position_room(At,Room),
              assertion(\+ base(_,Room,_)) ), Rooms),
    length(Rooms,12), sort(Rooms,[_,_|_]).

test(exit_has_no_opening_or_refreshed_loot, [forall(member(Map,[classic,dungeon]))]) :-
    new_state(Map,42,Opening),
    extraction_point(Opening,Exit,_),
    loot_in_room(Opening,Exit,[],[]),
    % Clear all supplies to force a refresh and put the boss outside the exit.
    base(ai,_,BossAt),
    State = Opening.put(_{tick:29,chests:[],piles:[],boss:Opening.boss.put(at,BossAt)}),
    empty_round(State,wait,wait,After,[]),
    assertion(After.chests \== []), assertion(After.piles \== []),
    loot_in_room(After,Exit,[],[]).

test(entering_exit_keeps_local_vision_and_successful_extraction_starts_spectating) :-
    begin_match(none,classic,42,Initial), World = Initial.world,
    change(World,player,_{at:position(95,50),explored:true},PlayerReady),
    change(PlayerReady,ai,_{at:position(250,150),stunned_until:8},Both),
    Boss = World.boss.put(at,position(250,250)),
    Scene = Both.put(_{exit_room:room4,boss:Boss,
                       chests:[chest(remote,position(250,155),closed)],piles:[]}),
    Session = Initial.put(world,Scene),
    packet(Session,Outside),
    assertion(Outside.spectator == null), assertion(Outside.boss == null),
    assertion(Outside.enemy == null),
    advance_match(move(105,50),Session,Entered,_), packet(Entered,AtExit),
    assertion(AtExit.room == room4), assertion(AtExit.exited == false),
    assertion(AtExit.spectator == null), assertion(AtExit.enemy == null),
    assertion(AtExit.boss == null),
    advance_match(extract,Entered,Exited,Events),
    assertion(memberchk(extracted(player,1),Events)),
    packet(Exited,Watching),
    assertion(Watching.exited == true), assertion(Watching.enemy == [250,150]),
    assertion(Watching.spectator.ai.action == stunned),
    assertion(Watching.spectator.boss.action == move),
    assertion(Watching.spectator.boss.target == ai),
    assertion(Watching.fixtures == []), assertion(\+ get_dict(ai_decision,Watching,_)),
    advance_match(wait,Exited,After,_), packet(After,PostExit),
    assertion(is_dict(PostExit.spectator)),
    assertion(PostExit.enemy == [250,150]).

test(leaving_spawn_creates_loot_and_depleted_empty_spawn_restocks) :-
    new_state(classic,42,Start),
    assertion(spawn_room(Start,player,room2)), assertion(spawn_room(Start,ai,room7)),
    loot_in_room(Start,room2,[],[]),
    locate(Start,player,position(50,105),AtDoor),
    empty_round(AtDoor,move(position(50,95)),wait,Left,[]),
    assertion(\+ spawn_room(Left,player,room2)), assertion(spawn_room(Left,ai,room7)),
    loot_in_room(Left,room2,[chest(_,_,closed)],[pile(_,_,_)]),
    exclude(in_room(room2),Left.chests,Chests),
    exclude(in_room(room2),Left.piles,Piles),
    Depleted = Left.put(_{tick:29,chests:Chests,piles:Piles}),
    locate(Depleted,player,position(50,150),Occupied),
    empty_round(Occupied,wait,wait,StillEmpty,[]),
    loot_in_room(StillEmpty,room2,[],[]),
    empty_round(Depleted,wait,wait,Refilled,[]),
    loot_in_room(Refilled,room2,[chest(_,_,closed)],[pile(_,_,_)]),
    loot_in_room(Refilled,room7,[],[]).

test(minotaur_moves_thirteen_when_runner_moves_ten) :-
    new_state(classic,42,Opening),
    State = Opening.put(boss,Opening.boss.put(at,position(20,50))),
    locate(State,player,position(20,60),Before),
    resolve_wealth_round(Before,move(position(80,60)),wait,hunt(none,move(position(80,50))),After,_),
    runner(After,player,Player), Player.at = position(P,60), After.boss.at = position(B,50),
    assertion(P =:= 30), assertion(B =:= 33).

test(sparse_supply_refills_only_its_assigned_rooms_and_types) :-
    new_state(classic,42,Opening),
    assertion(length(Opening.chests,3)), assertion(length(Opening.piles,2)),
    Opening.supply = supply(ChestRooms,CoinRooms),
    base(ai,_,BossAt),
    Empty = Opening.put(_{tick:29,chests:[],piles:[],boss:Opening.boss.put(at,BossAt)}),
    empty_round(Empty,wait,wait,Refilled,[]),
    findall(Room,(member(chest(_,At,closed),Refilled.chests),position_room(At,Room)),ChestSpots),
    findall(Room,(member(pile(_,At,_),Refilled.piles),position_room(At,Room)),CoinSpots),
    msort(ChestSpots,ExpectedChests), msort(ChestRooms,ExpectedChests),
    msort(CoinSpots,ExpectedCoins), msort(CoinRooms,ExpectedCoins).

test(separate_chest_ids_can_each_be_opened) :-
    new_state(classic,42,State),
    First = first, Second = second, At = position(140,250), OtherAt = position(150,250),
    Scene = State.put(chests,[chest(First,At,closed),chest(Second,OtherAt,closed)]),
    change(Scene,player,_{at:At,explored:true},Ready),
    empty_round(Ready,open(First),wait,Opened,[opened(player,_)]),
    assertion(memberchk(chest(Second,OtherAt,closed),Opened.chests)),
    locate(Opened,player,OtherAt,Next),
    runner(Next,player,Player), Tick is max(Next.tick,Player.stunned_until),
    empty_round(Next.put(tick,Tick),open(Second),wait,After,[opened(player,_)]),
    assertion(memberchk(chest(First,At,open),After.chests)),
    assertion(memberchk(chest(Second,OtherAt,open),After.chests)).

test(seed_pool_covers_all_four_chest_results) :-
    findall(Kind,
            ( between(1,40,Seed), new_state(classic,Seed,State),
              State.chests = [chest(Room,At,closed)|_],
              locate(State,player,At,Ready),
              empty_round(Ready,open(Room),wait,After,[opened(player,Reward)]),
              memberchk(chest(Room,At,open),After.chests),
              reward_kind(Reward,Kind) ), Outcomes),
    sort(Outcomes, Kinds),
    assertion(Kinds == [coins,fortune,stun,trap_gold,trap_stun]).

test(one_chest_one_reward_under_same_tick_contention) :-
    new_state(classic,6,State),
    State.chests = [chest(Room,position(X,Y),closed)|_], AX is X+2,
    locate(State,player,position(X,Y),PlayerAt),
    locate(PlayerAt,ai,position(AX,Y),Ready),
    empty_round(Ready,open(Room),open(Room),After,Events),
    assertion(Events = [opened(player,_),rejected(ai,no_chest)]),
    assertion(memberchk(chest(Room,position(X,Y),open),After.chests)).

test(fortune_is_consumed_on_next_gold_chest) :-
    between(1,40,Seed),
    new_state(classic,Seed,State),
    State.chests = [chest(Room,At,closed)|_],
    locate(State,player,At,Ready),
    empty_round(Ready,open(Room),wait,_,[opened(player,coins(Base))]), !,
    change(Ready,player,_{profit:true},Boosted),
    empty_round(Boosted,open(Room),wait,After,[opened(player,coins(Gain))]),
    runner(After,player,Player),
    assertion(Gain =:= Base*2), assertion(Player.profit == false).

test(merchant_charges_and_relocates_only_after_success) :-
    new_state(dungeon,42,State),
    memberchk(merchant-At,State.npcs), locate(State,player,At,Near),
    empty_round(Near,buy(fortune),wait,Unpaid,[rejected(player,insufficient_gold)]),
    assertion(Unpaid.npcs == State.npcs),
    change(Near,player,_{gold:9},Funded),
    empty_round(Funded,buy(fortune),wait,After,[bought(player,fortune,3,0)]),
    runner(After,player,Buyer),
    assertion(Buyer.gold == 6), assertion(Buyer.bag == [fortune]),
    memberchk(merchant-Moved,After.npcs),
    position_room(At,OldRoom), position_room(Moved,NewRoom),
    assertion(OldRoom \== NewRoom).

test(thief_proportions_are_atomic_with_integer_rounding) :-
    new_state(dungeon,42,State), memberchk(thief-At,State.npcs),
    change(State,player,_{at:At,gold:11},Ready),
    change(Ready,ai,_{gold:21},WithOpponent),
    empty_round(WithOpponent,buy(steal),wait,After,[bought(player,steal,4,10)]),
    runner(After,player,Player), runner(After,ai,Ai),
    assertion(Player.gold == 17), assertion(Ai.gold == 11),
    assertion(\+ memberchk(thief-At,After.npcs)),
    change(WithOpponent,ai,_{exited:true},Exited),
    empty_round(Exited,buy(steal),wait,Denied,[rejected(player,nothing_to_steal)]),
    runner(Denied,player,Balance), assertion(Balance.gold == 11),
    assertion(Denied.npcs == State.npcs).

test(thief_menu_submits_steal_and_relocates_thief) :-
    begin_match(none,dungeon,42,Session),
    World = Session.world.put(npcs,[thief-position(50,250),merchant-position(550,270)]),
    change(World,player,_{gold:11},Buyer),
    change(Buyer,ai,_{gold:21},Ready), Start = Session.put(world,Ready),
    packet(Start,Before),
    once((member(Choice,Before.interactions), Choice.type == steal)),
    assertion(Choice.offer == 4), assertion(Choice.confirm == true),
    Action = _{kind:interact,id:Choice.id,tick:Before.tick,session:Before.interaction_session},
    atom_json_dict(Request,_{command:turn,action:Action},[]),
    request_json(Request,none,Start,Next,Reply),
    atom_json_dict(Reply,After,[value_string_as(atom)]),
    assertion(After.gold == 17),
    assertion(memberchk(_{kind:bought,product:steal,cost:4,amount:10},After.events)),
    runner(Next.world,ai,Opponent), assertion(Opponent.gold == 11),
    memberchk(thief-NewAt,Next.world.npcs), position_room(NewAt,NewRoom),
    assertion(NewRoom \== dungeon_player).

test(thief_fee_can_round_down_to_zero) :-
    new_state(dungeon,42,State), memberchk(thief-At,State.npcs),
    locate(State,player,At,Near),
    change(Near,ai,_{gold:5},Ready),
    empty_round(Ready,buy(steal),wait,After,[bought(player,steal,0,2)]),
    runner(After,player,Player), assertion(Player.gold == 3),
    assertion(\+ memberchk(thief-At,After.npcs)).

test(paid_vision_reveals_only_the_boss_and_opponent_for_thirty_ticks) :-
    begin_match(none,dungeon,42,Session),
    World = Session.world.put(_{npcs:[thief-position(50,250),merchant-position(550,270)],
                                boss:boss{at:position(450,150),target:none}}),
    change(World,player,_{gold:6},Funded), Start = Session.put(world,Funded),
    packet(Start,Before), assertion(Before.enemy == null), assertion(Before.boss == null),
    request_json('{"command":"view","mode":"shared"}',none,Start,Start,Refused),
    atom_json_dict(Refused,Blocked,[]), assertion(Blocked.ok == false),
    advance_match(buy(vision),Start,Paid,Events),
    assertion(memberchk(bought(player,vision,2,0),Events)),
    packet(Paid,Visible),
    assertion(Visible.sight == 30), assertion(Visible.gold == 4),
    assertion(Visible.enemy \== null), assertion(Visible.boss \== null),
    assertion(\+ (member(Npc,Visible.npcs), get_dict(kind,Npc,merchant))),
    Expired = Paid.put(world,Paid.world.put(tick,31)),
    packet(Expired,Hidden), assertion(Hidden.enemy == null), assertion(Hidden.boss == null).

test(competitors_cannot_attack_each_other_or_see_attack_controls) :-
    hunt_state(Opening),
    change(Opening,player,_{explored:true},PlayerExplored),
    change(PlayerExplored,ai,_{explored:true},State),
    empty_round(State,attack,attack,After,[rejected(player,invalid_command),rejected(ai,invalid_command)]),
    assertion(After.actors == State.actors), assertion(After.piles == State.piles),
    begin_match(none,classic,42,Session),
    request_json('{"command":"turn","action":"attack"}',none,Session,_,Json),
    atom_json_dict(Json,Packet,[value_string_as(atom)]),
    assertion(memberchk(_{kind:rejected,reason:invalid_command},Packet.events)),
    assertion(\+ get_dict(attack,Packet,_)),
    assertion(\+ get_dict(attack,Packet.ranges,_)).

test(stun_potion_leaves_ai_vulnerable_to_boss) :-
    hunt_state(Opening),
    change(Opening,player,_{bag:[stun]},Prepared),
    change(Prepared,ai,_{gold:20},Before),
    empty_round(Before,use(stun,opponent),wait,Stunned,[used_stun(player,opponent)]),
    runner(Stunned,player,Player), assertion(Player.bag == []),
    runner(Stunned,ai,Ai), assertion(Ai.stunned_until == 13),
    assertion(boss_eligible(Stunned,ai)),
    resolve_wealth_round(Stunned,wait,move(position(150,278)),hunt(ai,wait),Hit,Events),
    assertion(Events == [rejected(ai,stunned),boss_hit(ai,12)]),
    runner(Hit,ai,Victim),
    assertion(Victim.at == Ai.at),
    assertion(Victim.gold == 8), assertion(Victim.stunned_until == 13).

test(player_selects_boss_and_suppresses_movement_and_attacks) :-
    begin_match(none,classic,42,Session),
    hunt_state(Opening),
    change(Opening,player,_{bag:[stun]},Prepared),
    Ready = Session.put(world,Prepared),
    packet(Ready,Before), assertion(Before.stun_targets == [opponent,boss]),
    request_json('{"command":"turn","action":{"kind":"use","potion":"stun","target":"boss"}}',
                 none,Ready,Next,Json),
    atom_json_dict(Json,After,[value_string_as(atom)]),
    assertion(After.boss.stun == 12),
    assertion(memberchk(_{kind:used_stun,target:boss},After.events)),
    assertion(After.gold == 20), assertion(After.inventory == []),
    BossAt = Next.world.boss.at,
    resolve_wealth_round(Next.world,wait,wait,hunt(player,move(position(165,250))),Still,[]),
    assertion(Still.boss.at == BossAt), boss_stun_left(Still,11),
    resolve_wealth_round(Still.put(tick,12),wait,wait,hunt(player,wait),Last,[]),
    boss_stun_left(Last,0),
    resolve_wealth_round(Last,wait,wait,hunt(player,wait),_,[boss_hit(player,12)]).

test(ai_can_choose_either_stun_target_by_the_boss_lock) :-
    hunt_state(Opening), change(Opening,ai,_{bag:[stun]},Armed),
    new_brain(Brain),
    Defend = Armed.put(boss,Armed.boss.put(target,ai)),
    next_actions(Defend,none,Brain,use(stun,boss),_,_,stun),
    Trap = Armed.put(boss,Armed.boss.put(target,player)),
    next_actions(Trap,none,Brain,use(stun,opponent),_,_,stun).

test(baseline_cannot_use_private_opponent_timers) :-
    hunt_state(Opening), change(Opening,ai,_{bag:[stun]},Armed),
    Visible = Armed.put(boss,Armed.boss.put(target,player)),
    change(Visible,player,_{boss_until:100,immune_until:100},Private),
    observe_ai(Visible,Observation,_), observe_ai(Private,Observation,_),
    new_brain(Brain),
    next_actions(Visible,none,Brain,Action,_,_,_),
    next_actions(Private,none,Brain,Action,_,_,_),
    assertion(Action == use(stun,opponent)).

test(boss_hits_for_sixty_percent_then_switches_and_respects_both_timers) :-
    hunt_state(State),
    boss_target(State,none,player),
    resolve_wealth_round(State,wait,wait,hunt(player,wait),Hit,[boss_hit(player,12)]),
    runner(Hit,player,Victim),
    assertion(Victim.gold == 8), assertion(Victim.stunned_until == 11),
    assertion(Victim.boss_until == 21), assertion(Hit.boss.target == ai),
    assertion(memberchk(pile(_,_,12),Hit.piles)),
    change(Hit,ai,_{exited:true},Solo),
    forall(between(1,20,Tick),
           assertion(\+ boss_eligible(Solo.put(tick,Tick),player))),
    Cool = Solo.put(tick,11),
    empty_round(Cool,move(position(160,250)),wait,Moved,[]),
    runner(Moved,player,Mobile), assertion(Mobile.at == position(160,250)),
    boss_target(Moved,ai,none),
    boss_target(Moved.put(tick,21),none,player),
    boss_target(Hit.put(tick,21),ai,player).

test(boss_walks_through_its_stunned_victim_on_the_way_to_the_other_runner) :-
    hunt_state(Opening),
    change(Opening,ai,_{at:position(190,250),stunned_until:10},Before),
    resolve_wealth_round(Before,wait,wait,hunt(player,wait),Hit,[boss_hit(player,12)]),
    boss_pass_through_left(Hit,player,10),
    boss_pass_through_left(Hit,ai,0),
    begin_match(none,classic,42,Session), packet(Session.put(world,Hit),Packet),
    assertion(Packet.boss_phasing == 10),
    assertion(Packet.enemy_boss_phasing == 0),
    new_brain(Brain),
    next_actions(Hit,none,Brain,wait,Hunt,_,_),
    resolve_wealth_round(Hit,wait,wait,Hunt,Chasing,[]),
    Chasing.boss.at = position(X,250), assertion(X =:= 163),
    runner(Chasing,player,Player), assertion(Player.at == position(154,250)).

test(phased_victim_still_blocks_other_runner_and_can_separate_from_boss_on_recovery) :-
    hunt_state(Opening), locate(Opening,ai,position(161,250),Before),
    resolve_wealth_round(Before,wait,wait,hunt(player,wait),Hit,[boss_hit(player,12)]),
    empty_round(Hit,wait,move(position(145,250)),Crowded,[]),
    runner(Crowded,ai,Ai), Ai.at = position(AX,250), assertion(AX >= 155),
    runner(Crowded,player,Victim),
    Boss = Crowded.boss.put(at,Victim.at),
    locate(Crowded,ai,position(190,250),Spaced),
    Recover = Spaced.put(_{tick:Victim.stunned_until,boss:Boss}),
    boss_pass_through_left(Recover,player,0),
    resolve_wealth_round(Recover,move(position(138,250)),wait,hunt(ai,move(position(190,250))),After,[]),
    After.boss.at = position(BX,250), assertion(BX =:= 167),
    runner(After,player,Recovered), Recovered.at = position(PX,250), assertion(PX =:= 144).

test(stun_from_another_source_does_not_let_boss_pass_through) :-
    hunt_state(Opening),
    change(Opening,player,_{stunned_until:10},Stunned),
    locate(Stunned,ai,position(190,250),Before),
    boss_pass_through_left(Before,player,0),
    resolve_wealth_round(Before,wait,wait,hunt(ai,move(position(190,250))),After,_),
    After.boss.at = position(X,250), assertion(X =< 153).

test(boss_can_hit_a_nearby_eligible_runner_when_the_lock_is_out_of_range) :-
    hunt_state(State), locate(State,ai,position(247,250),Ready),
    resolve_wealth_round(Ready,wait,wait,hunt(ai,wait),Hit,[boss_hit(player,12)]),
    assertion(Hit.boss.target == ai).

test(boss_honors_walls_and_player_collisions) :-
    new_state(classic,42,Starting),
    change(Starting,player,_{gold:20,at:position(29,98)},Ready),
    State = Ready.put(boss,boss{at:position(25,102),target:player}),
    \+ within_sight(position(25,102),position(29,98),11),
    resolve_wealth_round(State,wait,wait,hunt(player,wait),Next,[]),
    runner(Next,player,Player), assertion(Player.gold == 20).

test(a_dropped_pile_is_spendable_once) :-
    hunt_state(State),
    resolve_wealth_round(State,wait,wait,hunt(player,wait),Hit,[boss_hit(player,12)]),
    Hit.piles = [pile(Key,At,12)|Original],
    assertion(Original == State.piles),
    locate(Hit,ai,At,Near),
    empty_round(Near,wait,collect(Key),Picked,[collected(ai,12)]),
    assertion(Picked.piles == Original),
    runner(Picked,ai,Collector), assertion(Collector.gold == 13).

test(extraction_freezes_score_and_compares_two_successful_extractions) :-
    new_state(classic,42,State),
    empty_round(State,extract,wait,_,[rejected(player,no_exit)]),
    change(State,player,_{explored:true,gold:9},AtSpawn),
    empty_round(AtSpawn,extract,wait,_,[rejected(player,no_exit)]),
    extraction_point(State,Room,position(X,Y)), OtherX is X+3,
    change(AtSpawn,player,_{at:position(X,Y)},First),
    change(First,ai,_{at:position(OtherX,Y),explored:true,gold:10},Both),
    position_room(position(OtherX,Y),Room),
    interaction_choices(Both,player,PlayerChoices),
    interaction_choices(Both,ai,AiChoices),
    assertion(memberchk(option(extract,extract,position(X,Y),none),PlayerChoices)),
    assertion(memberchk(option(extract,extract,position(X,Y),none),AiChoices)),
    empty_round(Both,extract,wait,Exited,[extracted(player,9)]),
    assertion(Exited.status == running),
    assertion(\+ boss_eligible(Exited,player)),
    empty_round(Exited,wait,extract,Final,[extracted(ai,10),settled(won(ai))]),
    assertion(Final.status == won(ai)),
    assertion(\+ empty_round(Final,wait,wait,_,_)).

test(tied_extractions_and_deadline_disqualify_actors_left_behind) :-
    new_state(classic,42,State),
    extraction_point(State,_,position(X,Y)), OtherX is X+3,
    change(State,player,_{at:position(X,Y),explored:true,gold:7},P),
    change(P,ai,_{at:position(OtherX,Y),explored:true,gold:7},Both),
    empty_round(Both,extract,extract,Tied,Events),
    assertion(Tied.status == draw), assertion(memberchk(settled(draw),Events)),
    change(Both,ai,_{gold:500},Unextracted),
    End is Unextracted.limit-1,
    empty_round(Unextracted.put(tick,End),extract,wait,Final,_),
    assertion(Final.status == won(player)).

test(stale_menu_does_not_advance_or_spend_a_tick) :-
    begin_match(none,dungeon,42,Session),
    request_json('{"command":"turn","action":{"kind":"interact","id":1,"tick":33,"session":0}}',
                 none,Session,Session,Json),
    atom_json_dict(Json,Packet,[value_string_as(atom)]),
    assertion(Packet.tick == 0),
    assertion(memberchk(_{kind:rejected,reason:stale_interaction},Packet.events)).

test(interleaved_sessions_validate_interactions_on_their_own_map) :-
    begin_match(none,classic,42,Classic),
    extraction_point(Classic.world,_,At),
    change(Classic.world,player,_{at:At,explored:true},World),
    Session = Classic.put(world,World),
    interaction_choices(World,player,[option(extract,_,_,_)|_]),
    begin_match(none,dungeon,43,_),
    atom_json_dict(Request,_{command:turn,action:_{kind:interact,session:Session.id,tick:0,id:1}},[]),
    request_json(Request,none,Session,_,Response),
    atom_json_dict(Response,Packet,[value_string_as(atom)]),
    assertion(Packet.exited == true),
    assertion(Packet.tick == 1).

test(ai_can_play_a_bounded_match) :-
    new_state(classic,42,Initial), new_brain(Brain),
    finish(Initial,Brain,After),
    assertion(After.status \== running),
    runner(After, ai, Ai),
    assertion(Ai.explored == true).

finish(State, _, State) :- State.status \== running, !.
finish(State, Brain, Final) :-
    next_actions(State,none,Brain,Ai,Hunt,Next,_),
    resolve_wealth_round(State,wait,Ai,Hunt,After,_),
    finish(After,Next,Final).

hunt_state(State) :-
    new_state(classic,42,Opening),
    change(Opening,player,_{at:position(154,250),gold:20,explored:true},P),
    change(P,ai,_{at:position(150,258),explored:true},Both),
    State = Both.put(boss,boss{at:position(150,250),target:none}).

packet(Session, Result) :-
    request_json('{"command":"view"}',none,Session,Session,Json),
    atom_json_dict(Json,Result,[value_string_as(atom)]).

empty_round(State, P, A, After, Events) :-
    resolve_wealth_round(State,P,A,hunt(none,wait),After,Events).

locate(State,Id,At,After) :- change(State,Id,_{at:At},After).
change(State,Id,Fields,After) :-
    runner(State,Id,Actor), put_dict(Fields,Actor,Updated),
    selectchk(Id-Actor,State.actors,Id-Updated,Actors),
    After = State.put(actors,Actors).

loot_in_room(State,Room,Chests,Piles) :-
    include(in_room(Room),State.chests,Chests),
    include(in_room(Room),State.piles,Piles).

in_room(Room, Fixture) :- arg(2,Fixture,At), position_room(At,Room).

position_room(position(X,Y),Room) :- once(room_at(X,Y,Room)).

reward_kind(coins(_),coins).
reward_kind(potion(Potion),Potion) :- memberchk(Potion,[fortune,stun]).
reward_kind(trap(gold,_),trap_gold).
reward_kind(trap(stun,_),trap_stun).

:- end_tests(wealth).
