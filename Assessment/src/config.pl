:- module(relic_rush_config, [default_pddl_files/2]).

:- use_module(library(filesex), [directory_file_path/3]).

% Development paths are relative to this source file, independent of the shell's current directory.
default_pddl_files(Domain, Problem) :-
    source_file(relic_rush_config:default_pddl_files(_, _), Source),
    file_directory_name(Source, Src),
    file_directory_name(Src, Root),
    directory_file_path(Root, pddl, Pddl),
    directory_file_path(Pddl, 'domain.pddl', Domain),
    directory_file_path(Pddl, 'problem.pddl', Problem).
