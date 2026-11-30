:- module(relic_rush_planner, []).

:- use_module(config, []).
:- use_module('../pyperplan_runner', []).

% Converts a caller-supplied planning snapshot to PDDL and translates plans into intents.
% The course runner provides process and plan-file I/O.
