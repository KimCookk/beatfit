# Design Review — Native Engine Refactor

Reviewer: design-review subagent (fresh read, no prior context).
Documents reviewed:
- `requirements.md` (full, both halves)
- `design.md` (full, all three read passes)
- Source cross-checks: `ios/Runner/AppDelegate.swift`, `tool/render_audio.py`,
  `android/.../WorkoutService.kt`, `android/.../MainActivity.kt`,
  `lib/ui/session_screen.dart`, `lib/ui/rep_theme.dart`, `assets/audio/source/`,
  `assets/audio/rendered/`, `assets/design/`.

This is a **revision pass**: the design opens by stating it addresses a prior
`design-review.json` (3 HIGH, 5 MEDIUM, 6 NIT) and carries a per-finding ledger at the end.
I reviewed it fresh — I did not take the ledger's "Addressed" claims at face value; I
re-checked each contested area against the design body and against source.

## Verdict summary

The design stands on its own. The Dart↔Native contract — the centerpiece the task flags as
blocking if vague — is pinned concretely: exact Dart classes, field names, types,
nullability, enum wire encoding, the `start` argument map (shown as literal JSON), and the
full `SessionSnapshot` payload. The eight scrutiny points from the task brief are all
satisfied in the design body (not just asserted in the ledger). My source cross-checks
confirmed every "verified"/"existing-behavior" claim the design leans on.

I found **no HIGH or MEDIUM findings**. The remaining items are NITs: small imprecisions or
confirm-with-owner data choices the design already flags. Per the mechanical rule (HIGH+MEDIUM
== 0 ⇒ APPROVED), the verdict is **APPROVED**.

---

## Scrutiny checklist (the eight blocking concerns from the brief)

1. **Contract pinned concretely?** YES. §1.1–§1.4. `SessionPlan`/`PlanPhase` Dart classes with
   every field typed (§1.2); enum wire encoding = lowercase `name` String (§1.1); the literal
   `start` argument map with nested `phases` list-of-maps (§1.2); full `SessionSnapshot` field
   set superseding today's `{status,preview,count,phase,remaining,phaseSeconds,message}` (§1.3);
   control-method table with args/returns/semantics (§1.4). No hand-waving.

2. **Phase Clock (time axis), not audio completion, drives transitions?** YES. §2.1 step 5
   advances "on clock elapse"; §2.2 commits to a `DispatchSourceTimer` on a dedicated serial
   queue, wall-clock-anchored, plus a silent keep-alive stream; §2.1 explicitly states the engine
   never advances from an audio/speech completion callback (AC-NFR-1.1) and that killing a sound
   does not change timing (AC-NFR-1.2). This is the exact mechanism replacing the current
   `audioPlayerDidFinishPlaying → next phase` — which I confirmed is what the live code does.

3. **Native is a generic executor; all exercise differences in Dart data?** YES. §2.1: engine
   holds only `[PlanPhase]`, contains zero exercise identifiers (AC-NFR-2.1). Squat bracing is
   data (§1.2 squat plan example, §3.1 `BreathingPattern.bracing`); `completesRep` encodes the
   rep rule as data; `displayLabel` is an opaque echo string, not a switch key (CR-1.3). The
   throwaway-8th-exercise test (Part 7) guards 7→100. No `if (exercise=="squat")` anywhere.

4. **Cue is a short one-shot at phase entry, excluded from time math; metronome is tempo owner
   (1/sec), independent of Cue, may overlap?** YES. §2.4 Cue is fire-and-forget, length never in
   time math (FR-11/AC-3.3); §2.3 metronome ticks at t=0..N−1 → N ticks for an N-second phase,
   tick at t=0 coincides with the Cue (AC-3.4 overlap). FR-10/§2.1 step 2–4: Cue fired, then
   metronome started, then clock armed — phase timer not blocked by Cue.

5. **0.5s removed, integer seconds?** YES. §3.4 `firstPhaseDuration`/`secondPhaseDuration` are
   `int`; `contractionHalf/releaseHalf/_formatHalf` removed; §4.1 drops the half-second render
   loop and the "27 cues / 0.5s resolution" line (both confirmed present in the live
   `render_audio.py`). §5.1 stepper steps whole seconds; formatter `'$t 초'`.

