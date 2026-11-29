import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intono_app/src/engine_api.dart';
import 'package:intono_app/src/scales/grader.dart';
import 'package:intono_app/src/scales/grading_config.dart';
import 'package:intono_app/src/scales/scale.dart';
import 'package:intono_app/src/scales/scale_run.dart';

// ScaleRun (ADR 0011 item 4): the state of one run as the scale screen sees it. Written before the implementation.

final lib = ScaleLibrary.fromJsonString(File('assets/scales/beginner.json').readAsStringSync());
final g = lib.byId('g_major_1oct')!;

Note n(int midi, double cents, double t0, {double ms = 400}) => Note(
    tStart: t0,
    tEnd: t0 + ms / 1000,
    midiNote: midi,
    meanCents: cents,
    stdCents: 2,
    vibratoRateHz: 0,
    vibratoWidthCents: 0,
    meanConfidence: 0.99,
    frameCount: (ms / 5.333).round());

void main() {
  test('before any note: no grade, not complete', () {
    final r = ScaleRun(g, const GradingConfig());
    expect(r.latestGrade, isNull);
    expect(r.complete, isFalse);
    expect(r.playedCount, 0);
  });

  test('the latest grade follows the last graded note', () {
    final r = ScaleRun(g, const GradingConfig());
    r.addNotes([n(55, 0, 0)]);
    expect(r.latestGrade, Grade.green);
    r.addNotes([n(57, 10, 0.5)]);
    expect(r.latestGrade, Grade.yellow);
    r.addNotes([n(59, -30, 1.0)]);
    expect(r.latestGrade, Grade.red);
  });

  test('a far stray note does not change the glance colour; a near wrong note turns it red at once', () {
    final r = ScaleRun(g, const GradingConfig())..addNotes([n(55, 0, 0), n(57, 0, 0.5)]);
    r.addNotes([n(76, 0, 0.8)]); // E5: a stray inside the range, not a slip
    expect(r.latestGrade, Grade.green);
    r.addNotes([n(59, 0, 1.2)]); // B3, the expected 3rd note
    expect(r.latestGrade, Grade.green);
    expect(r.result().extras.single.midiNote, 76);
    final slip = ScaleRun(g, const GradingConfig())..addNotes([n(55, 0, 0), n(57, 0, 0.5), n(60, 0, 1.0)]); // C4 for B3
    expect(slip.latestGrade, Grade.red);
  });

  test('complete once the final note of the scale is played; the result grades the whole run', () {
    final r = ScaleRun(g, const GradingConfig());
    for (var i = 0; i < g.notes.length; i++) {
      expect(r.complete, isFalse);
      r.addNotes([n(g.notes[i].midi, 0, i * 0.5)]);
    }
    expect(r.complete, isTrue);
    final res = r.result();
    expect(res.green, 15);
    expect(res.scorePercent, 100);
  });

  test('the top tonic alone does not complete an ascending-only attempt', () {
    final r = ScaleRun(g, const GradingConfig());
    for (var i = 0; i < g.ascendingCount; i++) {
      r.addNotes([n(g.notes[i].midi, 0, i * 0.5)]);
    }
    expect(r.complete, isFalse, reason: 'the scale ends on the low tonic after the descent');
  });

  group('start gate (Kelechi, 2026-11-29)', () {
    test('speech and noise before the first note: nothing is coloured, graded or counted', () {
      final r = ScaleRun(g, const GradingConfig());
      r.addNotes([n(70, 0, 0, ms: 300), n(62, 10, 0.5, ms: 400), n(58, 0, 1.0, ms: 250)]);
      expect(r.gateOpen, isFalse);
      expect(r.latestGrade, isNull);
      expect(r.playedCount, 0);
      expect(r.result().heard, 0);
      expect(r.result().notHeard, isTrue);
      expect(r.gateMissed, isTrue);
      expect(r.liveGrade(55, 0), isNull);
    });

    test('the gate opens on the first note of the scale; what came before it is ignored, what follows is graded', () {
      final r = ScaleRun(g, const GradingConfig());
      r.addNotes([n(70, 0, 0, ms: 300), n(58, 0, 0.5, ms: 300)]);
      expect(r.latestGrade, isNull);
      r.addNotes([n(55, 2, 2.0), n(57, 1, 2.5)]);
      expect(r.gateOpen, isTrue);
      expect(r.playedCount, 2);
      expect(r.latestGrade, Grade.green);
      expect(r.result().extras, isEmpty);
      expect(r.gateMissed, isFalse);
    });

    test('a first note shorter than 200 ms does not open the gate', () {
      final r = ScaleRun(g, const GradingConfig());
      r.addNotes([n(55, 0, 0, ms: 150)]);
      expect(r.gateOpen, isFalse);
      r.addNotes([n(55, 0, 1.0, ms: 220)]);
      expect(r.gateOpen, isTrue);
    });

    test('the frame stream opens the gate after 200 ms steady on the first note, before its summary', () {
      final r = ScaleRun(g, const GradingConfig());
      r.liveFrame(voiced: true, midi: 62, cents: 0, nowMs: 0); // speech
      r.liveFrame(voiced: true, midi: 55, cents: 10, nowMs: 100);
      r.liveFrame(voiced: true, midi: 55, cents: 10, nowMs: 250);
      expect(r.gateOpen, isFalse, reason: 'only 150 ms so far');
      r.liveFrame(voiced: false, midi: 0, cents: 0, nowMs: 300); // a gap resets it
      r.liveFrame(voiced: true, midi: 55, cents: -20, nowMs: 400);
      r.liveFrame(voiced: true, midi: 55, cents: -20, nowMs: 550);
      expect(r.gateOpen, isFalse);
      r.liveFrame(voiced: true, midi: 55, cents: -20, nowMs: 600);
      expect(r.gateOpen, isTrue);
      expect(r.liveGrade(55, 2), Grade.green);
    });
  });

  group('restart detection (Kelechi, 2026-11-29)', () {
    test('the scale played again from the tonic ends the run there: graded up to the restart', () {
      final r = ScaleRun(g, const GradingConfig());
      for (var i = 0; i < 8; i++) {
        r.addNotes([n(g.notes[i].midi, 0, i * 0.5)]);
      }
      expect(r.restarted, isFalse);
      r.addNotes([n(55, 0, 10.0), n(57, 0, 10.5)]);
      expect(r.restarted, isFalse, reason: 'two notes are not yet clearly a restart');
      r.addNotes([n(59, 0, 11.0)]);
      expect(r.restarted, isTrue);
      final res = r.result();
      expect(res.notes.where((x) => x.played != null).length, 8, reason: 'only the first ascent is graded, not the second against the descent');
      expect(res.green, 8);
      expect(res.missed, 7);
      r.addNotes([n(60, 0, 11.5)]); // anything after the restart is not part of this run
      expect(r.result().notes.where((x) => x.played != null).length, 8);
    });

    test('a scale played once through never counts as a restart', () {
      final r = ScaleRun(g, const GradingConfig());
      for (var i = 0; i < g.notes.length; i++) {
        r.addNotes([n(g.notes[i].midi, 0, i * 0.5)]);
      }
      expect(r.restarted, isFalse);
      expect(r.complete, isTrue);
    });

    test('a run that loops after completing is graded as the first pass', () {
      final r = ScaleRun(g, const GradingConfig());
      for (var i = 0; i < g.notes.length; i++) {
        r.addNotes([n(g.notes[i].midi, 0, i * 0.5)]);
      }
      r.addNotes([n(55, 0, 20.0), n(57, 0, 20.5), n(59, 0, 21.0)]);
      expect(r.restarted, isTrue);
      expect(r.result().scorePercent, 100);
    });
  });
}
