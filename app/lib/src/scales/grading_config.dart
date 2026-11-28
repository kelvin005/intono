import 'dart:convert';

/// Scale grading thresholds (ADR 0011). In v1 they come from a file bundled with the app (assets/config/grading.json; no remote config,
/// ADR 0012). The defaults here are the same values, so a missing or older file still grades the same way.
class GradingConfig {
  const GradingConfig({this.greenCents = 5, this.yellowCents = 15, this.minNoteMs = 80, this.mergeGapMs = 120, this.mergeMaxCentsDiff = 25, this.neighbourCents = 40, this.labelWindowCents = 60, this.minHeardFraction = 0.25, this.badRunFraction = 0.5, this.suggestMatchFraction = 0.6, this.suggestMinGain = 0.3, this.countInSeconds = 0, this.endAfterLastNoteMs = 2000, this.endAfterSilenceMs = 10000, this.quietWarnMs = 2000, this.startGateMs = 200, this.restartProgressNotes = 3, this.foreignFraction = 0.3, this.foreignMinNotes = 4, this.farNoteSemitones = 12});

  /// |cents| at or below this: 🟢.
  final double greenCents;

  /// |cents| at or below this (and above [greenCents]): 🟡. Beyond: 🔴.
  final double yellowCents;

  /// Notes shorter than this are not graded. 80 ms (Kelechi, 2026-11-27; the architecture doc's 150 ms marked fast semiquavers missed),
  /// just above the ADR 0004 glitch rule's 12 frames (64 ms).
  final double minNoteMs;

  /// Consecutive notes of the same pitch with a gap up to this are one note split in two (merged before grading).
  final double mergeGapMs;

  /// ... and with mean pitches within this many cents of each other (pieces of one note have nearly the same pitch).
  final double mergeMaxCentsDiff;

  /// ADR 0018 note: a note labelled as the expected note but more than this many cents from it also shows the nearest semitone
  /// ("sounds closer to B"; Kelechi, 2026-11-28).
  final double neighbourCents;

  /// A played note further than this from its expected note is a wrong note (named, never given cents; the expected note counts as
  /// missed). It is the engine's own label window (ADR 0018, `kScaleLabelWindow`), so a note inside it really is the expected note.
  final double labelWindowCents;

  /// A run in which fewer than this share of the expected notes was heard (played or wrong) is not graded: no grade, no save, no tips,
  /// no heatmap update ("I didn't hear you play").
  final double minHeardFraction;

  /// A run with more than this share of missed or wrong notes is shown but not saved unless the player says so ("Save this run?").
  final double badRunFraction;

  /// A suggestion to switch octave or scale needs this share of the played notes to match the other scale within the label window ...
  final double suggestMatchFraction;

  /// ... and the other scale must match this much more of them than the chosen one does.
  final double suggestMinGain;

  /// The 3-2-1 count-in before a run, in seconds; 0: none. The Start screen lets the player switch it off.
  final int countInSeconds;

  /// A run ends this long after the last note of the scale was graded ...
  final int endAfterLastNoteMs;

  /// ... or after this long without sound once playing has started (or on Stop).
  final int endAfterSilenceMs;

  /// Before Start: no sound for this long shows "It's very quiet. Move the phone closer."
  final int quietWarnMs;

  /// Start gate (Kelechi, 2026-11-29): nothing is coloured or graded until the first note of the scale has been heard steadily for this
  /// long within the label window. Everything before it (speech, tuning, noise) is ignored.
  final int startGateMs;

  /// Restart detection: the scale has "progressed" once this many notes were played before the player starts again from the tonic
  /// (the tonic and the next two expected notes, in order); the run then ends at the restart.
  final int restartProgressNotes;

  /// Non-scale-note hint: more than this share of the heard notes outside the scale's pitch classes (and within [farNoteSemitones] of its
  /// range) shows "Hearing other instruments?" and the run is not saved by default; needs at least [foreignMinNotes] heard notes.
  final double foreignFraction;
  final int foreignMinNotes;

  /// A played note further than this many semitones above the scale's top note or below its bottom note (F7, D#7: a whistle, a
  /// speaker, an instrument) is ignored altogether: it is neither an extra nor a heard note.
  final int farNoteSemitones;

  static const supportedFormat = 1;

