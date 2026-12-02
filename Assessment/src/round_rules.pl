:- module(relic_rush_round, [resolve_round/5, relic_pickup_status/6]).

:- use_module(config, [game_parameter/2]).
:- use_module(world_map, [clear_segment/2, in_base/3, within_sight/3, distance/3,
                          cardinal_target/3, on_segment/4, legal_position/2]).
:- use_module(facilities, [attack_reach/2, barrier_clear/3, stop_at_barrier/4,
                           safe_relic_drop/3, facility_turn/4, defend_hit/5]).

resolve_round(Before, PlayerAction, AiAction, After, Events) :-
    Tick is Before.tick+1,
    memberchk(player-actor(P0, PStun), Before.actors),
    memberchk(ai-actor(A0, AStun), Before.actors),
    Treasure0 = Before.treasure,
    propose_move(player, PlayerAction, PStun, P0, Before, PProposal, PE),
    propose_move(ai, AiAction, AStun, A0, Before, AProposal, AE),
    resolve_travel(Tick, travel(P0,PProposal,PE), travel(A0,AProposal,AE), P1, A1),
    ( delivered(Treasure0, P0, A0, P1, A1, Winner) ->
        P2 = P1, A2 = A1, Treasure = Treasure0,
        Hit = none, Interaction = [won(Winner)], Status = won(Winner),
        Effects = effects{equipment:Before.equipment, consumed:[], broken:[], opened:[], stuns:[]},
        FacilityEvents = []
    ; facility_turn(Before, [player-PlayerAction, ai-AiAction], Facilities, FacilityEvents),
      resolve_interaction(Before, Tick, PlayerAction, AiAction, Facilities, Effects,
                          Treasure, Hit, Interaction),
      cancel_hit_move(Hit, P0, A0, P1, A1, P2, A2),
      game_parameter(max_ticks, Max),
      ( Tick >= Max -> Status = draw ; Status = running )
    ),
    next_stun(player, Hit, Effects.stuns, PStun, PlayerStun),
    next_stun(ai, Hit, Effects.stuns, AStun, AiStun),
    After = state{actors:[player-actor(P2, PlayerStun), ai-actor(A2, AiStun)],
                  tick:Tick, status:Status, treasure:Treasure, equipment:Effects.equipment,
                  consumed:Effects.consumed, broken:Effects.broken, opened:Effects.opened},
    move_outcome(player, PE, P0, PProposal, P1, P2, PlayerEvent),
    move_outcome(ai, AE, A0, AProposal, A1, A2, AiEvent),
    append([PlayerEvent, AiEvent, Interaction, FacilityEvents], Events).

propose_move(Actor, move(Target), Stun, Position, State, To, Event) :-
    !,
    ( Stun > 0 -> To = Position, Event = rejected(Actor, stunned)
    ; speed(Actor, State, Speed),
      movement_step(Position, Target, Speed, State.fixtures, To, Blocked),
      ( Blocked == none -> Event = none ; Event = rejected(Actor, Blocked) )
    ).
propose_move(Actor, teleport, Stun, Position, State, To, Event) :-
    !,
    ( Stun > 0 -> To = Position, Event = rejected(Actor, stunned)
    ; State.treasure == carried(Actor), game_parameter(portal_carry, false) ->
        To = Position, Event = rejected(Actor, portal_carry)
    ; portal_destination(State.fixtures, Position, Destination) ->
        member(Rival-actor(Other,_), State.actors), Rival \== Actor,
        game_parameter(collision_radius, Radius), distance(Other, Destination, Gap),
        ( Gap < Radius -> To = Position, Event = rejected(Actor, portal_occupied)
        ; To = Destination, Event = portal )
    ; To = Position, Event = rejected(Actor, no_portal) ).
propose_move(_, _, _, Position, _, Position, none).

