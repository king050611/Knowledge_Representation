:- module(relic_rush_round, [resolve_round/5, resolve_round/4, relic_pickup_status/6,
                               attack_status/5, attack_cooldown/3, stun_immunity/3,
                               movement_step/5, travel_in_order/3, travel_in_order/4]).

:- use_module(config, [game_parameter/2]).
:- use_module(roster, [actor_side/3, rivals/3, turn_order/3]).
:- use_module(world_map, [clear_segment/2, in_base/3, within_sight/3, distance/3,
                          cardinal_target/3, on_segment/4, legal_position/2]).
:- use_module(facilities, [attack_reach/2,
                           safe_relic_drop/3, facility_turn/4, attack_path/4,
                           action_target/3, target_fixture/6]).

resolve_round(Before, Player, Ai, After, Events) :-
    resolve_round(Before, [player-Player,ai-Ai], After, Events).

resolve_round(Before, Actions, After, Events) :-
    Before.status == running,
    valid_actions(Before.actors, Actions),
    Tick is Before.tick+1,
    turn_order(Before, Tick, Order),
    maplist(proposal(Before, Actions), Before.actors, Proposals),
    travel_in_order(Order, Proposals, Travel),
    ( delivered(Before, Travel, Winner) ->
        Treasure = Before.treasure, Hit = none, Attackers = [], FinalTravel = Travel,
        Interaction = [won(Winner)], Status = won(Winner),
        Effects = effects{equipment:Before.equipment, consumed:[], opened:[], stuns:[]},
        FacilityEvents = []
    ; facility_turn(Before, Actions, Effects, FacilityEvents),
      resolve_interaction(Before, Order, Actions, Treasure, Hit, Attackers, Interaction),
      cancel_hit_move(Hit, Travel, Proposals, Order, FinalTravel),
      game_parameter(max_ticks, Max),
      ( Tick >= Max -> Status = draw ; Status = running )
    ),
    maplist(actor_after(Before,Hit,Effects.stuns,FinalTravel), Before.actors, Actors),
    update_attack_cooldowns(Before, Attackers, Tick, ReadyTicks),
    update_stun_immunity(Before, Actors, Tick, ImmuneUntil),
    Base = state{actors:Actors, tick:Tick, status:Status, treasure:Treasure,
                 attack_ready_ticks:ReadyTicks, stun_immune_until:ImmuneUntil,
                 equipment:Effects.equipment, consumed:Effects.consumed, opened:Effects.opened},
    ( get_dict(roster, Before, Roster) -> After = Base.put(roster,Roster) ; After = Base ),
    maplist(travel_event(Travel, FinalTravel), Proposals, MoveEvents),
    append(MoveEvents, Movement),
    append([Movement, Interaction, FacilityEvents], Events).

valid_actions(Actors, Actions) :-
    pairs_keys(Actions, Given),
    sort(Given, Unique), same_length(Given, Unique),
    forall(member(Id, Given), memberchk(Id-_, Actors)).

proposal(State, Actions, Actor-actor(From,Stun), Actor-travel(From,To,Event)) :-
    ( memberchk(Actor-Command, Actions) -> true ; Command = wait ),
    propose_move(Actor, Command, Stun, From, State, To, Event).

actor_after(Before, Hit, Effects, Travel, Actor-actor(_,Stun), Actor-actor(At,Remaining)) :-
    memberchk(Actor-travel(_,At,_), Travel),
    ( stun_immunity(Actor, Before, Immune), Immune > 0 -> Remaining = 0
    ; next_stun(Actor, Hit, Effects, Stun, Remaining) ).

travel_event(Travel, Final, Actor-travel(From,Proposed,Event), Outcome) :-
    memberchk(Actor-travel(_,BeforeHit,_), Travel),
    memberchk(Actor-travel(_,End,_), Final),
    move_outcome(Actor, Event, From, Proposed, BeforeHit, End, Outcome).

propose_move(Actor, move(Target), Stun, Position, State, To, Event) :-
    !,
    ( Stun > 0 -> To = Position, Event = rejected(Actor, stunned)
    ; speed(Actor, State, Speed),
      movement_step(Position, Target, Speed, To, Blocked),
      ( Blocked == none -> Event = none ; Event = rejected(Actor, Blocked) )
    ).
