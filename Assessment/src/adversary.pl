:- module(relic_rush_adversary,
          [new_adversary/1, refresh_adversary/2, adversary_feedback/3, adversary_feedback/4,
           adversary_action/6, adversary_action/7, planned_step/5, crossing_target/5]).

:- use_module(config, [game_parameter/2]).
:- use_module(world_map, [base/3, room/2, room_at/3, room_center/2, passage/3,
                          distance/3, within_sight/3, clear_segment/2, segment_distance/4,
                          cardinal_target/3, on_segment/4]).
:- use_module(room_contents, [relic_spawn/4]).
:- use_module(planner, [plan_route/5]).
:- use_module(facilities, [attack_reach/2, attack_path/4]).
:- use_module(tactics, [choose_tactic/7, interception/2]).
:- use_module(strategies, [strategy_goal/4, risk_route/5, escort_goal/2, reserved_room/2]).
:- use_module(roster, [view_side/2, carrying/1, chasing/1]).

new_adversary(bot([], none, none)).

% Refresh invalidates the route and observations. Keep the sweep schedule so
% repeated refreshes cannot send the AI back to its first room every time.
refresh_adversary(Bot, bot(Seen, none, none)) :-
    bot_state(Bot, Seen, _, _).

adversary_feedback(Events, Before, After) :- adversary_feedback(ai, Events, Before, After).

adversary_feedback(Actor, Events, Before, After) :-
    bot_state(Before, Seen, Route, Previous),
    ( memberchk(attempt(Action, Goal, From, To), Events) ->
        ( ( memberchk(rejected(Actor, Reason), Events)
          ; From == To, no_progress_action(Action), Reason = no_progress ) ->
            failure_count(Previous, Action, Goal, Count),
            After = bot(Seen, none, failure(Action,Goal,Reason,Count))
        ; Action == wait, From == To -> After = Before
        ; After = bot(Seen, Route, none) )
    ; ( memberchk(rejected(Actor,_), Events) -> refresh_adversary(Before, After)
      ; After = Before ) ).

bot_state(bot(Seen,Route,Failure), Seen, Route, Failure).
bot_state(bot(Seen,Route), Seen, Route, none).

no_progress_action(move(_)).
no_progress_action(teleport).
no_progress_action(teleport(_)).

failure_count(failure(Action,Goal,_,N), Action, Goal, Next) :- !, Next is N+1.
failure_count(_, _, _, 1).

adversary_action(View, Backend, Bot0, Bot, Action, Engine) :-
    adversary_action(View, Backend, Bot0, Bot, Action, Engine, _).

adversary_action(View, Backend, Bot0, Bot, Action, Engine, Intent) :-
    bot_state(Bot0, Previous, Cached, Failure),
    remember_room(View, Previous, Seen),
    Observed = bot(Seen, Cached, Failure),
    ( View.stun > 0 ->
        Action = wait, Bot = Observed, plan_engine(Cached, Engine),
        Intent = intent{purpose:stunned, room:View.room, route:[], reason:cannot_act, replanned:false}
    ; immediate_action(View, Action), \+ (Action == attack, repeated_failure(Failure, Action, View.room)) ->
        Bot = Observed, plan_engine(Cached, Engine),
        Intent = intent{purpose:interact, room:View.room, route:[], reason:available_interaction, replanned:false}
    ; destination(View, Seen, Target, Kind) ->
        select_strategy(View, Backend, Target, Kind, Cached, Failure, Plan, Engine, Action, Intent),
        Bot = bot(Seen, Plan, Failure)
    ; View.treasure == unknown, Previous \== [] ->
        adversary_action(View, Backend, bot([],none,Failure), Bot, Action, Engine, Intent)
    ; Action = wait, Bot = Observed, plan_engine(Cached, Engine),
      Intent = intent{purpose:wait, room:View.room, route:[], reason:no_destination, replanned:false}
    ).