portal_destination(Fixtures, From, Destination) :-
    game_parameter(interaction_radius, Radius),
    findall(D-Id-Pair, (member(fixture(Id,portal(Pair,active),At), Fixtures),
                      within_sight(From,At,Radius), distance(From,At,D)), Nearby),
    keysort(Nearby, [_-Source-Selected|_]),
    member(fixture(Target,portal(Selected,active),Destination), Fixtures), Target \== Source,
    Destination = position(X,Y), legal_position(X,Y), \+ in_base(_,X,Y),
    barrier_clear(Fixtures, Destination, Destination), !.

speed(Actor, State, Speed) :-
    ( State.treasure == carried(Actor) -> Key = carry_speed ; Key = move_speed ),
    game_parameter(Key, Speed).

movement_step(From, Target, Speed, Fixtures, To, Blocked) :-
    findall(Step, ( cardinal_target(From, Target, AxisTarget),
                    bounded_step(From, AxisTarget, Speed, Step),
                    clear_segment(From, Step) ), Open),
    ( member(Step, Open), barrier_clear(Fixtures, From, Step) -> To = Step, Blocked = none
    ; Open = [Step|_] -> stop_at_barrier(Fixtures, From, Step, To), Blocked = barrier
    ; distance(From, Target, D), D =:= 0 -> To = From, Blocked = none
    ; To = From, Blocked = wall ).

bounded_step(From, Target, Speed, To) :-
    distance(From, Target, D),
    ( D =< Speed -> To = Target
    ; Ratio is Speed/D, on_segment(From, Target, Ratio, To)
    ).

resolve_collision(Tick, P0, A0, P1, A1, Player, Ai) :-
    ( paths_clear(P0, P1, A0, A1) -> Player = P1, Ai = A1
    ; 1 is Tick mod 2 ->
        choose_separate_moves(P0, P1, A0, A1, Player, Ai)
    ; choose_separate_moves(A0, A1, P0, P1, Ai, Player)
    ).

choose_separate_moves(First0, First1, Second0, Second1, First, Second) :-
    ( First0 \== First1, paths_clear(First0, First1, Second0, Second0) ->
        First = First1, Second = Second0
    ; Second0 \== Second1, paths_clear(First0, First0, Second0, Second1) ->
        First = First0, Second = Second1
    ; partial_step(First0,First1,Second0,First) -> Second = Second0
    ; partial_step(Second0,Second1,First0,Second) -> First = First0
    ; First = First0, Second = Second0
    ).

% Jumping does not traverse the intervening map or collide along that line.
resolve_travel(Tick, travel(P0,P1,PE), travel(A0,A1,AE), Player, Ai) :-
    ( ( PE == portal ; AE == portal ) ->
        ( 1 is Tick mod 2 ->
            portal_collision(travel(P0,P1,PE), travel(A0,A1,AE), Player, Ai)
        ; portal_collision(travel(A0,A1,AE), travel(P0,P1,PE), Ai, Player) )
    ; resolve_collision(Tick, P0, A0, P1, A1, Player, Ai) ).

portal_collision(travel(F0,F1,FE), travel(S0,S1,SE), First, Second) :-
    travel_start(FE, F0, F1, FS), travel_start(SE, S0, S1, SS),
    ( paths_clear(FS,F1,SS,S1) -> First = F1, Second = S1
    ; paths_clear(FS,F1,S0,S0) -> First = F1, Second = S0
    ; paths_clear(F0,F0,SS,S1) -> First = F0, Second = S1
    ; First = F0, Second = S0 ).

travel_start(portal, _, Destination, Destination) :- !.
travel_start(_, From, _, From).

partial_step(From, To, Stationary, Stop) :-
    From \== To,
    between(1, 9, Back), Ratio is (10-Back)/10,
    on_segment(From, To, Ratio, Candidate),
    paths_clear(From, Candidate, Stationary, Stationary), !,
    Stop = Candidate.

paths_clear(position(PX, PY), position(QX, QY), position(AX, AY), position(BX, BY)) :-
    X is PX-AX, Y is PY-AY,
    DX is QX-BX-X, DY is QY-BY-Y,
    Speed2 is DX*DX+DY*DY,
    ( Speed2 =:= 0 -> T = 0 ; T is max(0, min(1, -(X*DX+Y*DY)/Speed2)) ),
    game_parameter(collision_radius, Min),
    (X+DX*T)^2+(Y+DY*T)^2 >= Min*Min.

