---- MODULE MirrorSync ----
EXTENDS Naturals, FiniteSets

CONSTANTS Refs, ProtectedRefs

Commits == {"c0", "c1", "c2", "l1", "r1"}
CommitOrNone == Commits \cup {"none"}

DirectChild(p, c) ==
    \/ (p = "c0" /\ c = "c1")
    \/ (p = "c1" /\ c = "c2")
    \/ (p = "c1" /\ c = "l1")
    \/ (p = "c1" /\ c = "r1")

IsAncestor(a, b) ==
    \/ a = b
    \/ DirectChild(a, b)
    \/ \E m \in Commits : DirectChild(a, m) /\ DirectChild(m, b)

VARIABLES
    localTip,
    localHistory,
    remoteTip,
    trackingTip,
    skippedDiverged,
    forceRewound

vars == <<localTip, localHistory, remoteTip, trackingTip, skippedDiverged, forceRewound>>

TypeOK ==
    /\ forceRewound \subseteq Refs
    /\ localTip \in [Refs -> Commits]
    /\ localHistory \in [Refs -> SUBSET Commits]
    /\ remoteTip \in [Refs -> Commits]
    /\ trackingTip \in [Refs -> CommitOrNone]
    /\ skippedDiverged \in [Refs -> BOOLEAN]

Init ==
    /\ forceRewound = {}
    /\ localTip = [r \in Refs |-> "c0"]
    /\ localHistory = [r \in Refs |-> {"c0"}]
    /\ remoteTip = [r \in Refs |-> "c0"]
    /\ trackingTip = [r \in Refs |-> "none"]
    /\ skippedDiverged = [r \in Refs |-> FALSE]

LocalAdvance(r, c) ==
    /\ DirectChild(localTip[r], c)
    /\ localTip' = [localTip EXCEPT ![r] = c]
    /\ localHistory' = [localHistory EXCEPT ![r] = @ \cup {c}]
    /\ UNCHANGED <<remoteTip, trackingTip, skippedDiverged, forceRewound>>

RemoteChange(r, c) ==
    /\ c \in Commits
    /\ c # remoteTip[r]
    /\ remoteTip' = [remoteTip EXCEPT ![r] = c]
    /\ UNCHANGED <<localTip, localHistory, trackingTip, skippedDiverged, forceRewound>>

ReceiveAllows(r, force_push) ==
    \/ IsAncestor(remoteTip[r], localTip[r])
    \/ (force_push /\ r \notin ProtectedRefs)

Push(r, force_push) ==
    /\ remoteTip[r] # localTip[r]
    /\ ReceiveAllows(r, force_push)
    /\ remoteTip' = [remoteTip EXCEPT ![r] = localTip[r]]
    /\ forceRewound' = IF IsAncestor(remoteTip[r], localTip[r])
                        THEN forceRewound ELSE forceRewound \cup {r}
    /\ UNCHANGED <<localTip, localHistory, trackingTip, skippedDiverged>>

FetchTracking(r) ==
    /\ trackingTip' = [trackingTip EXCEPT ![r] = remoteTip[r]]
    /\ UNCHANGED <<localTip, localHistory, remoteTip, skippedDiverged, forceRewound>>

PullFastForward(r) ==
    /\ trackingTip[r] # "none"
    /\ LET local == localTip[r]
           remote == trackingTip[r]
       IN IF local = remote
          THEN /\ trackingTip' = [trackingTip EXCEPT ![r] = "none"]
               /\ UNCHANGED <<localTip, localHistory, remoteTip, skippedDiverged, forceRewound>>
          ELSE IF IsAncestor(local, remote)
               THEN /\ localTip' = [localTip EXCEPT ![r] = remote]
                    /\ localHistory' = [localHistory EXCEPT ![r] = @ \cup {remote}]
                    /\ trackingTip' = [trackingTip EXCEPT ![r] = "none"]
                    /\ UNCHANGED <<remoteTip, skippedDiverged, forceRewound>>
               ELSE IF IsAncestor(remote, local)
                    THEN /\ trackingTip' = [trackingTip EXCEPT ![r] = "none"]
                         /\ UNCHANGED <<localTip, localHistory, remoteTip, skippedDiverged, forceRewound>>
                    ELSE /\ skippedDiverged' = [skippedDiverged EXCEPT ![r] = TRUE]
                         /\ trackingTip' = [trackingTip EXCEPT ![r] = "none"]
                         /\ UNCHANGED <<localTip, localHistory, remoteTip, forceRewound>>

Next ==
    \/ \E r \in Refs : \E force_push \in BOOLEAN : Push(r, force_push)
    \/ \E r \in Refs : \E c \in Commits : LocalAdvance(r, c)
    \/ \E r \in Refs : \E c \in Commits : RemoteChange(r, c)
    \/ \E r \in Refs : FetchTracking(r)
    \/ \E r \in Refs : PullFastForward(r)

Spec == Init /\ [][Next]_vars

NoProtectedRewind == forceRewound \cap ProtectedRefs = {}

NoLocalCommitLoss ==
    \A r \in Refs :
        \A h \in localHistory[r] : IsAncestor(h, localTip[r])

====
