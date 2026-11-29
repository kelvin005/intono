# ADR 0011: Phase 3 scale mode (scale data, grader, score-informed segmentation, scale screen, finger/string results)

Status: **Accepted** (Kelechi, 2026-11-27; answers below). Item 1 (scale data) is implemented in the PR that adds this ADR; items 2 to 5
are designed here at the level needed to order the work and are filled in by their own PRs. Checked against `docs/architecture.md`
("Feature modules", "Scale grading rules", "Coaching", "Practising without staring", "Match my A"); where this ADR differs from the doc,
the difference and Kelechi's decision are stated below. v1 scope (no accounts, no backend, one-time Pro unlock) is ADR 0012.

## Context

Phase 3 starts with scale mode (Kelechi, 2026-11-27), in this order: (1) scale definitions as data; (2) a scale grader over
`intono_read_notes`; (3) score-informed segmentation, the hard Phase 3 gate (ADR 0004, `phase-3-plan.md`): recall >= 0.995 on short
notes (100 to 250 ms) with a 100 to 150 cent neighbour step, on a fresh sealed set; (4) the scale screen; (5) finger/string mapping of
results, stored locally (input to the heatmap and spoken tips).

## Decisions

### 1. Scale definitions as data (implemented)

- `app/assets/scales/beginner.json`, **generated** by `tools/scales/gen_scales.py` (no note or finger typed by hand). CI fails if the
  committed file differs from what the generator makes.
- Keys, beginner first: G, D, A, C, F major; A, D, E minor in natural, harmonic and melodic forms (melodic ascends with a raised 6th and
  7th and descends natural). 1 octave for every scale; 2 octaves where both fit first position (G3 to B5): G and A major, A minor in all
  three forms. 19 scales.
- Each scale: ascending, then descending, the top tonic once. Notes as **MIDI numbers with key-correct spelling** (B♭ in F major, D♯ in
  E harmonic minor). **No frequencies**: the A4 reference and the tuning system belong to the grader, so the data does not change when
  the reference does (presumably what "Match my A" sets; to be confirmed against the doc).
- **First-position fingering per note:** the lowest string on which the note is 0 to 6 semitones above the open string (an open string
  rather than a 4th finger, the usual beginner choice), the E string up to +7 (B5). Finger 0 open, 1 (+1 low, +2), 2 (+3 low, +4 high),
  3 (+5, +6 high), 4 (+7). Low/high placement is stored where a finger has two places.
- Dart model `ScaleLibrary` / `ScaleDef` / `ScaleNote`. The tests check the data **independently of the generator**: pitch from
  string + finger, intervals per type in both directions, spelling against pitch, one letter per step, range, shape.

### 2. Scale grader (next PR)

- Input: the expected `ScaleDef` and the notes from `intono_read_notes` (`midi_note`, `mean_cents`, `t_start`, `t_end`, `frame_count`,
  confidence), collected while the scale is played. Pure Dart, no audio.
- **The grade uses the note's mean pitch, not the live display value** (architecture doc, ADR 0001): `intono_note.mean_cents` against the
  target in the engine's current tuning and A4 reference. Cents to the expected note when the engine's nearest note differs:
  `(midi_note - expected) * 100 + mean_cents` (exact in equal temperament; just and Pythagorean need per-degree offsets and come with the
  tuning-system work).
- **A note counts when it lasts 80 ms or more** (Kelechi, 2026-11-27; this replaces the architecture doc's 150 ms, which marked fast
  semiquavers of about 120 ms as missed). 80 ms sits just above the ADR 0004 glitch rule's 12 frames (64 ms). Shorter notes are not
  graded: they are dropped before alignment, so a glitch does not shift the grades; an expected note played that short is reported as
  missed. `min_note_ms` in the config.
