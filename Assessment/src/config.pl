:- module(relic_rush_config, [game_parameter/2, default_pddl_files/2]).

:- use_module(library(filesex), [directory_file_path/3]).

game_parameter(room_count, 8).
game_parameter(room_width, 100).
game_parameter(room_height, 100).
game_parameter(move_speed, 10).
game_parameter(carry_speed, 7).
game_parameter(vision_radius, 7).
game_parameter(max_ticks, 300).
game_parameter(passage_width, 20).
game_parameter(refresh_interval, 30).
game_parameter(collision_radius, 1).
game_parameter(pickup_radius, 10).
game_parameter(stun_ticks, 5).
game_parameter(stun_immunity_ticks, 5).
game_parameter(attack_cooldown_ticks, 5).
game_parameter(trap_stun_ticks, 6).
game_parameter(stun_potion_ticks, 12).
game_parameter(reach_potion_ticks, 3).
game_parameter(inventory_capacity, 2).
game_parameter(potion_margin, 8).
game_parameter(drop_margin, 3).
game_parameter(interaction_radius, 10).
game_parameter(portal_carry, true).
game_parameter(event_check_interval, 15).
game_parameter(event_probability, 0.40).
game_parameter(event_object_limit, 8).
game_parameter(initial_gold, 1).
game_parameter(coin_reward, 1).
game_parameter(trade_range, 10).
game_parameter(price(reach), 1).
game_parameter(price(stun), 2).
game_parameter(price(intel), 2).
game_parameter(intel_lock_ticks, 60).
game_parameter(tactic_score(portal), 6).
game_parameter(tactic_score(supply), 10).
game_parameter(supply_deadline, 250).
game_parameter(tactical_budget, 5).

% Legacy attacks use half the interaction range. The reach potion triples it.
game_parameter(attack_radius, Radius) :-
    game_parameter(interaction_radius, Interaction), Radius is Interaction / 2.
game_parameter(boosted_attack_radius, Radius) :-
    game_parameter(attack_radius, Base), Radius is Base * 3.

% Development paths are relative to this source file, independent of the shell's current directory.
default_pddl_files(Domain, Problem) :-
    source_file(relic_rush_config:default_pddl_files(_, _), Source),
    file_directory_name(Source, Src),
    file_directory_name(Src, Root),
    directory_file_path(Root, pddl, Pddl),
    directory_file_path(Pddl, 'domain.pddl', Domain),
    directory_file_path(Pddl, 'problem.pddl', Problem).