propose_move(Actor, Action, Stun, Position, State, To, Event) :-
    action_target(Action, teleport, Target), !,
    ( Stun > 0 -> To = Position, Event = rejected(Actor, stunned)
    ; State.treasure == carried(Actor), game_parameter(portal_carry, false) ->
        To = Position, Event = rejected(Actor, portal_carry)
    ; portal_destination(Target, State.fixtures, Position, Destination) ->
        game_parameter(collision_radius, Radius),
        ( member(Other-actor(At,_), State.actors), Other \== Actor,
          distance(At, Destination, Gap), Gap < Radius -> To = Position, Event = rejected(Actor, portal_occupied)
        ; To = Destination, Event = portal )
    ; To = Position, Event = rejected(Actor, no_portal) ).
propose_move(_, _, _, Position, _, Position, none).

portal_destination(Target, Fixtures, From, Destination) :-
    game_parameter(interaction_radius, Radius),
    target_fixture(Target, From, Radius, Fixtures, portal(_,active),
                    fixture(Source,portal(Selected,active),_)),
    member(fixture(Exit,portal(Selected,active),Destination), Fixtures), Exit \== Source,
    Destination = position(X,Y), legal_position(X,Y), \+ in_base(_,X,Y), !.

speed(Actor, State, Speed) :-
    ( State.treasure == carried(Actor) -> Key = carry_speed ; Key = move_speed ),
    game_parameter(Key, Speed).

movement_step(From, Target, Speed, To, Blocked) :-
    ( cardinal_target(From, Target, AxisTarget),
      bounded_step(From, AxisTarget, Speed, Step),
      clear_segment(From, Step) -> To = Step, Blocked = none
    ; distance(From, Target, D), D =:= 0 -> To = From, Blocked = none
    ; To = From, Blocked = wall ).

bounded_step(From, Target, Speed, To) :-
    distance(From, Target, D),
    ( D =< Speed -> To = Target
    ; Ratio is Speed/D, on_segment(From, Target, Ratio, To)
    ).

travel_in_order(Order, Proposals, Travel) :-
    travel_in_order(Order, Proposals, [], Travel).

travel_in_order(Order, Proposals, PassThrough, Travel) :-
    ( travel_clear(Proposals, PassThrough) -> Travel = Proposals
    ; maplist(travel_for(Proposals), Order, Ordered),
      maplist(still_travel, Ordered, Stationary),
      ( member(_-travel(_,_,portal), Ordered) -> AllowPartial = false ; AllowPartial = true ),
      ( select_safe_move(Ordered, [], Stationary, PassThrough, Selected) -> true
      ; AllowPartial == true, select_safe_partial(Ordered, Stationary, PassThrough, Selected) -> true
      ; Selected = [] ),
      accept_moves(Ordered, AllowPartial, Selected, Stationary, PassThrough, Travel)
    ).

travel_for(Proposals, Actor, Actor-Travel) :- memberchk(Actor-Travel, Proposals).
still_travel(Actor-travel(From,_,_), Actor-travel(From,From,none)).

% 只有可完整执行的移动都受阻时才尝试缩短步长。
select_safe_move([Actor-Move|Rest], Chosen, Pending, PassThrough, Result) :-
    ( Move = travel(From,To,_), From \== To,
      selectchk(Actor-_, Pending, Others),
      append(Chosen, Others, Occupied),
      safe_travel(Actor-Move, Occupied, PassThrough) ->
        Result = [Actor-Move|Chosen]
    ; select_safe_move(Rest, Chosen, Pending, PassThrough, Result) ).

select_safe_partial([Actor-travel(From,To,_)|Rest], Pending, PassThrough, Result) :-
    ( From \== To, selectchk(Actor-_, Pending, Others),
      between(1, 9, Back), Ratio is (10-Back)/10,
      on_segment(From, To, Ratio, End),
      safe_travel(Actor-travel(From,End,none), Others, PassThrough) ->
        Result = [Actor-travel(From,End,none)]
    ; select_safe_partial(Rest, Pending, PassThrough, Result) ).

accept_moves([], _, Selected, Stationary, _, Travel) :-
    exclude(travel_selected(Selected), Stationary, Unmoved),
    append(Selected, Unmoved, Travel).
