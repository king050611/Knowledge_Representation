:- module(relic_rush_room_contents,
          [ initial_room_contents/3,
            room_contents_id/3,
            room_contents_type/3,
            relic_spawn/4,
            ground_relic/2,
            update_ground_relic/4,
            room_fixtures/2,
            update_fixtures/4,
            update_fixtures/5,
            shuffle_contents/4
          ]).

:- use_module(world_map, [room/2, interior_point/3, protected_room/1]).
:- use_module(facilities, [initial_objects/3, relocate_potion/3]).
:- use_module(library(apply), [exclude/3, maplist/3]).
:- use_module(library(pairs), [pairs_keys_values/3]).
:- use_module(library(random), [random_permutation/2]).

initial_room_type(room1, item).
initial_room_type(room2, normal).
initial_room_type(room3, trap).
initial_room_type(room4, item).
initial_room_type(room5, normal).
initial_room_type(room6, trap).
initial_room_type(room7, normal).
initial_room_type(room8, item).
initial_room_type(Room, Type) :-
    room(Room, _),
    \+ memberchk(Room,[room1,room2,room3,room4,room5,room6,room7,room8]),
    ( memberchk(Room,[lookout,north_west,south_east,vault]) -> Type = item
    ; memberchk(Room,[north_east,south_west,cellar]) -> Type = trap
    ; Type = normal ).

spawn_point(s01, room5, 50, 30).
spawn_point(s02, room5, 50, 50).
spawn_point(s03, room5, 50, 70).
spawn_point(s04, room4, 50, 30).
spawn_point(s05, room4, 50, 50).
spawn_point(s06, room4, 50, 70).
spawn_point(nw, north_archive, 92, 50).
spawn_point(ne, north_gallery, 8, 50).
spawn_point(sw, south_archive, 92, 50).
spawn_point(se, south_gallery, 8, 50).

relic_spawn(Id, Room, X, Y) :-
    spawn_point(Id, Room, OffsetX, OffsetY),
    room(Room, bounds(Left, Top, _, _)),
    X is Left+OffsetX,
    Y is Top+OffsetY,
    interior_point(X, Y, Room),
    \+ protected_room(Room).

initial_room_contents(Mode, Position, Contents) :-
    Position = position(X,Y), once(interior_point(X,Y,RelicRoom)),
    findall(Room, room(Room, _), Rooms),
    maplist(initial_template, Rooms, Templates),
    opening_layout(Mode, RelicRoom, Templates, Layout),
    add_ground_relic(ground(Position, hidden), Layout, Contents).

% Contents keep their original room ID, type and local object coordinates.
initial_template(Room, Room-contents(Room, Type, Objects)) :-
    initial_room_type(Room, Type),
    initial_objects(Room, Type, Objects).

opening_layout(Mode, RelicRoom, Templates, Layout) :-
    once((member(Source-contents(Id,normal,Objects), Templates), \+ protected_room(Source))),
    ( Mode == random ->
        findall(Room, (member(Room-_,Templates), \+ protected_room(Room), Room \== RelicRoom), Slots),
        findall(Content, (member(Room-Content,Templates), \+ protected_room(Room), Room \== Source), Other),
        random_permutation(Other, Shuffled),
        pairs_keys_values(Assignments, Slots, Shuffled),
        All = [RelicRoom-contents(Id,normal,Objects)|Assignments]
    ; Source == RelicRoom -> All = []
    ; memberchk(RelicRoom-Replaced, Templates),
      All = [RelicRoom-contents(Id,normal,Objects),Source-Replaced]
    ),
    maplist(opening_assignment(All), Templates, Layout).

opening_assignment(Assignments, Room-Original, Room-Contents) :-
    ( memberchk(Room-Assigned, Assignments) -> Contents = Assigned ; Contents = Original ).

room_contents_id(Contents, Room, Id) :-
    member(Room-contents(Id, _, _), Contents).

room_contents_type(Contents, Room, Type) :-
    member(Room-contents(_, Type, _), Contents).

ground_relic(Contents, ground(X, Y)) :-
    member(Room-contents(_, _, Objects), Contents),
    member(relic(OffsetX, OffsetY), Objects),
    room(Room, bounds(Left, Top, _, _)),
    X is Left + OffsetX,
    Y is Top + OffsetY.

