:- module(relic_rush_roster,
          [ match_roster/4, actor_side/3, rivals/3, turn_order/3, roster_ids/2, enemy_lineup/3, carrying/1, chasing/1, view_side/2 ]).

match_roster(classic, _, _, [player-role(player,human,none),ai-role(ai,computer,classic)]).
match_roster(challenge, _, Spawn, [player-role(player,human,none),ai-role(ai,computer,First),
                                  opponent-role(ai,computer,Second)]) :-
    enemy_strategies(Spawn, First, Second).
match_roster(team, Partner, Spawn, [player-role(player,human,none),ai-role(ai,computer,First),
                                    ally-role(player,computer,Partner),opponent-role(ai,computer,Second)]) :-
    memberchk(Partner, [seeker,hunter,runner]),
    enemy_strategies(Spawn, First, Second).

enemy_strategies(Spawn, First, Second) :-
    ( Spawn = seed(Seed) -> Index is Seed mod 3 ; Index = 0 ),
    Next is (Index+1) mod 3,
    nth0(Index,[hunter,runner,seeker],First),
    nth0(Next,[hunter,runner,seeker],Second).

roster_ids(Roster, Ids) :- pairs_keys(Roster, Ids).

actor_side(State, Actor, Side) :-
    ( get_dict(roster, State, Roster) -> memberchk(Actor-role(Side,_,_), Roster)
    ; Side = Actor ).

rivals(State, Actor, Rival) :-
    actor_side(State, Actor, Side),
    member(Rival-_, State.actors),
    actor_side(State, Rival, Other), Other \== Side.

% Rotate priority. The player acts first on odd ticks in two-runner matches.
turn_order(State, Tick, Ordered) :-
    pairs_keys(State.actors, Actors),
    length(Actors, Count),
    Count > 0,
    Offset is (Tick-1) mod Count,
    length(Prefix, Offset),
    append(Prefix, Suffix, Actors),
    append(Suffix, Prefix, Ordered).

view_side(View, Side) :-
    ( get_dict(side,View,Side) -> true ; Side = View.actor ).

carrying(View) :- View.treasure == carried(View.actor).

chasing(View) :-
    View.treasure = carried(_),
    ( get_dict(carrier_side,View,CarrierSide) ->
        view_side(View, Side), CarrierSide \== none, CarrierSide \== Side
    ; View.treasure == carried(player) ).

enemy_lineup(auto, Roster, Roster).
enemy_lineup([First,Second], Roster, Updated) :-
    memberchk(First,[seeker,hunter,runner]), memberchk(Second,[seeker,hunter,runner]),
    selectchk(ai-role(ai,computer,_), Roster, ai-role(ai,computer,First), Half),
    selectchk(opponent-role(ai,computer,_), Half, opponent-role(ai,computer,Second), Updated).
