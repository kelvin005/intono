import '../engine_api.dart';
import 'grader.dart';
import 'grading_config.dart';
import 'scale.dart';

/// One run of a scale as the scale screen sees it (ADR 0011 item 4): the notes played so far, the grade of the latest one for the
/// glance view, whether the scale is finished, and the result. The whole run is re-graded on every batch (a scale is at most 43 notes).
class ScaleRun {
  ScaleRun(this.scale, this.config);

  final ScaleDef scale;
  final GradingConfig config;
  final List<Note> _all = []; // every note the engine reported since Start, speech and noise included
  List<Note> _played = const []; // the notes of the run: from the start gate to the restart (if any)
  ScaleResult? _graded;
  double? _gateTime; // start of the note that opened the gate (from the note summaries)
  double? _restartTime; // start of the note that began the scale again
  bool _liveGate = false; // the frame stream has heard the first note steadily
  int? _gateSinceMs;

  int get playedCount => _played.length;

  /// Every note the engine reported since Start, speech and noise included (the debug export of a run).
  List<Note> get rawNotes => List.unmodifiable(_all);

  /// Start of the note that opened the start gate, and of the note that began the scale again; null if there was none.
  double? get gateTime => _gateTime;
  double? get restartTime => _restartTime;

  /// Start gate (Kelechi, 2026-11-29): nothing is coloured or graded until the first note of the scale has been heard steadily
  /// ([GradingConfig.startGateMs]) within the label window. True once it has been, by the frame stream or by a note summary.
  bool get gateOpen => _liveGate || _gateTime != null;

  /// Notes were heard but none was the first note of the scale, steady: the run never began ("I didn't hear the first note").
  bool get gateMissed => _gateTime == null && usableNotes(_all, config).isNotEmpty;

  /// The player started the scale again from the tonic after progressing: the run ends there and is graded up to the restart.
  bool get restarted => _restartTime != null;

  void addNotes(Iterable<Note> notes) {
    _all.addAll(notes);
    final cut = _cut(scale);
    _gateTime = cut.gate;
    _restartTime = cut.restart;
    _played = cut.notes;
    _graded = cut.gate == null ? null : gradeScale(scale, _played, config);
  }

  /// The notes of a run of [s]: from the start gate (the first note of [s], steady) to the restart (the scale begun again), if any.
  ({double? gate, double? restart, List<Note> notes}) _cut(ScaleDef s) {
    final gate = findStartGate(s, _all, config);
    if (gate == null) return (gate: null, restart: null, notes: const <Note>[]);
    final fromGate = [for (final n in _all) if (n.tStart >= gate - 1e-9) n];
    final restart = findRestart(s, fromGate, config);
    final notes = restart == null ? fromGate : [for (final n in fromGate) if (n.tStart < restart - 1e-9) n];
    return (gate: gate, restart: restart, notes: notes);
  }

  /// The frame stream (from the meter): a note steady on the first note of the scale for [GradingConfig.startGateMs] opens the gate before
  /// its summary arrives (a summary comes a note late), so the glance view can start colouring. [nowMs] is any monotonic clock.
  void liveFrame({required bool voiced, required int midi, required double cents, required int nowMs}) {
    if (_liveGate) return;
    final first = scale.notes.first.midi;
    if (voiced && ((midi - first) * 100.0 + cents).abs() <= config.labelWindowCents) {
      _gateSinceMs ??= nowMs;
      if (nowMs - _gateSinceMs! >= config.startGateMs) _liveGate = true;
    } else {
      _gateSinceMs = null;
    }
  }

  /// The grade of the most recently played note that took a place in the scale; null before the first. A far stray note (an extra)
  /// does not change it; a wrong note (it took the place of the note due) shows red at once.
  Grade? get latestGrade {
    final r = _graded;
    if (r == null) return null;
    GradedNote? latest;
    for (final g in r.notes) {
      if (g.heard != null && (latest == null || g.heard!.tStart > latest.heard!.tStart)) latest = g;
    }
    if (latest == null) return null;
    return latest.isWrong ? Grade.red : latest.grade;
  }

  /// A confident suggestion to regrade this run at another octave or as another scale, or null (see [suggestScale]).
  /// While the chosen scale's first note was never heard steadily (the start gate stayed closed), the run is judged on everything that
  /// was heard: a player on another octave or scale can still be offered the switch.
  ScaleSuggestion? suggestion(ScaleLibrary library) => suggestScale(scale, _gateTime == null ? _all : _played, library, config);

  /// The same notes graded against [other] (a suggestion's scale): from that scale's own start gate to its restart.
  ScaleResult regrade(ScaleDef other) => gradeScale(other, _cut(other).notes, config);

  /// The position in the scale of the note due next: after the last one that took a place (played or wrong); 0 before the first.
  int get dueIndex {
    final r = _graded;
    var last = -1;
    if (r != null) {
      for (final g in r.notes) {
        if (g.heard != null) last = g.index;
      }
    }
    return last + 1 >= scale.notes.length ? scale.notes.length - 1 : last + 1;
  }

  /// The live grade of a pitch sounding now ([midi] and [cents] from a frame): against the note due, or the one after it (a new note
  /// can start before the previous summary has arrived), whichever is nearer, with the same thresholds as the grades. Far from both:
  /// 🔴 (a wrong note).
  Grade? liveGrade(int midi, double cents) {
    if (!gateOpen) return null; // before the first note of the scale is heard steadily nothing is coloured
    final due = dueIndex;
    var best = double.infinity;
    for (final i in [due, due + 1]) {
      if (i >= scale.notes.length) continue;
      final c = ((midi - scale.notes[i].midi) * 100.0 + cents).abs();
      if (c < best) best = c;
    }
    return best <= config.greenCents ? Grade.green : (best <= config.yellowCents ? Grade.yellow : Grade.red);
  }

  /// True once the last note of the scale (the low tonic after the descent) has been played.
  bool get complete => _graded != null && _graded!.notes.last.heard != null;

  ScaleResult result() => _graded ?? gradeScale(scale, const [], config);
}