accept_moves([Actor-Move|Rest], AllowPartial, Selected, Stationary, PassThrough, Travel) :-
    exclude(travel_selected(Selected), Stationary, Pending),
    ( memberchk(Actor-_, Selected) -> Next = Selected
    ; select_safe_move([Actor-Move], Selected, Pending, PassThrough, Next) -> true
    ; AllowPartial == true, append(Selected,Pending,Occupied),
      select_safe_partial([Actor-Move], Occupied, PassThrough, [Actor-Part]) -> Next = [Actor-Part|Selected]
    ; Next = Selected ),
    accept_moves(Rest, AllowPartial, Next, Stationary, PassThrough, Travel).

travel_selected(Selected, Actor-_) :- memberchk(Actor-_, Selected).

travel_clear(Travel) :- travel_clear(Travel, []).

travel_clear([], _).
travel_clear([Move|Rest], PassThrough) :-
    safe_travel(Move, Rest, PassThrough), travel_clear(Rest, PassThrough).

safe_travel(Actor-travel(From,To,Kind), Others, PassThrough) :-
    travel_start(Kind, From, To, Start),
    forall(member(Other-travel(OtherFrom,OtherTo,OtherKind), Others),
           ( ( memberchk(Actor-Other,PassThrough) ; memberchk(Other-Actor,PassThrough) ) -> true
           ; travel_start(OtherKind, OtherFrom, OtherTo, OtherStart),
             paths_clear(Start,To,OtherStart,OtherTo) )).

% 传送仅占用落点。
travel_start(portal, _, Destination, Destination) :- !.
travel_start(_, From, _, From).

paths_clear(position(PX, PY), position(QX, QY), position(AX, AY), position(BX, BY)) :-
    X is PX-AX, Y is PY-AY,
    DX is QX-BX-X, DY is QY-BY-Y,
    Speed2 is DX*DX+DY*DY,
    ( Speed2 =:= 0 -> T = 0 ; T is max(0, min(1, -(X*DX+Y*DY)/Speed2)) ),
    game_parameter(collision_radius, Min),
    (X+DX*T)^2+(Y+DY*T)^2 >= Min*Min.

move_outcome(_, rejected(Actor,Reason), _, _, _, _, [rejected(Actor,Reason)]).
move_outcome(Actor, portal, _, Proposal, _, End, Events) :-
    ( End == Proposal -> Events = [teleported(Actor)]
    ; Events = [rejected(Actor, portal_blocked)] ).
move_outcome(Actor, none, Start, Proposal, End, _, Events) :-
    ( Start == End, Start \== Proposal -> Events = [rejected(Actor, collision)]
    ; Events = [] ).

delivered(State, Travel, Side) :-
    State.treasure = carried(Actor),
    memberchk(Actor-travel(From,To,_), Travel),
    actor_side(State, Actor, Side), entered_base(Side, From, To).

entered_base(Side, position(X, Y), position(NX, NY)) :-
    \+ in_base(Side, X, Y),
    once(in_base(Side, NX, NY)).

resolve_interaction(State, Order, Actions, Treasure, Hit, Attackers, Events) :-
    findall(Attempt, (member(Actor-Action, Actions),
                     attack_result(Actor, Action, State, Result), member(Attempt, Result)), Attacks),
    findall(Attempt, (member(Actor-Action, Actions),
                     pickup_result(Actor, Action, State.actors, State.treasure, Result),
                     member(Attempt,Result)), Takes),
    findall(Attacker, member(hit(Attacker, _, _), Attacks), Attackers),
    append(Attacks, Takes, Attempts),
    include(is_rejection, Attempts, Rejections),
    ( memberchk(hit(_, Target, Position), Attacks) ->
        Hit = Target, safe_relic_drop(Position, State.fixtures, Drop),
        Treasure = ground(Drop, public), Outcome = [dropped(Hit)]
    ; member(Picker, Order), memberchk(take(Picker), Takes) ->
        Hit = none, Treasure = carried(Picker), Outcome = [picked(Picker)]
    ; Hit = none, Treasure = State.treasure, Outcome = []
    ),
    append(Rejections, Outcome, Events).

attack_result(Actor, attack, State, Result) :-
    !,
    attack_status(Actor, State, Target, To, Status),
    ( Status == ready -> Result = [hit(Actor, Target, To)] ; Result = [rejected(Actor,Status)] ).
