:- module(relic_rush_events, [room_event/5]).

:- use_module(config, [game_parameter/2]).
:- use_module(world_map, [distance/3]).
:- use_module(library(random), [random_permutation/2, random_member/2]).

% The caller supplies empty non-base rooms and commits the returned contents.
room_event(Tick, Eligible, Before, After, Event) :-
    ( game_parameter(event_check_interval, Interval), 0 is Tick mod Interval,
      game_parameter(event_probability, Probability), random_float < Probability,
      random_permutation([supply_drop,hidden_chest,portal_activation], Order),
      member(Kind, Order),
      apply_event(Kind, Tick, Eligible, Before, Updated) ->
        After = Updated, Event = Kind
    ; After = Before, Event = none ).

apply_event(portal_activation, _, Eligible, Before, After) :-
    findall(Room-Pair-State,
            ( member(Room-contents(_,_,Objects), Before),
              member(object(_,portal(Pair,State),_,_), Objects) ), Endpoints),
    member(A-Pair-State, Endpoints), member(B-Pair-State, Endpoints), A @< B,
    memberchk(A, Eligible), memberchk(B, Eligible),
    ( State == active -> New = inactive ; New = active ),
    maplist(switch_portal(Pair,New), Before, After).
apply_event(Kind, Tick, Eligible, Before, After) :-
    memberchk(Kind, [supply_drop,hidden_chest]),
    findall(Room-position(X,Y), placement(Eligible, Before, Room, X, Y), Candidates),
    Candidates \= [], random_member(Room-position(X,Y), Candidates),
    event_object(Kind, Tick, X, Y, Object),
    select(Room-contents(Id,Type,Objects), Before, Room-contents(Id,Type,[Object|Objects]), After).

switch_portal(Pair, State, Room-contents(Id,Type,Before), Room-contents(Id,Type,After)) :-
    maplist(switch_endpoint(Pair, State), Before, After).
switch_endpoint(Pair, State, object(Id,portal(Pair,_),X,Y), object(Id,portal(Pair,State),X,Y)) :- !.
switch_endpoint(_, _, Object, Object).

event_object(supply_drop, Tick, X, Y, object(supply(Tick),item(Kind),X,Y)) :-
    random_member(Kind, [shield,detection,stun,reach]).
event_object(hidden_chest, Tick, X, Y, object(chest(event(Tick)),chest(closed,Kind),X,Y)) :-
    random_member(Kind, [shield,detection]).

placement(Eligible, Contents, Room, X, Y) :-
    member(Room, Eligible), memberchk(Room-contents(_,_,Objects), Contents),
    game_parameter(event_object_limit, Limit),
    findall(Slot, (member(Object, Objects), object_slot(Object, Slot)), Slots),
    length(Slots, Count), Count + 2 =< Limit,
    member(X, [16,32,48,64,80]), member(Y, [16,32,48,64,80]),
    \+ ( member(Object, Objects), object_spot(Object, At),
         distance(position(X,Y), At, Gap), Gap < 8 ).

object_slot(_, stored).
object_slot(object(_,chest(closed,_),_,_), reserved_reward).

object_spot(object(_,_,X,Y), position(X,Y)).
object_spot(potion(X,Y,_), position(X,Y)).
object_spot(barricade(X,Y,_), position(X,Y)).
object_spot(relic(X,Y), position(X,Y)).
