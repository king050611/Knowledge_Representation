:- module(relic_rush_movement, [movement_step/5, travel_in_order/3, travel_in_order/4,
                                 crossing_target/5, travel_clear/1]).

:- use_module(config, [game_parameter/2]).
:- use_module(world_map, [cardinal_target/3, clear_segment/2, distance/3, on_segment/4,
                          passage/3, room_center/2]).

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

% Try shorter steps only when all full steps are blocked.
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

% A portal occupies only its landing point.
travel_start(portal, _, Destination, Destination) :- !.
travel_start(_, From, _, From).

paths_clear(position(PX, PY), position(QX, QY), position(AX, AY), position(BX, BY)) :-
    X is PX-AX, Y is PY-AY,
    DX is QX-BX-X, DY is QY-BY-Y,
    Speed2 is DX*DX+DY*DY,
    ( Speed2 =:= 0 -> T = 0 ; T is max(0, min(1, -(X*DX+Y*DY)/Speed2)) ),
    game_parameter(collision_radius, Min),
    (X+DX*T)^2+(Y+DY*T)^2 >= Min*Min.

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
