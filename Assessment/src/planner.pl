:- module(relic_rush_planner, [plan_route/5, plan_team/5, plan_wealth/5]).

:- use_module(config, [default_pddl_files/2]).
:- use_module(world_map, [connected/2, room/2]).
:- use_module(library(filesex), [directory_file_path/3]).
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
    default_pddl_files(Domain, _),
    external_plan(Backend, Domain, write_problem(From,Goal), Actions),
    route_actions(Actions, From, Goal, Route).

% The external planner determines both routes and task dependencies.
plan_team(Backend, Scout-From, Courier-Here, objective(Target,Home), Actions) :-
    Backend \== none, Scout \== Courier,
    room(From,_), room(Here,_), room(Target,_), room(Home,_),
    default_pddl_files(SingleDomain, _),
    file_directory_name(SingleDomain, Directory),
    directory_file_path(Directory, 'team-domain.pddl', Domain),
    catch(external_plan(Backend,Domain,write_team_problem(Scout-From,Courier-Here,Target,Home),Actions),
          _, fail),
    Task = job(Scout,Courier,Target,Home),
    validate_team(Actions, Task, [Scout-From,Courier-Here], unsurveyed).

% The controller provides only observed targets and public room connections.
plan_wealth(Backend, From, Tasks, Steps, pddl) :-
    Backend \== none,
    default_pddl_files(RouteDomain,_), file_directory_name(RouteDomain,Directory),
    directory_file_path(Directory,'wealth-domain.pddl',Domain),
    length(Tasks,Count),
    catch(external_plan(Backend,Domain,write_wealth_problem(From,Tasks,Count),Actions),_,fail),
    validate_wealth(Actions,From,Tasks,0,Steps), !.
plan_wealth(_, From, Tasks, Steps, local) :-
    local_wealth(Tasks,From,Steps).

write_wealth_problem(From,Tasks,Count,Out) :-
    findall(Room,room(Room,_),Rooms), atomic_list_concat(Rooms,' ',Objects),
    format(Out,'(define (problem wealth-turn) (:domain relic-wealth)~n',[]),
    format(Out,' (:objects ~a - room ',[Objects]),
    forall(between(0,Count,N),format(Out,'s~d ',[N])),
    format(Out,'- phase)~n (:init (at ~a) (current s0)~n',[From]),
    forall(connected(A,B),format(Out,'   (link ~a ~a)~n',[A,B])),
    forall(nth0(N,Tasks,task(Name,Room,_)),
           ( Next is N+1, format(Out,'   (can-~a s~d s~d ~a)~n',[Name,N,Next,Room]) )),
    ( member(task(use_potion,_,_),Tasks), \+ member(task(buy_potion,_,_),Tasks) ->
        format(Out,'   (has-fortune)~n',[]) ; true ),
    format(Out,' )~n (:goal (current s~d)))~n',[Count]).

validate_wealth([],_,[],_,[]).
validate_wealth([move(From,To)|Actions],From,Tasks,N,[cross(To)|Steps]) :-
    Tasks \== [], once(connected(From,To)),
    validate_wealth(Actions,To,Tasks,N,Steps).
validate_wealth([Action|Actions],Room,[task(Name,Room,Step)|Tasks],N,[Step|Steps]) :-
    Next is N+1, format(atom(Current),'s~d',[N]), format(atom(Following),'s~d',[Next]),
    Action =.. [Name,Current,Following,Room],
    validate_wealth(Actions,Room,Tasks,Next,Steps).

local_wealth([],_,[]).
local_wealth([task(_,Room,Step)|Tasks],From,Steps) :-
    plan_route(none,From,Room,Route,_),
    maplist(room_crossing,Route,Crossings),
    append(Crossings,[Step|Rest],Steps),
    local_wealth(Tasks,Room,Rest).

room_crossing(Room,cross(Room)).

external_plan(Backend, Domain, Writer, Actions) :-
    current_predicate(process_create/3),
    tmp_file(relic_rush, Folder),
    setup_call_cleanup(
        make_directory(Folder),
        solve_problem(Folder, Backend, Domain, Writer, Actions),
        clean_problem(Folder)).

solve_problem(Folder, command(Exe, Prefix), Domain, Writer, Actions) :-
    problem_paths(Folder, Problem, Solution),
    setup_call_cleanup(open(Problem, write, Out), call(Writer,Out), close(Out)),
    append(Prefix, [Domain, Problem], Args),
    process_create(Exe, Args, [stdout(null), stderr(null), process(Pid)]),
    get_time(Now), Deadline is Now+3,
    wait_until(Pid, Deadline, Status),
    exited(Pid, Status),
    read_plan_file(Solution, Actions).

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

write_problem(From, Goal, Out) :-
    findall(Room, room(Room, _), Rooms),
    atomic_list_concat(Rooms, ' ', Objects),
    format(Out, '(define (problem relic-route) (:domain relic-rush)~n', []),
    format(Out, ' (:objects ~a - room)~n (:init (at ~a)~n', [Objects, From]),
    forall(connected(A, B), format(Out, '   (link ~a ~a)~n', [A, B])),
    format(Out, ' )~n (:goal (at ~a)))~n', [Goal]).

write_team_problem(Scout-From, Courier-Here, Target, Home, Out) :-
    findall(Room, room(Room,_), Rooms), atomic_list_concat(Rooms,' ',Objects),
    format(Out, '(define (problem relic-team-turn) (:domain relic-rush-team)~n', []),
    format(Out, ' (:objects ~a ~a - actor ~a - room)~n', [Scout,Courier,Objects]),
    format(Out, ' (:init (at ~a ~a) (at ~a ~a) (spotter ~a) (courier ~a)~n',
           [Scout,From,Courier,Here,Scout,Courier]),
    format(Out, '   (ground ~a) (target ~a) (home ~a)~n', [Target,Target,Home]),
    forall(connected(A,B), format(Out,'   (link ~a ~a)~n',[A,B])),
    format(Out, ' )~n (:goal (delivered)))~n', []).

validate_team([move(Id,From,To)|Steps], Task, Positions, Phase) :-
    once(connected(From,To)), selectchk(Id-From, Positions, Id-To, Updated),
    validate_team(Steps,Task,Updated,Phase).
validate_team([explore_room(Scout,Room)|Steps], job(Scout,Courier,Room,Home), Positions, unsurveyed) :-
    memberchk(Scout-Room,Positions),
    validate_team(Steps,job(Scout,Courier,Room,Home),Positions,surveyed).
validate_team([take_relic(Courier,Room)|Steps], job(Scout,Courier,Room,Home), Positions, surveyed) :-
    memberchk(Courier-Room,Positions),
    validate_team(Steps,job(Scout,Courier,Room,Home),Positions,carried).
validate_team([deliver_relic(Courier,Home)], job(_,Courier,_,Home), Positions, carried) :-
    memberchk(Courier-Home,Positions).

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
