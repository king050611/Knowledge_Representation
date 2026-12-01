:- module(relic_rush_player, [player_action/3, text_command/2]).

:- use_module(config, [game_parameter/2]).

player_action(wait, _, wait).
player_action(take, _, take).
player_action(attack, _, attack).
player_action(take_item, _, take_item).
player_action(break, _, break).
player_action(use(Kind), _, use(Kind)) :- memberchk(Kind, [slow,reach]).
player_action(move(X, Y), _, move(position(X, Y))) :- valid_coordinate(X), valid_coordinate(Y).
player_action(direction(Direction), position(X, Y), move(position(TX, TY))) :-
    direction(Direction, DX, DY), game_parameter(move_speed, Speed),
    Length is sqrt(DX*DX+DY*DY),
    TX is X+Speed*DX/Length, TY is Y+Speed*DY/Length.

valid_coordinate(Value) :- number(Value), abs(Value) =< 1000000.

direction(n, 0, -1).
direction(s, 0, 1).
direction(w, -1, 0).
direction(e, 1, 0).
direction(nw, -1, -1).
direction(ne, 1, -1).
direction(sw, -1, 1).
direction(se, 1, 1).

text_command(Line, Command) :-
    string_lower(Line, Lower),
    split_string(Lower, " \t", " \t\r\n", Parts),
    parse_words(Parts, Command).

parse_words(["move", XText, YText], move(X, Y)) :-
    number_string(X, XText), number_string(Y, YText).
parse_words(["use", Text], use(Kind)) :- atom_string(Kind, Text), memberchk(Kind,[slow,reach]).
parse_words([Text], direction(Direction)) :- atom_string(Direction, Text), direction(Direction, _, _).
parse_words([Text], Action) :- atom_string(Action, Text),
    memberchk(Action, [wait,take,attack,take_item,break,look,help,quit]).
