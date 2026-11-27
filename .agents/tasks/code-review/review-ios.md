# iOS native engine review (area A)

Scope: `ios/Runner/AppDelegate.swift` (1582 lines) and `ios/RunnerTests/RunnerTests.swift`, at HEAD a63a617. Read-only review; nothing was built or run on a device, so audio-session and background behaviour below is from code reading only.

**Verdict: APPROVED.** No confirmed correctness bug that would break a workout. The Phase Clock, stale-callback guards and arithmetic are carefully done. What remains is a handful of LOW edge cases, a test-coverage gap around the engine itself, and some dead code.

Watch for: (1) after a media-services reset the cached AVAudioPlayers are never rebuilt (possible, LOW); (2) resume from a paused first beat does not re-fire the breathing cue (confirmed, LOW); (3) the engine's pause/resume/stop paths and the new empty-tick prep phase have no automated test (confirmed, LOW).

## High-level view

The threading model holds up. The clock queue owns segment, cursor, timer and token. Main calls in with `queue.sync` and receives events through `main.async`. The queue never reads engine state, and `fire()` never calls `sync` on main, so a deadlock is not possible. Every async path that can outlive a state change (clock events, reminder callbacks, speech delegate hops) is rejected by `segmentToken` or `StageTicket`, and every state-leaving path bumps those tokens.

The squat bracing prep phase with an empty `metronomeTickSource` is a clean silent no-op. `AssetLoader.url` returns nil for an empty name, `MetronomePlayer.tick` returns on nil, and nothing is logged or cached. The prep range 1..5 is clamped on the Dart side and again in `validatedSettings`, and `validatePlan` accepts any `beatCount` from 1 to 16.

The remaining risks are around the edges: audio-player cache lifetime, cue behaviour on resume, deactivation errors being swallowed, and a thin test net for the engine layer.

<details>
<summary>Issues (9)</summary>

1. **Stale players after media-services reset** (LOW, possible) — `MetronomePlayer.players`, `BreathingCuePlayer` players and the synthesizer survive `mediaServicesWereReset`. Rebuild or drop them on reset.
2. **No breathing cue after resume at beat 0** (LOW, confirmed) — resume re-ticks but never re-fires the cue. Re-fire the cue in the `k == 0` case.
3. **Swallowed `setActive(false)` failure** (LOW, possible) — `try?` hides a busy-session error and `active` is cleared anyway. Log it and retry deactivation.
4. **Engine paths untested** (LOW, confirmed) — no test for pause/resume/stop, the empty-tick prep phase, or a plan with a `breathingPreparation` phase. Add a validatePlan test and extract the engine state machine behind an injectable seam.
5. **No `completesRep` check** (LOW, confirmed) — a non-preview plan with no rep-completing phase loops forever at 0 reps. Reject it, or document that it is allowed.
6. **Rep-count voice overlaps the next phase's cue** (LOW, possible) — `speakRepCount` and the next phase's breathing cue/tick fire in the same turn. Confirm on device whether it is intelligible.
7. **Native/Dart bound mismatch** (NIT) — native accepts interval 0.2..5 s, beats up to 16, countdown up to 60; Dart caps at 0.5..2 / 5 / 15. Harmless defensive headroom; note it in the contract doc.
8. **Dead code** (NIT) — `Segment.capOnly` is never read; `FrozenPosition.segment/elapsedNs` are unused; the `.repCompleted` branches of `pause`/`resume` are unreachable; the `catch` in the channel handler can never fire. Delete or comment.
9. **Single 1582-line file** (NIT) — split into Timeline, Engine, Clock and Audio files. Not urgent.

</details>

<details>
<summary>Details</summary>

### Resume loses the breathing cue (LOW, confirmed)
`AppDelegate.swift:1006-1017` (the phase case in `resume()`) re-arms at beat `k` and plays only the metronome tick ("no cue re-fire"). If the user paused during beat 0 of an inhale/exhale phase (the common case, since pause is usually a reaction), the resumed phase starts with a tick and no spoken or sounded cue. For an eyes-free app that is the one phase the user could not see. Fix: when `k == 0` and `breathingCueEnabled`, call `cuePlayer.fire(phase.breathingCue)` in that branch.

### Cached audio players are never rebuilt after a media-services reset (LOW, possible)
`AppDelegate.swift:581-584` turns `mediaServicesWereReset` into `fail(...)`. `MetronomePlayer.players` (`:1342-1368`) and the two `BreathingCuePlayer` players (`:1371-1402`) are created once and kept. After a reset, AVAudioPlayer instances are invalid and would stay silent on the next start until the app is relaunched. Checked: `stopAll()` does not clear the dictionary and nothing recreates the cue players. I did not reproduce a reset. Fix: in the reset observer, call a `reload()` that empties `players` and re-preloads the cue players.

### Deactivation errors are swallowed (LOW, possible)
`teardownAudio` (`:1060-1067`) uses `try? session.setActive(false, ...)` and sets `active = false` regardless. Right after `stopSpeaking(.immediate)` the synthesizer can still be winding down, and a busy-session error is plausible. The effect would be that other apps are not notified and the session stays active until the next `activate()`. Not confirmed. Fix: log the error with `os_log`, and leave `active` true on failure so the next teardown retries.

### Plan without a rep-completing phase (LOW, confirmed)
`validatePlan` (`:219-248`) never requires one phase with `completesRep == true`. `handlePhaseElapsed` (`:926-948`) then loops phases forever with `repCount` stuck at 0. Dart's `buildPlan` always sets it on `returnMovement`, so this is only reachable through a bad plan. Fix: reject a non-preview plan with no `completesRep` phase as `.invalid("completesRep")`.

