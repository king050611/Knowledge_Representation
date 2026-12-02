:- module(relic_rush_player, [player_action/3, text_command/2]).

:- use_module(config, [game_parameter/2]).

player_action(Action, _, Action) :- simple_action(Action).
player_action(use(Kind), _, use(Kind)) :- potion_kind(Kind).
player_action(buy(Kind), _, buy(Kind)) :- product_kind(Kind).
player_action(move(X, Y), _, move(position(X, Y))) :- valid_coordinate(X), valid_coordinate(Y).
player_action(direction(Direction), position(X, Y), move(position(TX, TY))) :-
    direction(Direction, DX, DY), game_parameter(move_speed, Speed),
    TX is X+Speed*DX, TY is Y+Speed*DY.

valid_coordinate(Value) :- number(Value), abs(Value) =< 1000000.

direction(n, 0, -1).
direction(s, 0, 1).
direction(w, -1, 0).
direction(e, 1, 0).

text_command(Line, Command) :-
    string_lower(Line, Lower),
    split_string(Lower, " \t", " \t\r\n", Parts),
    parse_words(Parts, Command).

parse_words(["move", XText, YText], move(X, Y)) :-
    number_string(X, XText), number_string(Y, YText).
parse_words(["use", Text], use(Kind)) :- atom_string(Kind, Text), potion_kind(Kind).
parse_words(["buy", Text], buy(Kind)) :- atom_string(Kind, Text), product_kind(Kind).
parse_words([Text], direction(Direction)) :- atom_string(Direction, Text), direction(Direction, _, _).
parse_words([Text], Action) :- atom_string(Action, Text),
    ( simple_action(Action) ; memberchk(Action, [look,help,quit,gold,shop]) ).

simple_action(Action) :-
    member(Action, [wait,take,attack,take_item,break,guard,inspect,open_chest,teleport,take_coin]).
potion_kind(Kind) :- memberchk(Kind, [stun,reach,shield,detection]).
product_kind(Kind) :- memberchk(Kind,[reach,detection,shield,stun,intel]).