6. **Stop total; reminder-OFF/breathing-OFF branches; auto rep increment; squat bracing?** YES.
   CR-5.2/§1.4: stop cancels timer, keep-alive, metronome, Cue, voice, clears Now-Playing,
   deactivates session, emits `stopped` from any state. Reminder gating §2.5 + §3.3 (reminder
   voice only when `reminderEnabled && !isPreview`); breathing-OFF §2.1 step 2 (gated by
   `breathingCueEnabled`) with metronome/rep unaffected (TC-2). Rep increment on `completesRep`
   elapse (§2.1 step 5a). Squat bracing is `[breathingPreparation(inhale), active(none, descend),
   returnMovement(exhale, ascend)]` with `completesRep` on the last (§1.2, §3.3).

7. **Background/screen-OFF (clock keeps running natively), interruption, foreground restore as
   first-class?** YES. §2.2 is the design's headline risk section — it names and rejects
   `Timer`/main-run-loop timer and `CADisplayLink`, and commits to silent keep-alive + wall-clock
   anchoring, with a full keep-alive lifecycle (start/pause/resume/stop) and a per-second
   watchdog. §2.6 routes the existing (confirmed-present) interruption/route/reset observers into
   `engine.pause()/fail()`, no auto-resume (AC-NFR-8.3). Foreground restore via emit-on-`onListen`
   + per-second emits (§1.3, §2.6). The App-Store/on-device risk is explicitly flagged for
   on-device verification (TC-6), which is the honest treatment of an unprovable-on-paper item.

8. **Flutter display-only; SessionPlan→Runtime→SessionSnapshot boundary swap-ready?** YES. §1.3
   CR-4.2 Flutter recomputes nothing; §5.2 session screen renders snapshot fields verbatim, keeps
   no timers; §5.3 ring animates from `remainingSecondsInPhase`/`phaseDurationSeconds` in the
   snapshot. §3.5 `WorkoutPlatform` abstraction unchanged in role; NFR-5.1 no AVFoundation type
   leaks into the contract — a future Dart runtime can implement the same interface.

**Android + ring (extra brief items):** Android handling specified — Part 6 picks approach (a)
thin stub emitting `unsupported` (distinct terminal state, no-retry), keeps channel wiring,
compiles, no engine port. I confirmed the channels live in `MainActivity.kt` with `RepAudio`
holding the sink, so a stub can emit `unsupported` without the foreground `Service` — feasible.
Neon-neumorphic ring is mapped to the new model (§5.3), not discarded, and all four glow PNGs
it references (`contraction_glow`, `release_glow`, `preparation_glow`, `paused_glow`) exist in
`assets/design/`.

---

## Findings

All findings below are **NIT**. None affects the verdict.

1. **NIT — §2.5 mischaracterizes the current rep-number timing.** The design says "The *current*
   engine speaks the number at the **start** of the active phase (verified: … `playPhase()` …)."
   The live `playPhase()` speaks the number only on the **contraction** sub-branch, and which
   physical phase that is depends on the `contractionFirst` setting — so today it is not
   unconditionally "the active phase / phase 0." This does not change the design's decision
   (speak on rep completion) or any contract field; it is only a slightly loose description of
   prior behavior.
   *Fix:* reword to "the current engine speaks the number when entering the contraction phase
   (which, under `contractionFirst`, may be phase 0 or phase 1)."

2. **NIT — glow width/height switch not mentioned in the §5.3 remap.** `session_screen.dart`
   keys not only the glow PNG filename but also `glowWidth`/`glowHeight` (and `_dot.png`) off the
   old `_assetState` strings (`'contraction'`/`'preparation'`/else). §5.3 remaps the glow *name*
   lookup to the new `currentPhaseType`/`state` but is silent about the per-state width/height
   switch and the dot asset, which also need rebinding to the new values.
   *Fix:* add one line to §5.3: "the `glowWidth`/`glowHeight` size switch and `*_dot.png` lookup
   rebind to the same new state keys as the glow PNG."

3. **NIT — squat action-language labels are best-guess (already flagged).** §1.2 note /
   assumption #8: "앉기"/"일어서기"/"숨 참기 준비" and the descend→`active` / ascend→`returnMovement`
   mapping are design guesses because the FR-2 table leaves Squat blank. The design correctly
   marks this data-only and single-sourced in the squat template, requiring product-owner
   confirmation before shipping. Non-blocking because it changes no contract shape and no code
   path — only string data.
   *Fix (owner action):* confirm the four Korean squat strings with the product owner.