- **Alignment: semi-global edit distance** of the played sequence to the expected one. A match within 50 cents costs 0; a wrong note, a
  missed note and an extra note cost 1 each; the **unplayed rest of the scale costs nothing**, so the same alignment works while the scale
  is being played (the glance view) and after it (the results). Missed, extra (a repeated or slipped note, a stray speech note) and wrong
  notes (including octave errors) are each one edit and later grades do not shift. Two details found with the scale screen: without the
  free tail, a run in progress could jump into the descending half to "save" missed notes, and the opening tonic tied with the closing one;
  and at the end of a run in progress, a wrong note within 3 semitones of the note due takes that note's place (red at once), while a
  farther stray note stays an extra. Same-pitch splits are merged before alignment (Kelechi, deferred from ADR 0004): consecutive notes
  with the same MIDI number, a gap of at most `merge_gap_ms` (120) **and** mean pitches within `merge_max_cents_diff` (25) of each other.
  The pitch condition was added with the grader: without it, a note played 60 cents sharp (an F#4 that the engine names G4 -40) merged
  into the G4 that followed it.
- **Grade per expected note:** 🟢 within ±5 cents, 🟡 within ±15 cents, 🔴 beyond, or missed (counted as 🔴 in the score).
- **Score % = (🟢 + 0.5 × 🟡) / expected notes** (Kelechi, 2026-11-27; this replaces the architecture doc's "share of notes within ±10¢").
  The 🟢 / 🟡 / 🔴 counts are shown next to the %.
- **Thresholds come from a config file bundled with the app** (v1, no remote-config vendor), `app/assets/config/grading.json`:
  `grade_green_cents` 5, `grade_yellow_cents` 15, `min_note_ms` 80, `merge_gap_ms` 120, `merge_max_cents_diff` 25, read through one
  interface (`GradingConfigSource`) so a different source could replace it later without touching the grader.
- Tests first, on synthetic note sequences (missed, extra, repeated, octave error, merged, short, every grade boundary), then on the
  engine's own output for the synthetic phrase sets.

### 3. Score-informed segmentation (the hard gate)

- In scale mode the app knows the expected next note. The note HMM's switching cost toward that state is lowered (ADR 0004 "Known
  limit"), so a short note 100 to 150 cents from its neighbour is visited. This is a **DSP change and a C API change** (the engine has to
  be told the expected sequence or the next note): its own ADR, with the sealed set pre-registered before any run (seeds and hash), one
  run, reported as measured. Free mode is unchanged (identical output, G7). Also before Phase 3 closes: the disabled
  `DISABLED_ShortNoteNextToA150CentStepWithVibratoKnownLimit` passes, and the ADR 0004 glitch rule is revisited after ADR 0007.

### 4. Scale screen

Choose a scale → **glance view** while playing (the whole screen green, yellow or red: the grade of the note just finished, read in
peripheral vision from the music stand) → results ("play, then review"): every note coloured, the score with the 🟢/🟡/🔴 counts, "play
again". The architecture doc's "tap-to-replay of the student's own audio" is **not** in this item: it means keeping the run's audio on the
device; it is in v1, RAM only, per ADR 0013, and comes with the review screen.

### 5. Finger/string results, stored locally

Each graded note keeps its string and finger from the scale data, so a session's results become per-(string, finger, placement)
statistics stored on the device (never audio), in the doc's local database (SQLite via drift; `sessions` and `note_stats`, with
`string`, `finger` and `placement` added so the heatmap is per finger, as "Coaching" asks). They feed the finger-level heatmap and the
templated tips, which come after item 5. No outbox or sync tables (ADR 0012).

## Answers (Kelechi, 2026-11-27)

1. **Thresholds:** no remote-config vendor; a config file bundled in the app for v1.
2. **Score:** 🟢 = 1, 🟡 = 0.5, 🔴 = 0; the green/yellow/red counts are shown next to the %.
3. **Fingering:** open strings by default (standard for beginners); 4th-finger variants can be an option later.
4. **Architecture doc:** in the repository as `docs/architecture.md` (#27). Its Backend, Sync and App-Store-subscription sections are
   outdated (ADR 0012).

## Answers to the questions raised by reading the doc (Kelechi, 2026-11-27)

1. **Minimum graded note: 80 ms**, not 150 ms, so fast scales are not marked missed; the 120 ms semiquaver case is a test.
2. **Replay of the student's own audio: yes in v1, in RAM only** (at most the last 60 s of the run, discarded when the review screen
   closes, never written to disk or uploaded). Designed in its own ADR (0013); the rule "never log or upload audio" stays true.

## Consequences

- No change to `intono.h`, the DSP, a gate or a threshold in item 1. Item 3 will change the DSP and the C API by its own ADR.
- New files only: the generator, the asset, the Dart model and its tests, a CI check.

## Status note 2026-11-28: what a run is worth (phone test findings, Kelechi)

Phone test 1 (G major, slow video) showed a +1029¢ "G3", +511¢ "A3" and so on, and test 2 (silence) was graded 0% and saved. Rules
now in force (thresholds in `grading.json`, nothing remote, ADR 0012); Kelechi pre-approved this batch and its ADR notes:

