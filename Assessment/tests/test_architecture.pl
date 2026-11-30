:- ensure_loaded('../main').

:- use_module(library(plunit)).

:- begin_tests(architecture).

test(public_entry_is_loaded) :-
    assertion(predicate_property(user:start, imported_from(relic_rush_game))).

test(course_runner_is_loaded) :-
    assertion(predicate_property(pyperplan_runner:run_pyperplan_soln(_, _, _, _), exported)).

test(planning_paths_are_absolute) :-
    relic_rush_config:default_pddl_files(Domain, Problem),
    assertion(is_absolute_file_name(Domain)),
    assertion(is_absolute_file_name(Problem)),
    file_base_name(Domain, 'domain.pddl'),
    file_base_name(Problem, 'problem.pddl').

:- end_tests(architecture).
