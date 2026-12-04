:- ensure_loaded('../main').

:- use_module('../src/config', []).
:- use_module('../src/planner', []).
:- use_module('../src/world', []).
:- use_module(library(plunit)).

:- begin_tests(architecture).

test(public_entry_is_loaded) :-
    assertion(predicate_property(user:start, imported_from(relic_rush_wealth_game))).

test(course_runner_is_loaded) :-
    assertion(predicate_property(pyperplan_runner:run_pyperplan_soln(_, _, _, _), exported)).

test(planning_paths_are_absolute) :-
    relic_rush_config:default_pddl_files(Domain, Problem),
    assertion(is_absolute_file_name(Domain)),
    assertion(is_absolute_file_name(Problem)),
    file_base_name(Domain, 'domain.pddl'),
    file_base_name(Problem, 'problem.pddl').

test(world_exports_static_queries_and_keeps_match_state_private) :-
    Queries = [actor_position(_, _, _), room_contents(_, _), room_type(_, _),
               relic_state(_), current_tick(_), game_status(_)],
    forall(member(Query, Queries),
           ( assertion(predicate_property(relic_rush_world:Query, exported)),
             assertion(\+ predicate_property(relic_rush_world:Query, dynamic))
           )),
    assertion(\+ predicate_property(relic_rush_world:live_world(_), exported)).

:- end_tests(architecture).
