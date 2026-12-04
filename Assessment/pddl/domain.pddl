(define (domain relic-rush)
  (:requirements :strips :typing)
  (:types room)
  (:predicates (at ?r - room) (link ?from ?to - room))
  (:action move
    :parameters (?from ?to - room)
    :precondition (and (at ?from) (link ?from ?to))
    :effect (and (not (at ?from)) (at ?to))))