move_event(_, rejected(Actor, Reason), _, _, _, [rejected(Actor, Reason)]) :- !.
move_event(Actor, none, Start, Proposal, End, Events) :-
    ( Start == End, Start \== Proposal -> Events = [rejected(Actor, collision)]
    ; Events = [] ).

move_outcome(Actor, portal, _, Proposal, _, End, Events) :- !,
    ( End == Proposal -> Events = [teleported(Actor)]
    ; Events = [rejected(Actor, portal_blocked)] ).
move_outcome(Actor, Event, Start, Proposal, End, _, Events) :-
    move_event(Actor, Event, Start, Proposal, End, Events).

delivered(carried(player), P0, _, P1, _, player) :- entered_base(player, P0, P1).
delivered(carried(ai), _, A0, _, A1, ai) :- entered_base(ai, A0, A1).

entered_base(Actor, position(X, Y), position(NX, NY)) :-
    \+ in_base(Actor, X, Y),
    once(in_base(Actor, NX, NY)).

resolve_interaction(State, Tick, PlayerAction, AiAction, Facilities, Effects, Treasure, Hit, Events) :-
    Actors = State.actors, Treasure0 = State.treasure,
    attack_result(player, PlayerAction, State, PAttack),
    attack_result(ai, AiAction, State, AAttack),
    pickup_result(player, PlayerAction, Actors, Treasure0, PTake),
    pickup_result(ai, AiAction, Actors, Treasure0, ATake),
    append([PAttack, AAttack, PTake, ATake], Attempts),
    include(is_rejection, Attempts, Rejections),
    ( memberchk(hit(Target, Position), Attempts) ->
        defend_hit(Target, State, Facilities, Effects, Defense),
        ( Defense == none ->
            Hit = Target, safe_relic_drop(Position, State.fixtures, Drop),
            Treasure = ground(Drop, public), Outcome = [dropped(Hit)]
        ; Hit = none, Treasure = Treasure0, Outcome = [defended(Target,Defense)] )
    ; pick_first(Tick, Attempts, Picker) ->
        Effects = Facilities, Hit = none, Treasure = carried(Picker), Outcome = [picked(Picker)]
    ; Effects = Facilities, Hit = none, Treasure = Treasure0, Outcome = []
    ),
    append(Rejections, Outcome, Events).

attack_result(Actor, attack, State, Result) :-
    !,
    Actors = State.actors,
    memberchk(Actor-actor(From, Stun), Actors),
    ( Stun > 0 -> Result = [rejected(Actor, stunned)]
    ; State.treasure = carried(Target), Target \== Actor,
      memberchk(Target-actor(To, _), Actors),
      memberchk(Actor-Gear, State.equipment), attack_reach(Gear, Radius),
      within_sight(From, To, Radius), barrier_clear(State.fixtures, From, To) ->
        Result = [hit(Target, To)]
    ; Result = [rejected(Actor, no_target)]
    ).
attack_result(_, _, _, []).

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

pick_first(Tick, Attempts, Actor) :-
    ( 1 is Tick mod 2 -> Preferred = player ; Preferred = ai ),
    ( memberchk(take(Preferred), Attempts) -> Actor = Preferred
    ; once(member(take(Actor), Attempts)) ).

is_rejection(rejected(_, _)).

cancel_hit_move(player, P0, _, _, A1, P0, A1) :- !.
cancel_hit_move(ai, _, A0, P1, _, P1, A0) :- !.
cancel_hit_move(none, _, _, P1, A1, P1, A1).

next_stun(Actor, Hit, Effects, Before, After) :-
    Remaining is max(0, Before-1),
    ( Actor == Hit -> game_parameter(stun_ticks, HitStun) ; HitStun = 0 ),
    ( memberchk(potion(Actor,PotionStun), Effects) -> true ; PotionStun = 0 ),
    ( memberchk(trap(Actor,TrapStun), Effects) -> true ; TrapStun = 0 ),
    After is max(TrapStun, Remaining+HitStun+PotionStun).
