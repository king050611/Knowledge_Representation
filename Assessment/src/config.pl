:- module(relic_rush_config, [game_parameter/2, default_pddl_files/2]).

:- use_module(library(filesex), [directory_file_path/3]).

game_parameter(room_count, 8).
game_parameter(room_width, 100).
game_parameter(room_height, 100).
game_parameter(move_speed, 10).
game_parameter(carry_speed, 9).
game_parameter(vision_radius, 7).
game_parameter(max_ticks, 300).
game_parameter(passage_width, 20).

% Development paths are relative to this source file, independent of the shell's current directory.
default_pddl_files(Domain, Problem) :-
    source_file(relic_rush_config:default_pddl_files(_, _), Source),
    file_directory_name(Source, Src),
    file_directory_name(Src, Root),
    directory_file_path(Root, pddl, Pddl),
    directory_file_path(Pddl, 'domain.pddl', Domain),
    directory_file_path(Pddl, 'problem.pddl', Problem).