select_strategy(View, Backend, Target, Kind, Cached, Failure, Plan, Engine, Action, Intent) :-
    ( Kind == deliver, delivery_step(View, Target, Action) ->
        Plan = Cached, plan_engine(Cached, Engine),
        view_side(View,Side), base(Side, Home, _),
        Intent = intent{purpose:deliver, room:Home, route:[], reason:immediate_delivery, replanned:false}
    ; \+ (Kind == deliver, get_dict(strategy,View,runner)),
      choose_tactic(View, Target, Kind, Action, Purpose, Reason, Mission),
      available_team_task(View, Purpose, Action),
      \+ repeated_failure(Failure, Action, View.room) ->
        Plan = Cached, plan_engine(Cached, Engine),
        Intent = intent{purpose:Purpose, room:View.room, route:[], reason:Reason,
                        replanned:false, mission:Mission}
    ; route_observations(View,Failure,TravelView),
      next_route(TravelView, Backend, Target, Cached, Plan, Engine, Proposed, Goal, Steps, Replanned),
      resolve_stall(View, Failure, Goal, Proposed, Action, Why),
      Intent = intent{purpose:Kind, room:Goal, route:Steps, reason:Why,
                      replanned:Replanned} ).

route_observations(View, failure(teleport(Id),_,_,Count), Travel) :-
    Count >= 2, exclude(portal_with_id(Id),View.portals,Portals), !,
    Travel = View.put(portals,Portals).
route_observations(View, _, View).

portal_with_id(Id, portal_seen(Id,_,_,_)).

available_team_task(View, Purpose, Action) :-
    \+ ( Purpose == supply,
         ( Action = move(position(X,Y)) -> once(room_at(X,Y,Room)) ; Room = View.room ),
         reserved_room(View, Room) ).

repeated_failure(failure(Action,Goal,_,Count), Action, Goal) :- Count >= 2.

resolve_stall(View, Failure, Goal, Proposed, Action, Reason) :-
    ( repeated_failure(Failure, Proposed, Goal), Proposed = move(Target),
      recovery_step(View, Target, Step) ->
        Action = move(Step), Reason = avoid_blocked_step
    ; Action = Proposed, Reason = advance_to_goal ).

recovery_step(View, Target, Step) :-
    View.position = position(X,Y), Target = position(TX,TY),
    member(Offset, [4,-4,8,-8]),
    ( TX =:= X -> NX is X+Offset, NY = Y ; TY =:= Y, NX = X, NY is Y+Offset ),
    Step = position(NX,NY),
    clear_segment(View.position, Step),
    game_parameter(collision_radius, Radius),
    \+ ( segment_distance(View.enemy,View.position,Step,Gap), Gap < Radius ), !.

delivery_step(View, Target, move(To)) :-
    game_parameter(carry_speed, Speed),
    cardinal_target(View.position, Target, Axis),
    distance(View.position, Axis, Distance), Fraction is min(1, Speed/Distance),
    on_segment(View.position, Axis, Fraction, To),
    view_side(View,Side), base(Side, Home, _), To = position(X,Y), once(room_at(X,Y,Home)), View.room \== Home,
    clear_segment(View.position, To).

remember_room(View, Before, Seen) :-
    ( View.treasure == unknown, \+ memberchk(View.room, Before) -> Seen = [View.room|Before]
    ; Seen = Before ).

plan_engine(route(_, _, _, Engine), Engine) :- !.
plan_engine(none, ready).

immediate_action(View, take) :-
    View.treasure = ground(Target, _),
    game_parameter(pickup_radius, Radius),
    within_sight(View.position, Target, Radius), !.
immediate_action(View, attack) :-
    chasing(View),
    \+ ( get_dict(attack_cooldown, View, Cooldown), Cooldown > 0 ),
    attack_reach(View.gear, Radius),
    ( get_dict(attack, View, Status), Status \== none -> Status == ready
    ; attack_path(View.position, View.enemy, Radius, ready) ), !.
immediate_action(View, use(stun)) :-
    chasing(View),
    View.enemy_stun =:= 0,
    View.gear = gear(Bag,_), memberchk(stun, Bag),
    base(View.enemy_side, _, Home),
    game_parameter(carry_speed, Speed),
    game_parameter(stun_potion_ticks, Duration),
    distance(View.enemy, Home, ExitGap),
    distance(View.position, View.enemy, ChaseGap),
    min(ExitGap,ChaseGap) =< Speed*Duration, !.
immediate_action(View, use(reach)) :-
    chasing(View),
    \+ ( get_dict(attack_cooldown, View, Cooldown), Cooldown > 1 ),
    View.gear = gear(Bag,0), memberchk(reach, Bag),
    View.enemy_stun =< 1,
    game_parameter(boosted_attack_radius, Radius),
    attack_path(View.position, View.enemy, Radius, ready), !.