1. **Wrong notes.** A played note further than `label_window_cents` (60, the engine's own label window of ADR 0018) from the note
   due is a **wrong note**: shown by its own name ("played E4, expected G3"), never given cents, and the expected note counts as
   **missed**. The aligner's free match is now the same 60 cents (was 50), so a note 55¢ flat is the expected note, 🔴 at -55.
2. **Not heard.** Fewer than `min_heard_fraction` (25%) of the expected notes heard (played or wrong): **no grade, no save, no tips,
   no heatmap update**: "I didn't hear you play. Check the microphone, come closer, or play louder."
3. **Bad runs.** More than `bad_run_fraction` (50%) of the expected notes missed or wrong: the results are shown but the run is not
   saved unless the player taps **Save** on "Save this run?" (the default is "Don't save"; leaving the screen is "No").
4. **Only saved runs feed tips and the heatmap**, and of those only notes graded within the window (ADR 0016 status note).
5. **One-time cleanup** of history written before these rules (`PracticeStore.applyTrustedNotesRules`, settings key `grading_rules`):
   stored notes beyond the window become missed without cents, sessions with more than half of their notes missed are deleted
   (they would not have been saved now), totals and `note_stats` are recomputed from `graded_notes`. It runs once per install.

No change to `intono.h`, the DSP or the database schema.

## Status note 2026-11-28: Start / Stop, live colour, "am I being heard?" (phone test findings, Kelechi)

**What ended a run before:** only the last note of the scale being heard (at once), Stop, or the app leaving the foreground. There was no
timeout, and choosing a scale started listening immediately, so a player who was not ready (or a silent room) produced a graded run.

Now (thresholds in `grading.json`):

1. **Choosing a scale shows the Start screen** (the scale's notes, a level bar, "Count-in: on/off", **Start**). **Start** begins the run,
   after a 3-2-1 count-in (`count_in_seconds`, 3; the player can switch it off) if it is on. **Stop** ends it.
2. **A run ends** on Stop, or `end_after_last_note_ms` (2 s) after the last note of the scale was graded, or `end_after_silence_ms`
   (10 s) without sound once playing has started. Silence before the first note never ends a run. The app leaving the foreground still
   ends it (and closes the Start screen's microphone).
3. **Microphone before Start.** The Start screen opens the microphone so that the player can see "hearing: D4" and be told "It's very
   quiet. Move the phone closer." (`quiet_warn_ms`, 2 s without sound). Nothing is graded, recorded or kept before Start: the engine
   is in free mode, notes it reports are discarded, and the replay ring (ADR 0013) is armed only when the run starts.
4. **Live colour.** During a note the glance view shows the current pitch against the note due (or the one after it, whichever is
   nearer), from the frame stream, with the grade thresholds (🟢 5 / 🟡 15 / else 🔴; a wrong note is 🔴), within one display frame of
   the note starting. When the note summary arrives (a fixed lag after the note, ADR 0004) the confirmed grade replaces it. The
   results are unchanged.
5. **Input level.** The engine reports no signal level (`intono_frame` has none), so the level bar and "hearing" come from the frame
   stream: lit while the engine hears a played note. A true microphone level would need a C API change (`intono.h`) or native shim
   code; not done here.

No change to `intono.h`, the DSP or the database schema.

## Status note 2026-11-29: start gate, restart detection, other-instrument hint (phone test findings, Kelechi)

Real cases: a teacher talked before playing and the screen went red; a YouTube Short looped and the second ascent was graded against the
expected descent; a play-along with a piano produced D#4, C#5, G#4 as "extra notes". Thresholds are in `grading.json`; the values were
given by Kelechi on 2026-11-29. The grading rules themselves (alignment, 🟢 5 / 🟡 15 / 🔴, the 60¢ label window) are unchanged.

1. **Start gate.** In scale mode nothing is coloured, graded or counted until the first expected note (the tonic) has been heard steadily:
   at least `start_gate_ms` (200 ms) within the label window. The frame stream opens the gate for the live colour; the first note summary
   that qualifies opens it for grading, and every note before it is ignored (speech, tuning, noise). Speech before the gate never starts
   the "10 s of silence ends the run" clock. If notes were heard but the gate never opened, the results say "I didn't hear the first note,
   G3": nothing is graded or saved. The octave and scale suggestions still work on such a run (they judge everything that was heard, and
   the switch regrades from the other scale's own gate).
2. **Restart detection.** After `restart_progress_notes` (3) played notes, the tonic followed by the next two expected notes, in order,
   each within the label window, is a restart: the run ends there and is graded up to it ("Run restarted. Graded up to the restart.").
   No scale of the library repeats its opening three notes inside itself (a test guards this).
3. **Other-instrument hint.** If more than `foreign_note_fraction` (30%) of the heard notes (at least `foreign_min_notes`, 4) are chromatic
   notes outside the scale's pitch classes, the results show "Hearing other instruments? Play along with headphones so the mic only hears
   your violin." and the run is not saved unless the player says so ("Save this run?", default No).
4. **Far notes.** A played note more than `far_note_semitones` (12) above the scale's top note or below its bottom note (F7, D#7) is
   ignored altogether: not an extra, not a heard note. Exactly an octave above or below still counts (the octave suggestion needs it).

No change to `intono.h`, the DSP or the database schema.
