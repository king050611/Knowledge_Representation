:- module(relic_rush_wealth_knowledge, [observe_ai/3, remember_ai/3, feedback_ai/3]).

:- use_module(wealth_rules, [runner/3, visible/3, interaction_choices/3, stun_targets/3,
                            extraction_point/3, spawn_room/3,
                            boss_stun_left/2, remaining/3]).
:- use_module(world_map, [room_at/3]).

% 只有这一层读取真实世界。对手观察只包含位置信息与可观察状态。
observe_ai(State, View, Ai) :-
    runner(State,ai,Ai), runner(State,player,Player), Tick = State.tick,
    position_room(Ai.at,Room),
    extraction_point(State,ExitRoom,ExitAt),
    findall(Spawn, spawn_room(State,_,Spawn), Spawns),
    interaction_choices(State,ai,Options), stun_targets(State,ai,Targets),
    remaining(Tick,Ai.sight_until,Sight),
    findall(chest(Id,At,Status),
            ( member(chest(Id,At,Status),State.chests), visible(Ai.at,At,State) ), Chests),
    findall(coin(Id,At,Gold),
            ( member(pile(Id,At,Gold),State.piles), visible(Ai.at,At,State) ), Coins),
    findall(npc(Kind,At),
            ( member(Kind-At,State.npcs), visible(Ai.at,At,State) ), Npcs),
    ( Player.exited == true -> Opponent = retired
    ; seen(State,Ai.at,Player.at,Sight) ->
        remaining(Tick,Player.stunned_until,Stun),
        Opponent = seen(Player.at,Stun)
    ; Opponent = unknown ),
    ( seen(State,Ai.at,State.boss.at,Sight) ->
        boss_stun_left(State,Rest), Boss = seen(State.boss.at,State.boss.target,Rest)
    ; Boss = unknown ),
    View = observation{tick:Tick,limit:State.limit,room:Room,me:Ai,options:Options,
                       exit_room:ExitRoom,exit_at:ExitAt,spawn_rooms:Spawns,
                       stun_targets:Targets,player:Opponent,boss:Boss,
                       rooms:[Room],chests:Chests,coins:Coins,npcs:Npcs}.

seen(State, From, To, Sight) :- ( Sight > 0 -> true ; visible(From,To,State) ).
position_room(position(X,Y), Room) :- once(room_at(X,Y,Room)).

% 房间呈现完整清单。经过门洞看到单件物资不构成整个邻房的清单。

remember_ai(View, Previous, Belief) :-
    ( Previous == none ->
        Old = belief{visited:[],stock:[],player_history:none,boss_history:none,feedback:none,
                     opened:0,loss:0,steals:0}
    ; Old = Previous ),
    sort([View.room|Old.visited],Visited),
    append([View.chests,View.coins,View.npcs],Current),
    maplist(confirmed(View.tick),Current,Confirmed),
    exclude(obsolete(View,Current),Old.stock,Retained),
    append(Confirmed,Retained,Stock),
    remember_role(View.player,View.tick,Old.player_history,Player),
    remember_role(View.boss,View.tick,Old.boss_history,Boss),
    Belief = Old.put(_{view:View,visited:Visited,stock:Stock,
                       player_history:Player,boss_history:Boss}).

confirmed(Tick, Fact, fact(Fact,Tick)).

obsolete(View, Current, fact(Fact,Tick)) :-
    ( member(Now,Current), same_subject(Fact,Now)
    ; fact_at(Fact,At), position_room(At,Room), memberchk(Room,View.rooms)
    ; Fact = npc(_,_), View.tick-Tick > 35
    ; Fact = coin(_,_,_), View.tick-Tick > 60 ), !.

same_subject(chest(Id,_,_), chest(Id,_,_)).
same_subject(coin(Id,_,_), coin(Id,_,_)).
same_subject(npc(Id,_), npc(Id,_)).

fact_at(chest(_,At,_), At).
fact_at(coin(_,At,_), At).
fact_at(npc(_,At), At).

remember_role(retired, _, _, retired) :- !.
remember_role(unknown, _, Old, Old) :- !.
remember_role(Sighting, Tick, Old, last(Sighting,Tick,Direction)) :-
    arg(1,Sighting,position(X,Y)),
    ( Old = last(Prior,_,_), arg(1,Prior,position(A,B)) ->
        DX is X-A, DY is Y-B, Direction = vector(DX,DY)
    ; Direction = unknown ).

feedback_ai(Events, Old, Updated) :-
    ( member(rejected(ai,Reason),Events) -> Result = failed(Reason)
    ; member(bought(ai,Service,_,_),Events) -> Result = bought(Service)
    ; member(opened(ai,_),Events) -> Result = opened
    ; member(collected(ai,_),Events) -> Result = collected
    ; member(boss_hit(ai,_),Events) -> Result = boss_hit
    ; Result = none ),
    ( member(opened(ai,_),Events) -> Opened is Old.opened+1 ; Opened = Old.opened ),
    ( member(boss_hit(ai,Gold),Events) -> Loss is Old.loss+Gold ; Loss = Old.loss ),
    ( member(bought(ai,steal,_,_),Events) -> Steals is Old.steals+1 ; Steals = Old.steals ),
    ( member(bought(ai,Service,_,_),Events), service_npc(Service,Kind) ->
        exclude(at_npc(Kind),Old.stock,Stock)
    ; Stock = Old.stock ),
    Updated = Old.put(_{feedback:Result,opened:Opened,loss:Loss,steals:Steals,stock:Stock}).

service_npc(fortune, merchant).
service_npc(vision, thief).
service_npc(steal, thief).
at_npc(Kind, fact(npc(Kind,_),_)).