update_ground_relic(Before, After, Contents0, Contents) :-
    ( Before == After -> Contents = Contents0
    ; maplist(clear_relic, Contents0, Empty),
      add_ground_relic(After, Empty, Contents)
    ).

clear_relic(Room-contents(Id, Type, Before), Room-contents(Id, Type, After)) :-
    exclude(is_relic, Before, After).

is_relic(relic(_, _)).

add_ground_relic(carried(_), Contents, Contents).
add_ground_relic(ground(position(X, Y), _), Before, After) :-
    once(interior_point(X, Y, Room)),
    room(Room, bounds(Left, Top, _, _)),
    OffsetX is X-Left,
    OffsetY is Y-Top,
    maplist(place_ground_relic(Room, relic(OffsetX, OffsetY)), Before, After).

place_ground_relic(Target, Relic, Room-contents(Id, Type, Objects),
                   Room-contents(Id, Type, Updated)) :-
    ( Room == Target -> Updated = [Relic|Objects] ; Updated = Objects ).

room_fixtures(Contents, Fixtures) :-
    findall(Fixture,
            ( member(Room-contents(Id, _, Objects), Contents),
              room(Room, bounds(Left, Top, _, _)),
              member(Object, Objects),
              project_object(Object, Id, Left, Top, Fixture) ), Fixtures).

project_object(potion(LX,LY,Kind), Id, Left,Top, fixture(item(Id),item(Kind),position(X,Y))) :-
    X is Left+LX, Y is Top+LY.
project_object(barricade(LX,LY,State), Id, Left,Top, fixture(barrier(Id),barrier(State),position(X,Y))) :-
    X is Left+LX, Y is Top+LY.
project_object(object(Id,Kind,LX,LY), _, Left,Top, fixture(Id,Kind,position(X,Y))) :-
    X is Left+LX, Y is Top+LY.

update_fixtures(Consumed, Broken, Before, After) :-
    update_fixtures(Consumed, Broken, [], Before, After).

update_fixtures([], [], [], Contents, Contents) :- !.
update_fixtures(Consumed, Broken, Opened, Before, After) :-
    maplist(update_room_objects(Consumed, Broken, Opened), Before, After).

update_room_objects(Consumed, Broken, Opened, Room-contents(Id,Type,Before), Room-contents(Id,Type,After)) :-
    exclude(consumed_object(Consumed, Id), Before, Remaining),
    maplist(break_object(Broken,Id), Remaining, Updated),
    maplist(open_object(Opened), Updated, Groups),
    append(Groups, After).

consumed_object(Consumed, Id, potion(_,_,_)) :- memberchk(item(Id), Consumed).
consumed_object(Consumed, _, object(Id,item(_),_,_)) :- memberchk(Id, Consumed).
consumed_object(Consumed, _, object(Id,coin,_,_)) :- memberchk(Id, Consumed).

break_object(Broken, Id, barricade(X,Y,active), barricade(X,Y,destroyed)) :-
    memberchk(barrier(Id), Broken), !.
break_object(Broken, _, object(Id,barrier(active),X,Y), object(Id,barrier(destroyed),X,Y)) :-
    memberchk(Id, Broken), !.
break_object(_, _, Object, Object).

open_object(Opened, object(Id,chest(closed,Reward),X,Y),
            [object(Id,chest(open,Reward),X,Y),object(reward(Id),item(Reward),X,Y)]) :-
    memberchk(Id, Opened), !.
open_object(_, Object, [Object]).

% Apply one random cycle to the caller's eligible room IDs.
shuffle_contents(EligibleRooms, Before, After, Moves) :-
    shuffled_cycle(EligibleRooms, Moves),
    maplist(destination_contents(Before), Moves, Placements),
    exclude(moved_contents(Moves), Before, Unmoved),
    append(Unmoved, Placements, After).

shuffled_cycle([], []).
shuffled_cycle([_], []).
shuffled_cycle([A, B|Rooms], Moves) :-
    random_permutation([A, B|Rooms], [First|Rest]),
    append(Rest, [First], Destinations),
    pairs_keys_values(Moves, [First|Rest], Destinations).

destination_contents(Before, From-To, To-contents(Id, Type, Placed)) :-
    memberchk(From-contents(Id, Type, Objects), Before),
    relocate_potion(To, Objects, Placed).

moved_contents(Moves, Room-_) :-
    memberchk(Room-_, Moves).
