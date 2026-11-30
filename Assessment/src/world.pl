:- module(relic_rush_world, []).

:- use_module(config, []).

% Owns the static map and the authoritative game state.
% The knowledge layer reads the world. The game layer applies validated changes.