destination(View, _, Target, intercept) :-
    ( get_dict(strategy,View,Strategy), Strategy \== classic ->
        strategy_goal(Strategy, View, Target, intercept)
    ; interception(View, Target) ), !.
destination(View, _, Target, pursue) :-
    chasing(View), !,
    approach_carrier(View, Target).
destination(View, _, Target, deliver) :-
    carrying(View), !,
    view_side(View,Side), base(Side, Home, Center),
    delivery_target(View, Home, Center, Target).
destination(View, _, Target, support) :-
    get_dict(open_tasks,View,_), escort_goal(View,Target), !.
destination(View, _, Target, collect) :-
    View.treasure = ground(Ground, _), !,
    approach_relic(View, Ground, Target).
destination(View, _, Target, collect) :-
    View.treasure == unknown, get_dict(trade, View, Trade),
    Trade.intel = intel(_,Ground,_), !,
    approach_relic(View, Ground, Target).
destination(View, _, Target, takeover) :-
    View.treasure == unknown, get_dict(open_tasks,View,Tasks),
    member(Room,Tasks), Room \== View.room, \+ reserved_room(View,Room),
    room_center(Room,Target), !.
destination(View, _, Target, search) :-
    get_dict(strategy,View,Strategy), strategy_goal(Strategy, View, Target, search), !.
destination(View, Seen, Target, search) :-
    search_rooms(View.tick, Rooms),
    findall(key(Conflict,Priority,Hops,Distance)-Point,
            ( member(Room, Rooms), \+ memberchk(Room, Seen), room_center(Room, Point),
              ( memberchk(Room, View.stale) -> Priority = 0 ; Priority = 1 ),
              ( reserved_room(View,Room) -> Conflict = 1 ; Conflict = 0 ),
              plan_route(none, View.room, Room, Route, _), length(Route, Hops),
              distance(View.position, Point, Distance) ), Choices),
    keysort(Choices, [_-Target|_]).

% 若遗物恰好在己方基地内被拾起，先出门再按同一交付规则返回。
delivery_target(View, Home, Center, Target) :-
    ( View.room == Home ->
        findall(Gap-Outside,
                ( passage(Home,Next,doorway(Axis,Fixed,Low,High)),
                  Mid is (Low+High)/2,
                  doorway_positions(Axis,Fixed,Mid,Next,Door,Outside),
                  distance(View.position,Door,Gap) ), Exits),
        keysort(Exits,[_-Target|_])
    ; Target = Center ).

approach_carrier(View, Target) :-
    View.enemy = position(X, Y), View.position = position(AX, AY),
    attack_reach(View.gear, Radius), Offset is min(3, Radius),
    ( once(room_at(X, Y, View.room)), distance(View.position, View.enemy, D), D > Offset ->
        TX is X+(AX-X)*Offset/D, TY is Y+(AY-Y)*Offset/D,
        Target = position(TX, TY)
    ; Target = View.enemy
    ).

approach_relic(View, Ground, Target) :-
    Ground = position(X, Y), View.position = position(AX, AY),
    game_parameter(pickup_radius, Radius),
    ( once(room_at(X, Y, View.room)), distance(View.position, Ground, D), D > Radius ->
        TX is X+(AX-X)*1.5/D, TY is Y+(AY-Y)*1.5/D,
        Target = position(TX, TY)
    ; Target = Ground
    ).

search_rooms(Tick, Rooms) :-
    game_parameter(refresh_interval, Interval),
    ( Tick < Interval ->
        findall(Room, relic_spawn(_, Room, _, _), Opening), list_to_set(Opening, Rooms)
    ; findall(Room, (room(Room, _), \+ base(_, Room, _)), Rooms)
    ).

next_route(View, _, Target, Cached, Plan, risk, Action, Goal, Steps, Replanned) :-
    get_dict(strategy,View,runner),
    Target = position(X,Y), once(room_at(X,Y,Goal)), Goal \== View.room,
    risk_route(View,View.room,Goal,[Leg|Rest],_),
    maplist(leg_room,[Leg|Rest],Steps),
    Plan = route(Goal,View.room,Steps,risk),
    ( Plan == Cached -> Replanned = false ; Replanned = true ),
    risk_action(View,Leg,Action), !.