  /// The thresholds as grading.json spells them (the debug export of a run records the settings it was graded with).
  Map<String, Object> toJson() => {
        'format': supportedFormat,
        'grade_green_cents': greenCents,
        'grade_yellow_cents': yellowCents,
        'min_note_ms': minNoteMs,
        'merge_gap_ms': mergeGapMs,
        'merge_max_cents_diff': mergeMaxCentsDiff,
        'neighbour_cents': neighbourCents,
        'label_window_cents': labelWindowCents,
        'min_heard_fraction': minHeardFraction,
        'bad_run_fraction': badRunFraction,
        'suggest_match_fraction': suggestMatchFraction,
        'suggest_min_gain': suggestMinGain,
        'count_in_seconds': countInSeconds,
        'end_after_last_note_ms': endAfterLastNoteMs,
        'end_after_silence_ms': endAfterSilenceMs,
        'quiet_warn_ms': quietWarnMs,
        'start_gate_ms': startGateMs,
        'restart_progress_notes': restartProgressNotes,
        'foreign_note_fraction': foreignFraction,
        'foreign_min_notes': foreignMinNotes,
        'far_note_semitones': farNoteSemitones,
      };

  factory GradingConfig.fromJsonString(String text) {
    final j = jsonDecode(text) as Map<String, dynamic>;
    if (j['format'] != supportedFormat) throw FormatException('unsupported grading config format ${j['format']}');
    const d = GradingConfig();
    double v(String k, double dflt) => (j[k] as num?)?.toDouble() ?? dflt;
    final c = GradingConfig(
      greenCents: v('grade_green_cents', d.greenCents),
      yellowCents: v('grade_yellow_cents', d.yellowCents),
      minNoteMs: v('min_note_ms', d.minNoteMs),
      mergeGapMs: v('merge_gap_ms', d.mergeGapMs),
      mergeMaxCentsDiff: v('merge_max_cents_diff', d.mergeMaxCentsDiff),
      neighbourCents: v('neighbour_cents', d.neighbourCents),
      labelWindowCents: v('label_window_cents', d.labelWindowCents),
      minHeardFraction: v('min_heard_fraction', d.minHeardFraction),
      badRunFraction: v('bad_run_fraction', d.badRunFraction),
      suggestMatchFraction: v('suggest_match_fraction', d.suggestMatchFraction),
      suggestMinGain: v('suggest_min_gain', d.suggestMinGain),
      countInSeconds: (j['count_in_seconds'] as num?)?.toInt() ?? d.countInSeconds,
      endAfterLastNoteMs: (j['end_after_last_note_ms'] as num?)?.toInt() ?? d.endAfterLastNoteMs,
      endAfterSilenceMs: (j['end_after_silence_ms'] as num?)?.toInt() ?? d.endAfterSilenceMs,
      quietWarnMs: (j['quiet_warn_ms'] as num?)?.toInt() ?? d.quietWarnMs,
      startGateMs: (j['start_gate_ms'] as num?)?.toInt() ?? d.startGateMs,
      restartProgressNotes: (j['restart_progress_notes'] as num?)?.toInt() ?? d.restartProgressNotes,
      foreignFraction: v('foreign_note_fraction', d.foreignFraction),
      foreignMinNotes: (j['foreign_min_notes'] as num?)?.toInt() ?? d.foreignMinNotes,
      farNoteSemitones: (j['far_note_semitones'] as num?)?.toInt() ?? d.farNoteSemitones,
    );
    if (!(c.greenCents > 0 && c.yellowCents >= c.greenCents && c.minNoteMs >= 0 && c.mergeGapMs >= 0 && c.mergeMaxCentsDiff >= 0 && c.neighbourCents >= c.yellowCents &&
        c.labelWindowCents >= c.neighbourCents && c.minHeardFraction > 0 && c.minHeardFraction <= 1 && c.badRunFraction > 0 && c.badRunFraction < 1 &&
        c.suggestMatchFraction > 0 && c.suggestMatchFraction <= 1 && c.suggestMinGain > 0 && c.suggestMinGain <= 1 &&
        c.countInSeconds >= 0 && c.endAfterLastNoteMs >= 0 && c.endAfterSilenceMs > 0 && c.quietWarnMs > 0 &&
        c.startGateMs >= 0 && c.restartProgressNotes >= 1 && c.foreignFraction > 0 && c.foreignFraction < 1 && c.foreignMinNotes >= 1 && c.farNoteSemitones >= 0)) {
      throw FormatException('inconsistent grading thresholds: $text');
    }
    return c;
  }
}

/// Where the thresholds come from: one interface, so a different source can replace the bundled file without touching the grader.
abstract class GradingConfigSource {
  Future<GradingConfig> load();
}
