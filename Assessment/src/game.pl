:- module(relic_rush_game, [start/0]).

:- use_module(config, []).
:- use_module(world, []).
:- use_module(knowledge_base, []).
:- use_module(player, []).
:- use_module(adversary, []).

% Temporary project entry point. Replace its body when the game loop is wired.
start :-
    format(user_error, 'Relic Rush modules loaded. The game loop is pending.~n', []),
    fail.