### Rep count voice and next-phase cue start together (LOW, possible)
`handlePhaseElapsed` calls `voice.speakRepCount` and then `enterPhase` in the same turn, which fires the inhale cue and the tick for phase 0. For squat the next phase is the bracing inhale, so "하나" plays over the inhale cue. It is a design trade-off (count at rep completion), so I only flag it for a listening test on the phone. Fix if it is muddy: delay the cue by roughly one syllable, or skip the tick on that entry.

### Tests do not reach the engine (LOW, confirmed)
`RunnerTests.swift` covers `SessionTimeline` (due/anchor/validatePlan) and `ReminderSpeaker` well. It never mentions `breathingPreparation` or an empty `metronomeTickSource` (grep confirms), and `WorkoutEngine` is `private`, so pause/resume position maths, token bumping and the watchdog hand-off are untested. The riskiest logic from recent iterations (squat prep, pause/resume) is therefore only guarded by reading. Fix: add a validatePlan case with a squat-shaped plan (prep, empty source, beatCount 1..5), and consider making the engine's state machine testable through a clock/audio protocol.

### Dead code and leftovers (NIT)
- `Segment.capOnly` (`:129`) is written at every `arm` but never read.
- `FrozenPosition.segment` and `.elapsedNs` (`:1176-1183`) are unused outside `freeze()`.
- `case .repCompleted` in `pause()` (`:957`) and `resume()` (`:1019`) can never be reached; `state == .repCompleted` only lasts within one synchronous call.
- The `catch` in the method-channel handler (`:34-37`) cannot trigger because `start` and `resume` handle their own errors and never throw.
- Nothing remains of the reverted guidance feature in the Swift sources or tests (grep for "guidance", "동작 안내" found no matches in the two files).

### Bounds differ from Dart (NIT)
Native clamps instead of rejecting: interval 0.2..5 s, `beatCount` capped at 16, countdown at 60, transition 0.2..3 s. Dart sends 0.5..2, 1..5, 0..15. Because settings are clamped to the tighter range at both ends this is just headroom. The reminder text limit counts Characters natively and UTF-16 units in Dart, so native is never stricter.

### Smaller notes (NIT)
- The clock queue is created with default QoS (`:1195`); using `.userInteractive` costs nothing and helps tick jitter under load. Ticks and cues are played from main, so a long main-thread frame delays them; acceptable by design.
- `MPRemoteCommandCenter` handlers are registered (`:593-606`) but the session uses `.mixWithOthers`, which usually prevents the app from becoming the Now Playing app, so lock-screen controls may never appear. Not checked on a device.
- `validatedSettings` stores `exerciseId` unvalidated (`:640`); harmless, Dart sanitises on load.
- File size: one 1582-line file holding timeline, engine, clock, players and voice. Splitting into 4-5 files would help navigation. LOW priority.

</details>

## Verified OK

- Clock queue ownership: segment, cursor, timer and token are touched only inside `queue.sync` or the queue's own handler; `position()` and `freeze()` read under `sync`; no deadlock cycle with `main.async`.
- Stale guards: `handle()` drops events whose token is not the current `segmentToken`; reminder callbacks are checked with `StageTicket` plus `state == .reminder`; late `finished` after a watchdog, and a ceiling event after `finished`, are both dropped because each path bumps `segmentToken` before continuing.
- Pause/resume/stop: pause bumps generation and tokens, freezes position, tears down audio and deactivates the session. Resume reactivates, restarts keep-alive before re-arming, and rewinds saturating. Frozen beat index is clamped to `[0, beats-1]`. Stop and fail are valid from any state, and `start` pre-cleans without emitting a stray `stopped`.
- Interruption and route change: `.began` pauses, `.ended` is intentionally ignored, `oldDeviceUnavailable` pauses, reset fails cleanly. Observers use `queue: .main` and weak self.
- Arithmetic: all clock-time subtractions go through saturating `deltaNs`; additions use `plus` or bounded values (at most 300 s ceiling, 16 beats at 5 s); `due()` only converts a non-negative elapsed to `UInt64`; `freeze()` has `lenNs - 1 ≥ 0`; `rewound` saturates at 0. No unchecked trap found.
- `validatePlan`: NSNumber/Bool discrimination, NaN/infinity, and clamp-before-Int conversion are all handled; empty `phases` and missing keys are rejected with a readable error.
- Empty tick source (squat prep): silent no-op in `AssetLoader`, `MetronomePlayer.tick` and `handleBeat`; breathing cue for prep is still fired at entry; `runningState` maps the prep phase to `.breathingPreparation`.
- Reminder: 0.8 s gap applied to all cues except the last, so completion is not delayed; liveness refreshed on `didStart`, `willSpeakRange` and non-last `didFinish`; heartbeat each second drives the 30 s stall check; 300 s ceiling is a constant backstop; replay and stop leave old utterances untracked by identity.
- Retain cycles: VoiceGuide owns ReminderSpeaker, which holds VoiceGuide weakly; clock and reminder closures use `[weak self]`; the engine lives for the app lifetime.
- Keep-alive: silent looping player started before stage 0 and before re-arming on resume, restarted by the per-second heartbeat check, and `UIBackgroundModes: audio` is present in `Info.plist`. Whether a volume-0 stream keeps the app alive when locked was not tested on a device.
- Rep-count voice: Korean ordinals 1..20 then Sino-Korean; `sinoKorean` gives the right text for 10..15 countdown values.