attack_result(_, _, _, []).

attack_status(Actor, State, Target, To, Status) :-
    Actors = State.actors,
    memberchk(Actor-actor(From, Stun), Actors),
    ( Stun > 0 -> Status = stunned
    ; attack_cooldown(Actor, State, Remaining), Remaining > 0 -> Status = attack_cooldown
    ; State.treasure = carried(Target), Target \== Actor ->
        ( rivals(State, Actor, Target) ->
            memberchk(Target-actor(To, _), Actors), memberchk(Actor-Gear, State.equipment),
            attack_reach(Gear, Radius), attack_path(From, To, Radius, Status)
        ; Status = friendly_target )
    ; Status = no_target
    ).

attack_cooldown(Actor, State, Remaining) :-
    remaining_timer(attack_ready_ticks, Actor, State, Remaining).

stun_immunity(Actor, State, Remaining) :-
    remaining_timer(stun_immune_until, Actor, State, Remaining).

remaining_timer(Key, Actor, State, Remaining) :-
    ( get_dict(Key, State, Timers), memberchk(Actor-Deadline, Timers) ->
        Remaining is max(0, Deadline-State.tick)
    ; Remaining = 0 ).

update_attack_cooldowns(Before, Attackers, Tick, ReadyTicks) :-
    ( get_dict(attack_ready_ticks, Before, Previous) -> true ; Previous = [] ),
    game_parameter(attack_cooldown_ticks, Duration),
    findall(Actor-ReadyAt,
            ( member(Actor-_, Before.actors),
              ( memberchk(Actor, Attackers) -> ReadyAt is Tick+Duration
              ; memberchk(Actor-ReadyAt, Previous), ReadyAt > Tick )
            ), ReadyTicks).

update_stun_immunity(Before, Actors, Tick, ImmuneUntil) :-
    ( get_dict(stun_immune_until, Before, Previous) -> true ; Previous = [] ),
    game_parameter(stun_immunity_ticks, Duration),
    findall(Actor-Until,
            ( member(Actor-actor(_,0), Actors),
              ( memberchk(Actor-actor(_,Stun), Before.actors), Stun > 0 -> Until is Tick+Duration
              ; memberchk(Actor-Until, Previous), Until > Tick )
            ), ImmuneUntil).

pickup_result(Actor, take, Actors, Treasure, Result) :-
    !,
    memberchk(Actor-actor(From, Stun), Actors),
    ( Stun > 0 -> Result = [rejected(Actor, stunned)]
    ; Treasure = ground(To, _), relic_pickup_status(From, Stun, To, _, _, ready) ->
        Result = [take(Actor)]
    ; Result = [rejected(Actor, no_relic)]
    ).
pickup_result(_, _, _, _, []).

relic_pickup_status(From, Stun, To, Distance, Radius, Status) :-
    game_parameter(pickup_radius, Radius), distance(From, To, Distance),
    ( Stun > 0 -> Status = stunned
    ; Distance > Radius -> Status = out_of_range
    ; clear_segment(From, To) -> Status = ready
    ; Status = blocked ).

is_rejection(rejected(_, _)).

cancel_hit_move(none, Travel, _, _, Travel) :- !.
cancel_hit_move(Hit, Travel, Proposals, Order, Final) :-
    maplist(cancel_travel(Hit), Travel, Stopped),
    ( travel_clear(Stopped) -> Final = Stopped
    ; maplist(cancel_travel(Hit), Proposals, Retried),
      travel_in_order(Order, Retried, Final) ).

cancel_travel(Actor, Actor-travel(From,_,_), Actor-travel(From,From,none)) :- !.
cancel_travel(_, Move, Move).

next_stun(Actor, Hit, Effects, Before, After) :-
    Remaining is max(0, Before-1),
    ( Actor == Hit -> game_parameter(stun_ticks, HitStun) ; HitStun = 0 ),
    findall(Duration, member(potion(Actor,Duration), Effects), Potions), sum_list(Potions, PotionStun),
    ( memberchk(trap(Actor,TrapStun), Effects) -> true ; TrapStun = 0 ),
    % 本轮只递减旧眩晕，陷阱时长从下一次行动开始消耗。
    After is max(TrapStun, Remaining+HitStun+PotionStun).
