:- module(relic_rush_planner, [plan_route/5]).

:- use_module(config, [default_pddl_files/2]).
:- use_module(world_map, [connected/2, room/2]).
:- use_module('../pyperplan_runner', [read_plan_file/2]).
:- if(exists_source(library(process))).
:- use_module(library(process)).
:- endif.

% The planner sees the public topology and a goal room chosen by the AI.
% Route is a list of rooms to enter, excluding the current room.
plan_route(_, Room, Room, [], direct) :- !.
plan_route(Backend, From, Goal, Route, pddl) :-
    Backend \== none,
    catch(external_route(Backend, From, Goal, Route), _, fail),
    !.
plan_route(_, From, Goal, Route, local) :-
    bfs([[From]], [From], Goal, Reversed),
    reverse(Reversed, [From|Route]).

external_route(Backend, From, Goal, Route) :-
    current_predicate(process_create/3),
    default_pddl_files(Domain, _),
    tmp_file(relic_rush, Folder),
    setup_call_cleanup(
        make_directory(Folder),
        solve_problem(Folder, Backend, Domain, From, Goal, Route),
        clean_problem(Folder)).

solve_problem(Folder, command(Exe, Prefix), Domain, From, Goal, Route) :-
    problem_paths(Folder, Problem, Solution),
    setup_call_cleanup(open(Problem, write, Out), write_problem(Out, From, Goal), close(Out)),
    append(Prefix, [Domain, Problem], Args),
    process_create(Exe, Args, [stdout(null), stderr(null), process(Pid)]),
    get_time(Now), Deadline is Now+3,
    wait_until(Pid, Deadline, Status),
    exited(Pid, Status),
    read_plan_file(Solution, Actions),
    route_actions(Actions, From, Goal, Route).

% SWI on Unix only accepts zero and infinite process wait timeouts.
wait_until(Pid, Deadline, Status) :-
    process_wait(Pid, Current, [timeout(0)]),
    ( Current \== timeout -> Status = Current
    ; get_time(Now), Now >= Deadline -> Status = timeout
    ; sleep(0.02), wait_until(Pid, Deadline, Status) ).

exited(_, exit(0)).
exited(Pid, timeout) :-
    catch(process_kill(Pid), _, true),
    catch(process_wait(Pid, _), _, true),
    fail.

problem_paths(Folder, Problem, Solution) :-
    directory_file_path(Folder, 'round.pddl', Problem),
    atom_concat(Problem, '.soln', Solution).

clean_problem(Folder) :-
    problem_paths(Folder, Problem, Solution),
    forall(member(File, [Solution, Problem]),
           ( exists_file(File) -> delete_file(File) ; true )),
    delete_directory(Folder).

write_problem(Out, From, Goal) :-
    findall(Room, room(Room, _), Rooms),
    atomic_list_concat(Rooms, ' ', Objects),
    format(Out, '(define (problem relic-route) (:domain relic-rush)~n', []),
    format(Out, ' (:objects ~a - room)~n (:init (at ~a)~n', [Objects, From]),
    forall(connected(A, B), format(Out, '   (link ~a ~a)~n', [A, B])),
    format(Out, ' )~n (:goal (at ~a)))~n', [Goal]).

route_actions([], Room, Room, []).
route_actions([move(From, To)|Actions], From, Goal, [To|Route]) :-
    once(connected(From, To)),
    route_actions(Actions, To, Goal, Route).

bfs([[Goal|Rest]|_], _, Goal, [Goal|Rest]) :- !.
bfs([[Room|Rest]|Queue], Visited, Goal, Route) :-
    findall(Next, (connected(Room, Next), \+ memberchk(Next, Visited)), New),
    findall([Next, Room|Rest], member(Next, New), Branches),
    append(Queue, Branches, Pending),
    append(Visited, New, MoreVisited),
    bfs(Pending, MoreVisited, Goal, Route).