next_route(View, Backend, Target, Cached, Plan, Engine, Action, Goal, Steps, Replanned) :-
    Target = position(X, Y), once(room_at(X, Y, Goal)),
    Here = View.room,
    ( Here == Goal ->
        Steps = [], Replanned = false,
        Plan = Cached, plan_engine(Cached, Engine),
        ( distance(View.position, Target, D), D < 0.01 -> Action = wait
        ; travel_action(View, Target, Action) )
    ; route_to(Backend, Here, Goal, Cached, Steps, Engine, Replanned),
      Plan = route(Goal, Here, Steps, Engine),
      Steps = [Next|_],
      crossing_target(Here, Next, View.position, View.enemy, Waypoint),
      travel_action(View, Waypoint, Action)
    ).

leg_room(walk(Room), Room).
leg_room(jump(_,_,Room), Room).

planned_step(View, move(_,_,Room), Bot, Action, Intent) :-
    risk_action(View,walk(Room),Proposed),
    bot_state(Bot,_,_,Failure),
    resolve_stall(View,Failure,Room,Proposed,Action,Reason),
    Intent = intent{purpose:team_move,room:Room,route:[Room],reason:Reason,replanned:false}.
planned_step(View, explore_room(_,Room), _, Action, Intent) :-
    room_center(Room,At), travel_action(View,At,Action),
    Intent = intent{purpose:team_explore,room:Room,route:[],reason:cooperative_plan,replanned:false}.
planned_step(View, take_relic(_,Room), _, Action, Intent) :-
    View.treasure = ground(At,_),
    ( immediate_action(View,take) -> Action = take ; travel_action(View,At,Action) ),
    Intent = intent{purpose:team_take,room:Room,route:[],reason:cooperative_plan,replanned:false}.

risk_action(View, walk(Next), Action) :-
    crossing_target(View.room,Next,View.position,View.enemy,Waypoint),
    travel_action(View,Waypoint,Action).
risk_action(View, jump(Id,At,_), Action) :-
    game_parameter(interaction_radius,Radius),
    ( within_sight(View.position,At,Radius) -> Action = teleport(Id)
    ; travel_action(View,At,Action) ).

travel_action(View, Target, Action) :-
    From = View.position,
    ( cardinal_target(From, Target, Axis), clear_segment(From, Axis) ->
        move_along(View, Axis, Action)
    ; Action = wait ).

move_along(View, Target, move(Sidestep)) :-
    View.enemy = Enemy,
    game_parameter(vision_radius, Range), within_sight(View.position, Enemy, Range),
    game_parameter(collision_radius, Clearance),
    segment_distance(Enemy, View.position, Target, Gap), Gap < Clearance,
    sidestep(View, Target, Enemy, Sidestep), !.
move_along(_, Target, move(Target)).

sidestep(View, position(TX,TY), Enemy, Position) :-
    View.position = position(X,Y),
    member(Offset,[4,-4]),
    ( TX =:= X -> MX is X+Offset, MY = Y
    ; TY =:= Y, MX = X, MY is Y+Offset ),
    Position = position(MX,MY),
    clear_segment(View.position, Position),
    game_parameter(collision_radius, Limit),
    segment_distance(Enemy, View.position, Position, Separation), Separation >= Limit.

route_to(_, Here, Goal, route(Goal, Here, Steps, Engine), Steps, Engine, false) :- !.
route_to(_, Here, Goal, route(Goal, _, [Here|Steps], Engine), Steps, Engine, false) :- !.
route_to(Backend, Here, Goal, _, Steps, Engine, true) :- plan_route(Backend, Here, Goal, Steps, Engine).

crossing_target(Here, Next, Position, Enemy, Target) :-
    once(passage(Here, Next, doorway(Axis, Boundary, Low, High))),
    Mid is (Low+High)/2,
    Side is (High-Low)/4,
    Offset is Mid-Side,
    doorway_positions(Axis, Boundary, Mid, Next, Center, CenterInside),
    ( distance(Enemy, Center, EnemyDistance), EnemyDistance < 3 ->
        doorway_positions(Axis, Boundary, Offset, Next, Door, Inside)
    ; Door = Center, Inside = CenterInside ),
    ( distance(Position, Door, D), D < 0.01 -> Target = Inside ; Target = Door ).

doorway_positions(x, X, Y, Next, position(X, Y), position(NX, Y)) :-
    once(room_center(Next, position(CX, _))),
    NX is X+2*sign(CX-X).
doorway_positions(y, Y, X, Next, position(X, Y), position(X, NY)) :-
    once(room_center(Next, position(_, CY))),
    NY is Y+2*sign(CY-Y).
