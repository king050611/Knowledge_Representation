:- module(relic_rush_adversary, []).

:- use_module(knowledge_base, []).
:- use_module(planner, []).

% Selects AI intents from its observations and retained plan.
% An intent enters the same tick resolution path as a player action.
