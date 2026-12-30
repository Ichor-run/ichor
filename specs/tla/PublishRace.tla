---- MODULE PublishRace ----
EXTENDS Naturals

CONSTANTS Fence, CheckBase, CheckPins, CheckPolicy
Writers == {1, 2}
Need(i) == IF i = 0 THEN {} ELSE {<<i, "pack">>, <<i, "lfs">>}
Objects == Need(1) \cup Need(2)

VARIABLES head, seq, epoch, ticket, base, ready, expired,
          staged, live, deleting, pins, fork, stale, replaced, denied

vars == <<head, seq, epoch, ticket, base, ready, expired,
          staged, live, deleting, pins, fork, stale, replaced, denied>>

Init ==
    /\ head = 0 /\ seq = 0 /\ epoch = 1
    /\ ticket = [i \in Writers |-> 0]
    /\ base = [i \in Writers |-> <<0, 0>>]
    /\ ready = {} /\ expired = FALSE
    /\ staged = {} /\ live = {} /\ deleting = {}
    /\ pins = {} /\ fork = 0
    /\ stale = FALSE /\ replaced = FALSE /\ denied = FALSE

Plan(i) ==
    /\ ticket[i] = 0 /\ ~expired
    /\ ticket' = [ticket EXCEPT ![i] = epoch]
    /\ base' = [base EXCEPT ![i] = <<seq, head>>]
    /\ UNCHANGED <<head, seq, epoch, ready, expired, staged, live, deleting, pins, fork, stale, replaced, denied>>

Rotate ==
    /\ epoch = 1 /\ epoch' = 2
    /\ UNCHANGED <<head, seq, ticket, base, ready, expired, staged, live, deleting, pins, fork, stale, replaced, denied>>

Expire ==
    /\ ~expired /\ expired' = TRUE
    /\ UNCHANGED <<head, seq, epoch, ticket, base, ready, staged, live, deleting, pins, fork, stale, replaced, denied>>

Upload(i, x) ==
    /\ ticket[i] # 0 /\ x \in Need(i) /\ x \notin staged \cup live \cup deleting
    /\ staged' = staged \cup {x}
    /\ UNCHANGED <<head, seq, epoch, ticket, base, ready, expired, live, deleting, pins, fork, stale, replaced, denied>>

Validate(i) ==
    /\ i \notin ready /\ Need(i) \subseteq staged \cup live
    /\ ready' = ready \cup {i}
    /\ UNCHANGED <<head, seq, epoch, ticket, base, expired, staged, live, deleting, pins, fork, stale, replaced, denied>>

Publish(i, node, descends) ==
    /\ i \in ready /\ i # head /\ seq < 2
    /\ (~Fence \/ (ticket[i] = epoch /\ ~expired))
    /\ (~CheckBase \/ base[i] = <<seq, head>>)
    /\ (~CheckPins \/ Need(i) \subseteq staged \cup live)
    /\ (~CheckPolicy \/ (node = epoch /\ descends))
    /\ denied' = (denied \/ node # epoch \/ ~descends)
    /\ stale' = (stale \/ ticket[i] # epoch \/ expired)
    /\ replaced' = (replaced \/ base[i] # <<seq, head>>)
    /\ head' = i /\ seq' = seq + 1
    /\ live' = live \cup (staged \cap Need(i))
    /\ staged' = staged \ Need(i)
    /\ pins' = Need(i)
    /\ UNCHANGED <<epoch, ticket, base, ready, expired, deleting, fork>>

Fork ==
    /\ head # 0 /\ fork = 0 /\ fork' = head
    /\ UNCHANGED <<head, seq, epoch, ticket, base, ready, expired, staged, live, deleting, pins, stale, replaced, denied>>

Reclaim(x) ==
    /\ x \in (staged \cup live) \ (pins \cup Need(fork))
    /\ staged' = staged \ {x} /\ live' = live \ {x}
    /\ deleting' = deleting \cup {x}
    /\ UNCHANGED <<head, seq, epoch, ticket, base, ready, expired, pins, fork, stale, replaced, denied>>

FinishDelete(x) ==
    /\ x \in deleting /\ deleting' = deleting \ {x}
    /\ UNCHANGED <<head, seq, epoch, ticket, base, ready, expired, staged, live, pins, fork, stale, replaced, denied>>

Next ==
    \/ Rotate \/ Expire \/ Fork
    \/ \E i \in Writers : Plan(i) \/ Validate(i) \/ (\E node \in Writers, descends \in BOOLEAN : Publish(i, node, descends))
                        \/ (\E x \in Need(i) : Upload(i, x))
    \/ \E x \in Objects : Reclaim(x) \/ FinishDelete(x)
    \/ UNCHANGED vars

Spec == Init /\ [][Next]_vars
Fenced == ~stale
OwnerAndAncestry == ~denied
BaseMatched == ~replaced
Durable == pins = Need(head) /\ (pins \cup Need(fork)) \subseteq live
Exclusive == /\ staged \cap live = {} /\ (staged \cup live) \cap deleting = {}
             /\ (staged \cup live \cup deleting) \subseteq Objects
====
