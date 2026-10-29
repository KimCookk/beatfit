# Design Review (round 5): beat-rhythm (리듬 간격 + 동작 박자 / start-flow redefinition)

Scope: a follow-up review of the revised `.agents/tasks/beat-rhythm/design.md`, guided by the round-4 revision
log. I re-checked every section the revision touched:

- §1.7 (phase-timing rule, segment-entry ordering);
- §3.1.1 (armed definition);
- §3.2 and §3.3 (stage entry order);
- §4.2 and §4.2.1 (fire handler, event delivery);
- §4.4 (enterPhase order);
- §5.1 and §5.3 (guards, resume order);
- §8.2 (ring note);
- §11.1 and §11.4 #1 (new tests and checks);
- §12.

I also checked how these sections interact with each other. Sections approved in earlier rounds were not
re-litigated.

## Prior-finding status (round 4)

| # | Severity | Finding | Status | Evidence |
|---|---|---|---|---|
| 1 | HIGH | Phase-entry snapshot emitted before `armSegment` | **Resolved** | See "Detail on Finding 1" below. |
| 2 | MEDIUM | Clock fire handler posts a main-owned `gen` | **Resolved** | See "Detail on Finding 2" below. |
| 3 | NIT | "Armed" undefined after `segmentEnd` / `cancel()` | **Resolved** | §3.1.1 defines armed ⇔ `currentToken != 0`. `cancel()` sets `currentToken = 0` and `segment = nil` (§4.2, §4.2.1). `freeze()`/`position()` return `nil` iff `currentToken == 0`. After `segmentEnd` the segment stays armed until the next arm. The engine's `nil` handling is specified. |
| 4 | NIT | Timing fields unspecified in non-phase states | **Resolved** | See "Detail on Finding 4" below. |

### Detail on Finding 1

- §4.4 now runs: state → `segmentToken += 1; armSegment(Segment(...))` → `emit()` → cue → tick.
- §3.2 reorders the reminder, transition and countdown bullets as arm → emit → audio.
- §3.3 reminder steps are: state → arm cap → capture `gen`/`seg` → emit → speak. The round-2 capture-after-arm
  rule is kept.
- §5.3 adds an explicit resume order: restore → arm with the rewound `startNs` → emit → tick/speak.
- §1.7 adds a general ordering rule. The `repCompleted` emit is correctly identified as the only non-entry emit.
- §8.2 notes that `initialProgress ≈ 0` at entry.
- §11.4 #1 adds the simulator ordering check.

### Detail on Finding 2

- The §4.2 handler is `post(r.event, seg: currentToken)`.
- §4.2.1 guards only `seg == segmentToken` and states "The clock queue never reads any engine property".
- §5.1 is consistent with this.
- The reminder closure, which is captured on main, keeps `gen` + `seg` + `state == .reminder` (§3.3, §5.1). No
  leftover `gen:` usage on the clock path (grep checked).

### Detail on Finding 4

- §1.7 adds the phase-timing rule: all four timing fields are non-zero only in phase states and paused-in-phase.
  When paused in a phase, `phaseRemainingMs` is the frozen value and the epoch fields are 0.
- The rule is enforced by one `isPhaseState` check before `clock.position` is read.
- §11.1 adds decode tests for a phase map (64-bit epoch values), for non-phase maps, and for a paused map.

## Interaction checks on touched sections (no blocking issues)

- **Token guard vs. queue serialization.** `armSegment` and `cancel()` run inside `queue.sync`, so they are
  serialized with the fire handler.
  - The `currentToken` that the handler posts is always the token of the segment that `due()` evaluated.
  - Main bumps `segmentToken` before it re-arms, so any already-queued event for the old segment is dropped.
  - Generation bumps also bump `segmentToken` (§5.1), so dropping `gen` loses no protection.
- **Resume vs. the ring.** The restart key includes state, so going paused → phase restarts the ring.
  - The resume emit follows the re-arm with the rewound `startNs`.
  - So `initialProgress` = (beat index × interval) / duration, which matches the audible tick replay.
- **Resume vs. heartbeat.** `lastHeartbeatNs` is seeded at arm time (round 3), so arming before the emit doesn't
  change heartbeat behaviour.
- **Reminder ordering vs. the phase-timing rule.** The reminder is a non-phase state, so its emit carries 0 timing
  either way. Capturing `seg` after the arm keeps `reminderDidFinish` reachable.
- **Pause between the end fire and main handling it.** The segment is still armed by the new definition, so
  `freeze()` returns the clamped position (`elapsed ≤ len − 1`, `remainingMs = 0`), which is consistent with
  §5.3.
- **§11.4 #1 tolerance.** `phaseStartedAtMs` uses a negative delta, which truncates toward zero, and
  `phaseEndsAtMs` uses a positive one, which truncates down. Their difference can therefore be
  `phaseDurationMs − 1`. The stated ±1 ms tolerance covers this.

## Findings

### 1. NIT: Wrong cross-reference direction in §1.7

**Problem.** §1.7, in the paragraph after the epoch-conversion code block, says "When paused in a start stage, all
four timing fields are 0 (phase-timing rule below)". The phase-timing rule is *above* that paragraph.

**Fix.** Change "(phase-timing rule below)" to "(phase-timing rule above)".

## Verified Assumptions

- The touched sections are internally consistent. All of the following are stated in the same arm → emit → audio
  order:
  - `enterPhase` (§4.4);
  - the three stage kinds (§3.2, §3.3);
  - resume (§5.3);
  - the §1.7 rule;
  - the §12 row.
- `segmentToken` is bumped on every arm, every cancel and every generation bump (§4.2.1, §5.1). This makes the
  `seg`-only clock guard equivalent to the old `gen` + `seg` guard.
- The armed definition matches the `cancel()` body in both §4.2 and §4.2.1, and the `freeze()`/`position()` `nil`
  contract that §3.1.1, §1.7 and §5.3 rely on.
- The current Dart ring uses only `phaseDurationSeconds`. Earlier rounds verified this at
  `session_screen.dart:238`. The new `initialProgress` therefore depends on the ordering fix, and the revised
  design now has that fix.

## Unverified / Wrong Assumptions

- UNVERIFIED (device only, unchanged from earlier rounds):
  - The `DispatchTime` uptime clock and the clock queue keep running while the screen is locked (§11.4 #4 / TC-6).
  - `didFinish` is delivered while the app is backgrounded. The cap mitigates a missing callback.
  - The reminder cap never truncates the longest reminder (§11.4 #2).
- No wrong assumptions were found in the revised sections.

## Verdict

HIGH: 0, MEDIUM: 0, NIT: 1 → **APPROVED**