4. **NIT — per-exercise reminder text is best-guess (already flagged).** `Exercise.reminderText`
   Korean phrasing (§3.1, assumption #12) is not pinned by spec. Data-only, confirm wording.

5. **NIT — rep-ordinal table size and >20 fallback are design-chosen (already flagged).** §2.5 /
   assumption #11: 순우리말 1..20 then Sino-Korean numeric fallback. The scheme is deterministic
   and never silent, which is what matters; the table length is a product/linguistic choice.
   *Fix (owner action):* confirm 순우리말 vs Sino-Korean and the 20-entry cutoff.

6. **NIT — clamp bounds are design-chosen (already flagged).** §3.4 first 1..10s, second 1..15s,
   bracing-prep fixed 2s, countdown 0..30s, native outer bound 1..60s. FR-13 explicitly delegates
   exact bounds to the design, so these are legitimately the design's call; flagged only for
   owner acceptance.

---

## Verified Assumptions (checked against source — correct as the design states)

- **Audio-completion drives phases today.** Confirmed: `AppDelegate.swift`
  `audioPlayerDidFinishPlaying` advances phase/tick/rep. This is exactly what the refactor
  removes (NFR-1).
- **`en-US` voice guard + English "one".."ten".** Confirmed in `start()` (`AVSpeechSynthesisVoice(language:"en-US")`) and `playPhase()`
  (`["one"…"ten"][number-1]`). The design's ko-KR swap and ordinal replacement are grounded.
- **Current channel names/shapes.** Confirmed `MethodChannel('rep_breath/control')` with
  `loadSettings/saveSettings/start/pause/resume/stop` and `EventChannel('rep_breath/events')`
  emitting `{status,preview,count,phase,remaining,phaseSeconds,message}`. The design's
  supersession is accurate.
- **Half-second render scheme + asset names.** Confirmed `render_audio.py` renders
  `contraction_2..10`/`release_2..16`, `preparation_tick/preparation_start/start_gap`, and prints
  "Rendered 27 … 0.5s (half-second) resolution." Rendered dir matches. The design's §4.1 deletions
  and additions are precise.
- **Audio source files exist for the new Cues/ticks.** Confirmed `assets/audio/source/` holds
  `inhale.mp3`, `exhale.mp3`, `contraction_beat.mp3`, `release_beat.mp3` — so trimming Cues and
  ticks from existing sources (no new recording) is feasible (FR-4/NFR-9.1).
- **Cue→phase mapping consistency.** Confirmed the current tool maps `exhale.mp3`→contraction and
  `inhale.mp3`→release, matching FR-6 (active→exhale, returnMovement→inhale).
- **Pause currently restarts phase / prefixes a 3s countdown.** Confirmed `resume()` calls
  `prepare(3)` for mid-exercise pause. The design's switch to freeze-and-continue (CR-5.3) is a
  deliberate, justified change from this real behavior.
- **Interruption/route/reset observers + `MPRemoteCommandCenter` exist.** Confirmed in
  `RepAudio.init()`. §2.6 reuses them — grounded.
- **Ring painter + glow assets exist and map cleanly.** Confirmed `_PhaseProgressRing`/
  `_RingPainter` with `reversed`/`phaseKey`/`duration`, and all four `*_glow.png` present. §5.3 is
  feasible.
- **Android registers channels in `MainActivity`, `RepAudio` holds the sink.** Confirmed — the
  thin-stub emit of `unsupported` does not require the foreground `Service`. Part 6 is feasible.

## Unverified / Wrong Assumptions

- **Wrong (minor):** §2.5's claim that the number is spoken "at the start of the active phase" —
  live code gates it on the contraction sub-branch under `contractionFirst` (see Finding 1).
  Wrong only as a *description of today*; the design's own new behavior is unaffected.
- **Unverified (design flags these; not resolvable on paper):**
  - Silent keep-alive stream keeping the `DispatchSourceTimer` firing on-time while backgrounded
    on iOS 17/18, and App-Store acceptance of the background-audio use (§2.2, assumption #10).
    The design correctly routes this to on-device TC-6 — the single highest-risk item, honestly
    scoped.
  - Squat phase mapping/labels (assumption #8), per-exercise reminder text (assumption #12),
    rep-ordinal table/fallback (assumption #11), and clamp bounds (assumption #9) — all data/
    wording choices the design flags for owner confirmation. None are contract-shape decisions.

These unverified items are either committed to on-device verification or are data-only wording
choices. They do not block the design: the structure, contract, and mechanisms around them are
fully specified, so confirming a Korean string or an on-device timing result does not require
re-architecting anything.

---

## Conclusion

The design resolves the prior round's issues in the document body (verified, not just claimed in
the ledger), pins the contract concretely, and satisfies all eight blocking scrutiny points plus
the Android and ring requirements. No HIGH or MEDIUM findings remain; the six NITs are
imprecisions or owner-confirmation data choices the design already surfaces.

**Verdict: APPROVED.**
