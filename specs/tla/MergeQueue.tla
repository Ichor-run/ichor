---- MODULE MergeQueue ----
EXTENDS Naturals, FiniteSets

CONSTANTS CRs, Branches, MaxBatchSize, MaxHeight

VARIABLES branchTip, external, crTarget, crState, batches, retries, mergedTarget

vars == <<branchTip, external, crTarget, crState, batches, retries, mergedTarget>>

TypeOK ==
    /\ branchTip \in [Branches -> 0..MaxHeight]
    /\ external \in [Branches -> 0..MaxHeight]
    /\ crTarget \in [CRs -> Branches]
    /\ crState \in [CRs -> {"open", "queued", "testing", "merged", "ejected"}]
    /\ batches \subseteq [members : SUBSET CRs, target : Branches, base : 0..MaxHeight]
    /\ retries \subseteq SUBSET CRs
    /\ mergedTarget \in [CRs -> Branches \cup {"none"}]

Init ==
    /\ branchTip = [b \in Branches |-> 0]
    /\ external = [b \in Branches |-> 0]
    /\ crTarget \in [CRs -> Branches]
    /\ crState = [c \in CRs |-> "open"]
    /\ batches = {}
    /\ retries = {}
    /\ mergedTarget = [c \in CRs |-> "none"]

Batch(S, b) == [members |-> S, target |-> b, base |-> branchTip[b]]
Mark(S, state) == [c \in CRs |-> IF c \in S THEN state ELSE crState[c]]

Enqueue(c) ==
    /\ crState[c] = "open"
    /\ crState' = [crState EXCEPT ![c] = "queued"]
    /\ UNCHANGED <<branchTip, external, crTarget, batches, retries, mergedTarget>>

AssembleBatch(b, S) ==
    /\ S # {}
    /\ Cardinality(S) <= MaxBatchSize
    /\ (S \in retries \/ (retries = {} /\ batches = {}))
    /\ \A c \in S : crState[c] = "queued" /\ crTarget[c] = b
    /\ batches' = batches \cup {Batch(S, b)}
    /\ retries' = retries \ {S}
    /\ crState' = Mark(S, "testing")
    /\ UNCHANGED <<branchTip, external, crTarget, mergedTarget>>

LandBatch(q) ==
    /\ branchTip[q.target] = q.base
    /\ q.base + Cardinality(q.members) <= MaxHeight
    /\ branchTip' = [branchTip EXCEPT ![q.target] = q.base + Cardinality(q.members)]
    /\ crState' = Mark(q.members, "merged")
    /\ mergedTarget' = [c \in CRs |-> IF c \in q.members THEN q.target ELSE mergedTarget[c]]
    /\ batches' = batches \ {q}
    /\ UNCHANGED <<external, crTarget, retries>>

Requeue(q) ==
    /\ crState' = Mark(q.members, "queued")
    /\ batches' = batches \ {q}
    /\ retries' = retries \cup {q.members}
    /\ UNCHANGED <<branchTip, external, crTarget, mergedTarget>>

RetryStale(q) == branchTip[q.target] # q.base /\ Requeue(q)
SpotPreempted(q) == Requeue(q)

Eject(q) ==
    /\ Cardinality(q.members) = 1
    /\ crState' = Mark(q.members, "ejected")
    /\ batches' = batches \ {q}
    /\ UNCHANGED <<branchTip, external, crTarget, retries, mergedTarget>>

SplitBatch(q) ==
    /\ Cardinality(q.members) > 1
    /\ \E left \in SUBSET q.members :
        /\ Cardinality(left) = Cardinality(q.members) \div 2
        /\ batches' = (batches \ {q}) \cup {Batch(left, q.target), Batch(q.members \ left, q.target)}
    /\ UNCHANGED <<branchTip, external, crTarget, crState, retries, mergedTarget>>

ExternalAdvance(b) ==
    /\ branchTip[b] < MaxHeight
    /\ branchTip' = [branchTip EXCEPT ![b] = @ + 1]
    /\ external' = [external EXCEPT ![b] = @ + 1]
    /\ UNCHANGED <<crTarget, crState, batches, retries, mergedTarget>>

DoneStutter ==
    /\ \A c \in CRs : crState[c] \in {"merged", "ejected"}
    /\ \A b \in Branches : branchTip[b] = MaxHeight
    /\ UNCHANGED vars

Next ==
    \/ \E c \in CRs : Enqueue(c)
    \/ \E b \in Branches : \E S \in SUBSET CRs : AssembleBatch(b, S)
    \/ \E q \in batches : LandBatch(q) \/ RetryStale(q) \/ SpotPreempted(q) \/ Eject(q) \/ SplitBatch(q)
    \/ \E b \in Branches : ExternalAdvance(b)
    \/ DoneStutter

Spec == Init /\ [][Next]_vars

TargetBranchSafety ==
    /\ \A c \in CRs : mergedTarget[c] = IF crState[c] = "merged" THEN crTarget[c] ELSE "none"
    /\ \A q \in batches : \A c \in q.members : crTarget[c] = q.target
    /\ \A b \in Branches : branchTip[b] = external[b] + Cardinality({c \in CRs : mergedTarget[c] = b})

BatchConsistency ==
    /\ \A q \in batches : q.members # {} /\ Cardinality(q.members) <= MaxBatchSize /\ q.base <= branchTip[q.target]
    /\ \A c \in CRs : Cardinality({q \in batches : c \in q.members}) = IF crState[c] = "testing" THEN 1 ELSE 0
    /\ \A S \in retries :
        /\ S # {} /\ Cardinality(S) <= MaxBatchSize
        /\ \A c \in S : crState[c] = "queued"
        /\ \A a, b \in S : crTarget[a] = crTarget[b]
        /\ \A T \in retries : S # T => S \cap T = {}

====
