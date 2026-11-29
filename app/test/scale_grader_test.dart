import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intono_app/src/engine_api.dart';
import 'package:intono_app/src/scales/grader.dart';
import 'package:intono_app/src/scales/grading_config.dart';
import 'package:intono_app/src/scales/scale.dart';

// The scale grader (ADR 0011 item 2), written before the implementation. Synthetic note sequences, the way intono_read_notes reports them.

final lib = ScaleLibrary.fromJsonString(File('assets/scales/beginner.json').readAsStringSync());
final gMajor = lib.byId('g_major_1oct')!; // G3 A3 B3 C4 D4 E4 F#4 G4 F#4 E4 D4 C4 B3 A3 G3
const cfg = GradingConfig(); // the v1 defaults: 5 / 15 cents, 80 ms, merge gap 120 ms within 25 cents

Note note(int midi, double cents, double t0, {double ms = 400, int? frames}) => Note(
      tStart: t0,
      tEnd: t0 + ms / 1000,
      midiNote: midi,
      meanCents: cents,
      stdCents: 2,
      vibratoRateHz: 0,
      vibratoWidthCents: 0,
      meanConfidence: 0.99,
      frameCount: frames ?? (ms / 5.333).round(),
    );

/// The scale played with the given cents per note (default 0), 0.5 s apart.
List<Note> play(ScaleDef s, {Map<int, double> cents = const {}}) =>
    [for (var i = 0; i < s.notes.length; i++) note(s.notes[i].midi, cents[i] ?? 0, i * 0.5)];

void main() {
  test('a scale played in tune: every note green, 100 %', () {
    final r = gradeScale(gMajor, play(gMajor), cfg);
    expect(r.notes.length, 15);
    expect(r.green, 15);
    expect(r.scorePercent, 100);
    expect(r.extras, isEmpty);
    expect(r.notes.every((g) => g.played != null && g.cents == 0), isTrue);
  });

  test('grade boundaries are inclusive: ±5 green, ±15 yellow, beyond red', () {
    final r = gradeScale(gMajor, play(gMajor, cents: {0: 5.0, 1: 5.1, 2: 15.0, 3: 15.1, 4: -5.0, 5: -15.0, 6: -15.1}), cfg);
    expect([for (final g in r.notes.take(7)) g.grade],
        [Grade.green, Grade.yellow, Grade.yellow, Grade.red, Grade.green, Grade.yellow, Grade.red]);
  });

  test('score = (green + 0.5 yellow) / expected, with the counts', () {
    final cents = <int, double>{for (var i = 10; i < 14; i++) i: 10.0, 14: 30.0}; // 10 green, 4 yellow, 1 red
    final r = gradeScale(gMajor, play(gMajor, cents: cents), cfg);
    expect((r.green, r.yellow, r.red, r.missed), (10, 4, 1, 0));
    expect(r.scorePercent, closeTo(80.0, 1e-9)); // (10 + 2) / 15
  });

  test('a missed note is missed and does not shift the later grades', () {
    final played = play(gMajor, cents: {5: 12.0})..removeAt(3); // C4 not played; E4 (index 5) yellow
    final r = gradeScale(gMajor, played, cfg);
    expect(r.notes[3].grade, Grade.missed);
    expect(r.notes[3].played, isNull);
    expect(r.notes[5].grade, Grade.yellow);
    expect((r.green, r.yellow, r.red, r.missed), (13, 1, 0, 1));
    expect(r.scorePercent, closeTo(100 * 13.5 / 15, 1e-9));
  });

  test('an extra note is reported as extra, the scale still aligns', () {
    final played = play(gMajor)..insert(5, note(73, 3, 2.25)); // a stray C#5 between D4 and E4
    final r = gradeScale(gMajor, played, cfg);
    expect(r.green, 15);
    expect(r.extras.map((n) => n.midiNote), [73]);
  });

  test('a wrong note takes its slot, named, with no cents: the expected note is missed', () {
    final played = play(gMajor);
    played[6] = note(65, 0, 3.0); // F natural instead of F#4
    final r = gradeScale(gMajor, played, cfg);
    expect(r.notes[6].grade, Grade.missed);
    expect(r.notes[6].isWrong, isTrue);
    expect(r.notes[6].wrongName, 'F4');
    expect(r.notes[6].cents, isNull);
    expect((r.green, r.missed, r.wrong), (14, 1, 1));
    expect(r.extras, isEmpty);
  });

  test('an octave error is a wrong note in its slot, not a shift', () {
    final played = play(gMajor);
    played[1] = note(69, 1, 0.5); // A4 reported for A3
    final r = gradeScale(gMajor, played, cfg);
    expect(r.notes[1].grade, Grade.missed);
    expect(r.notes[1].wrongName, 'A4');
    expect(r.notes[1].cents, isNull); // never "+1201¢"
    expect(r.green, 14);
  });

  test('a repeated note is one extra', () {
    // G4 (index 7) ends at 3.9 s; the same G4 again 200 ms later (a separate bow); everything after it moves 0.6 s.
    final base = play(gMajor);
    final played = [...base.take(8), note(67, 2, 4.1), for (final n in base.skip(8)) note(n.midiNote, n.meanCents, n.tStart + 0.6)];
    final r = gradeScale(gMajor, played, cfg);
    expect(r.green, 15);
    expect(r.extras.length, 1);
    expect(r.extras.single.midiNote, 67);
  });

  test('a very sharp note read as its upper neighbour is not merged into that neighbour', () {
    final played = play(gMajor);
    played[6] = note(67, -40, 3.0); // F#4 +60, named G4 -40 by the engine; the G4 that follows starts 100 ms after it ends
    final r = gradeScale(gMajor, played, cfg);
    expect(r.notes[6].played, isNotNull);
    expect(r.notes[7].grade, Grade.green);
    expect(r.extras, isEmpty);
  });

  test('a same-pitch split is merged first (frame-weighted cents), so it is neither extra nor too short', () {
    final played = play(gMajor);
    final b = played[2];
    played
      ..removeAt(2)
      ..insertAll(2, [note(59, 4, b.tStart, ms: 100, frames: 20), note(59, -2, b.tStart + 0.11, ms: 100, frames: 10)]);
    final r = gradeScale(gMajor, played, cfg);
    expect(r.extras, isEmpty);
    expect(r.notes[2].grade, Grade.green);
    expect(r.notes[2].cents, closeTo((4 * 20 + -2 * 10) / 30, 1e-9));
    expect(r.notes[2].played!.tEnd, closeTo(b.tStart + 0.21, 1e-9));
  });

  test('pieces of the same pitch further apart than the merge gap stay separate', () {
    // B3 (index 2) ends at 1.4 s; a second B3 starts 200 ms later; everything after it moves 0.6 s.
    final base = play(gMajor);
    final played = [
      ...base.take(3),
      note(59, 0, 1.6),
      for (final n in base.skip(3)) note(n.midiNote, n.meanCents, n.tStart + 0.6),
    ];
    final r = gradeScale(gMajor, played, cfg);
    expect(r.extras.length, 1);
    expect(r.extras.single.midiNote, 59);
    expect(r.green, 15);
  });

  test('notes shorter than min_note_ms (80) are not graded: a 60 ms glitch is ignored, a 70 ms scale note is missed', () {
    final base = play(gMajor);
    final glitchy = [...base]..insert(4, note(80, 0, 1.92, ms: 60)); // a 60 ms glitch between C4 and D4
    final r1 = gradeScale(gMajor, glitchy, cfg);
    expect(r1.extras, isEmpty);
    expect(r1.green, 15);
    final withShort = [...base]..[9] = note(base[9].midiNote, 0, base[9].tStart, ms: 70); // E4 descending, 70 ms
    final r2 = gradeScale(gMajor, withShort, cfg);
    expect(r2.notes[9].grade, Grade.missed);
    expect(r2.missed, 1);
    expect(r2.extras, isEmpty);
  });

  test('a fast scale in 120 ms semiquavers is graded, not missed (min_note_ms 80, Kelechi 2026-11-27)', () {
    final s = gMajor;
    final fast = [for (var i = 0; i < s.notes.length; i++) note(s.notes[i].midi, i == 4 ? 8 : 0, i * 0.125, ms: 120)];
    final r = gradeScale(s, fast, cfg);
    expect(r.missed, 0);
    expect(r.extras, isEmpty);
    expect((r.green, r.yellow), (14, 1));
    expect(r.notes.every((g) => g.played != null), isTrue);
  });

  test('cents to the expected note when the engine named the neighbour', () {
    final played = play(gMajor);
    played[6] = note(67, -40, 3.0); // engine: G4 -40, i.e. F#4 +60
    final r = gradeScale(gMajor, played, cfg);
    expect(r.notes[6].cents, closeTo(60, 1e-9));
    expect(r.notes[6].grade, Grade.red);
  });

  test('nothing played: every note missed, 0 %', () {
    final r = gradeScale(gMajor, const [], cfg);
    expect(r.missed, 15);
    expect(r.scorePercent, 0);
  });

  test('the thresholds come from the bundled config, and changing them changes the grades', () {
    final bundled = GradingConfig.fromJsonString(File('assets/config/grading.json').readAsStringSync());
    expect((bundled.greenCents, bundled.yellowCents, bundled.minNoteMs, bundled.mergeGapMs, bundled.mergeMaxCentsDiff), (5.0, 15.0, 80.0, 120.0, 25.0));
    final strict = const GradingConfig(greenCents: 3, yellowCents: 8);
    final r = gradeScale(gMajor, play(gMajor, cents: {0: 4, 1: 9}), strict);
    expect([r.notes[0].grade, r.notes[1].grade], [Grade.yellow, Grade.red]);
  });

  test('a two-octave scale with a few errors', () {
    final s = lib.byId('a_melodic_minor_2oct')!; // descending is natural: G and F naturals on the way down
    final played = play(s, cents: {3: -8, 20: 16})..removeAt(10);
    final r = gradeScale(s, played, cfg);
    expect(r.notes.length, 29);
    expect((r.green, r.yellow, r.red, r.missed), (26, 1, 1, 1));
  });

  test('a partial run aligns to the start of the scale (the tonic appears twice: opening and closing)', () {
    for (var k = 1; k < gMajor.notes.length; k++) {
      final r = gradeScale(gMajor, play(gMajor).sublist(0, k), cfg);
      expect([for (final g in r.notes) if (g.played != null) g.index], List.generate(k, (i) => i), reason: 'first $k notes');
    }
  });

  test('a run in progress does not jump ahead: a far stray note is an extra, a near wrong note takes the next slot', () {
    final base = play(gMajor).sublist(0, 2); // G3 A3
    final far = gradeScale(gMajor, [...base, note(76, 0, 0.8)], cfg); // E5 (inside the range, not an octave beyond it), nowhere near B3
    expect(far.extras.single.midiNote, 76);
    expect([for (final g in far.notes) if (g.played != null) g.index], [0, 1]);
    final farThenB = gradeScale(gMajor, [...base, note(76, 0, 0.8), note(59, 0, 1.2)], cfg);
    expect(farThenB.notes[2].grade, Grade.green, reason: 'B3 is the 3rd note, not the descending B3');
    expect(farThenB.extras.single.midiNote, 76);
    final near = gradeScale(gMajor, [...base, note(60, 0, 1.0)], cfg); // C4 where B3 is due: a slip
    expect(near.notes[2].isWrong, isTrue);
    expect(near.notes[2].wrongName, 'C4');
    expect(near.notes[2].cents, isNull);
    expect(near.extras, isEmpty);
  });

  // ADR 0018 note: a note labelled as the expected note but far from it (more than neighbourCents, 40 by default) also shows the nearest
  // semitone. Written before the implementation.
  group('neighbour hint (ADR 0018 note)', () {
    GradedNote graded(double cents) => gradeScale(gMajor, play(gMajor, cents: {3: cents}), cfg).notes[3]; // C4, midi 60

    test('the default threshold is 40 cents; grading.json can change it', () {
      expect(const GradingConfig().neighbourCents, 40);
      expect(GradingConfig.fromJsonString('{"format":1,"neighbour_cents":30}').neighbourCents, 30);
      expect(GradingConfig.fromJsonString('{"format":1}').neighbourCents, 40);
      expect(() => GradingConfig.fromJsonString('{"format":1,"neighbour_cents":10}'), throwsFormatException); // below the yellow threshold
      expect(File('assets/config/grading.json').readAsStringSync(), contains('"neighbour_cents": 40'));
      expect(GradingConfig.fromJsonString(File('assets/config/grading.json').readAsStringSync()).neighbourCents, 40);
    });

    test('flat beyond 50 cents: sounds closer to the semitone below', () {
      final h = neighbourHint(graded(-55), cfg)!;
      expect((h.midi, h.closer, h.name), (59, true, 'B'));
      expect(graded(-55).grade, Grade.red);
    });

    test('sharp beyond 50 cents: sounds closer to the semitone above', () {
      final h = neighbourHint(graded(58), cfg)!;
      expect((h.midi, h.closer, h.name), (61, true, 'C#'));
    });

    test('between 40 and 50 cents the expected note is still nearest: "almost" the neighbour', () {
      final h = neighbourHint(graded(-45), cfg)!;
      expect((h.midi, h.closer), (59, false));
      expect(neighbourHint(graded(41), cfg)!.midi, 61);
    });

    test('40 cents or less, missed notes and in-tune notes have no hint', () {
      expect(neighbourHint(graded(-40), cfg), isNull);
      expect(neighbourHint(graded(40), cfg), isNull);
      expect(neighbourHint(graded(0), cfg), isNull);
      final missed = gradeScale(gMajor, play(gMajor)..removeAt(3), cfg).notes[3];
      expect(missed.grade, Grade.missed);
      expect(neighbourHint(missed, cfg), isNull);
    });

    test('the threshold comes from the config', () {
      const tight = GradingConfig(neighbourCents: 25);
      final g = gradeScale(gMajor, play(gMajor, cents: {3: -30.0}), tight).notes[3];
      expect(neighbourHint(g, tight)!.midi, 59);
      expect(neighbourHint(g, cfg), isNull);
    });
  });

  group('wrong notes: never graded as the expected note (Kelechi phone test, 2026-11-28)', () {
    // The engine reports the nearest semitone of the played pitch plus the cents from it; a reading "+1029¢ from G3" is a note ten
    // semitones up with 29 cents, not a very sharp G3.
    Note reading(int expectedMidi, double cents, double t0) {
      final st = (cents / 100).round();
      return note(expectedMidi + st, cents - 100.0 * st, t0);
    }

    test('a note further than the label window (60 cents) is wrong: named, no cents, the expected note is missed', () {
      final r = gradeScale(gMajor, [note(64, 0, 0), ...[for (var i = 1; i < 5; i++) note(gMajor.notes[i].midi, 0, i * 0.6)]], cfg); // E4 where G3 was due
      final first = r.notes.first;
      expect(first.isWrong, isTrue);
      expect(first.wrongName, 'E4');
      expect(first.grade, Grade.missed);
      expect(first.played, isNull);
      expect(first.cents, isNull);
      expect(r.wrong, 1);
      expect(r.missed, 11); // the wrong note and the ten unplayed notes
      expect((r.green, r.yellow, r.red), (4, 0, 0));
    });

    test('inside the label window it is the expected note, graded by its cents: 55 cents flat is 🔴 at -55', () {
      final r = gradeScale(gMajor, [note(55, -55, 0), note(57, 0, 0.6), note(59, 0, 1.2), note(60, 0, 1.8)], cfg);
      expect(r.notes.first.isWrong, isFalse);
      expect(r.notes.first.cents, closeTo(-55, 1e-9));
      expect(r.notes.first.grade, Grade.red);
      expect(r.wrong, 0);
    });

    test('exactly 60 cents is still the expected note; 61 is a wrong note', () {
      final at60 = gradeScale(gMajor, [note(55, 60, 0), note(57, 0, 0.6), note(59, 0, 1.2), note(60, 0, 1.8)], cfg);
      expect(at60.notes.first.isWrong, isFalse);
      final at61 = gradeScale(gMajor, [note(55, 61, 0), note(57, 0, 0.6), note(59, 0, 1.2), note(60, 0, 1.8)], cfg);
      expect(at61.notes.first.isWrong, isTrue);
    });

    test("phone test 1 replayed: no note carries more than 60 cents, wrong notes are named, the run is a bad run", () {
      // G major, 1 octave; the readings of Kelechi's slow-video run (cents from the expected note).
      const readings = [1029.0, 511.0, 287.0, 262.0, 18.0, 119.0, 35.0, -507.0, -50.0, 264.0, -17.0];
      final played = [for (var i = 0; i < readings.length; i++) reading(gMajor.notes[i].midi, readings[i], i * 0.6)];
      final r = gradeScale(gMajor, played, cfg);
      for (final g in r.notes) {
        if (g.cents != null) expect(g.cents!.abs(), lessThanOrEqualTo(60), reason: 'note ${g.index}');
        expect(g.grade == Grade.missed || g.played != null, isTrue);
      }
      expect(r.wrong, greaterThanOrEqualTo(4));
      expect(r.notes.where((g) => g.isWrong).every((g) => g.wrongName!.isNotEmpty), isTrue);
      expect(r.notes.first.isWrong, isTrue);
      expect(r.notes.first.wrongName, 'F4'); // 55 + 10 semitones, 29 cents
      expect(r.badRun, isTrue); // more than half of the 15 notes missed or wrong
      expect(r.notHeard, isFalse);
    });

    test('heard: fewer than 25 % of the expected notes is not heard (15 notes: 3 is not enough, 4 is)', () {
      List<Note> first(int k) => [for (var i = 0; i < k; i++) note(gMajor.notes[i].midi, 0, i * 0.6)];
      expect(gradeScale(gMajor, const [], cfg).notHeard, isTrue);
      expect(gradeScale(gMajor, first(3), cfg).notHeard, isTrue);
      expect(gradeScale(gMajor, first(4), cfg).notHeard, isFalse);
    });

    test('a wrong note counts as heard (something was played), not as silence', () {
      final r = gradeScale(gMajor, [for (var i = 0; i < 4; i++) note(73, 0, i * 0.6)], cfg); // C#5 four times
      expect(r.heard, 4);
      expect(r.notHeard, isFalse);
    });

    test('bad run: more than half of the expected notes missed or wrong (15 notes: 8 is, 7 is not)', () {
      List<Note> first(int k) => [for (var i = 0; i < k; i++) note(gMajor.notes[i].midi, 0, i * 0.6)];
      expect(gradeScale(gMajor, first(7), cfg).badRun, isTrue); // 8 missed
      expect(gradeScale(gMajor, first(8), cfg).badRun, isFalse); // 7 missed
    });
  });

  group('octave and scale suggestions (Kelechi phone test, 2026-11-28)', () {
    List<Note> playShifted(ScaleDef s, int semitones) => [for (var i = 0; i < s.notes.length; i++) note(s.notes[i].midi + semitones, 0, i * 0.6)];

    test('a scale played an octave higher suggests +12, and regrading at that octave grades every note', () {
      final played = playShifted(gMajor, 12);
      final s = suggestScale(gMajor, played, lib, cfg);
      expect(s, isNotNull);
      expect(s!.kind, SuggestionKind.octave);
      expect(s.semitones, 12);
      expect(s.message, 'You seem to be playing an octave higher. Switch?');
      final r = gradeScale(s.scale, played, cfg);
      expect(r.green, 15);
      expect(r.scorePercent, 100);
      expect(s.scale.octaveShift, 12);
      expect(s.scale.notes.first.name, 'G4');
    });

    test('an octave lower suggests -12', () {
      final s = suggestScale(gMajor, playShifted(gMajor, -12), lib, cfg);
      expect(s!.kind, SuggestionKind.octave);
      expect(s.semitones, -12);
      expect(s.message, 'You seem to be playing an octave lower. Switch?');
    });

    test('a scale played in tune, or with a few errors, suggests nothing', () {
      expect(suggestScale(gMajor, play(gMajor), lib, cfg), isNull);
      expect(suggestScale(gMajor, play(gMajor, cents: {2: 30, 5: -25}), lib, cfg), isNull);
    });

    test('another scale played (D major while G major is selected) suggests that scale', () {
      final d = lib.byId('d_major_1oct')!;
      final s = suggestScale(gMajor, play(d), lib, cfg);
      expect(s, isNotNull);
      expect(s!.kind, SuggestionKind.scale);
      expect(s.scale.id, 'd_major_1oct');
      expect(s.message, 'This sounds like D major, 1 octave. Switch?');
    });

    test('noise that fits nothing, or too few notes, suggests nothing', () {
      expect(suggestScale(gMajor, [for (var i = 0; i < 10; i++) note(73, 0, i * 0.6)], lib, cfg), isNull);
      expect(suggestScale(gMajor, playShifted(gMajor, 12).take(3).toList(), lib, cfg), isNull);
    });

    test('the suggestion thresholds are in grading.json', () {
      final bundled = GradingConfig.fromJsonString(File('assets/config/grading.json').readAsStringSync());
      expect((bundled.suggestMatchFraction, bundled.suggestMinGain, bundled.labelWindowCents, bundled.minHeardFraction, bundled.badRunFraction),
          (0.6, 0.3, 60.0, 0.25, 0.5));
    });
  });

  group('other instruments and far-off notes (Kelechi, 2026-11-29)', () {
    test('more than 30 % chromatic notes outside the scale is flagged; a clean run is not', () {
      final clean = gradeScale(gMajor, play(gMajor), cfg);
      expect(clean.foreign, isFalse);
      // a piano under the violin: D#4, C#5, G#4 between the scale notes (none is a note of G major)
      final extra = [note(63, 0, 20.0), note(73, 0, 21.0), note(68, 0, 22.0), note(63, 0, 23.0), note(68, 0, 24.0), note(73, 0, 25.0), note(63, 0, 26.0)];
      final r = gradeScale(gMajor, [...play(gMajor), ...extra], cfg);
      expect(r.foreign, isTrue); // 7 of 22 heard notes: 32 %
    });

    test('exactly at the limit is not flagged: the share must be MORE than 30 %', () {
      final extra = [for (var i = 0; i < 6; i++) note(63, 0, 20.0 + i)]; // 6 of 20 heard notes = 30 %
      final r = gradeScale(gMajor, [...play(gMajor).take(14), ...extra], cfg);
      expect(r.heard, 20);
      expect(r.foreign, isFalse);
      final more = gradeScale(gMajor, [...play(gMajor).take(14), ...extra, note(63, 0, 40)], cfg);
      expect(more.foreign, isTrue);
    });

    test('notes of the scale played badly are not "other instruments": only pitch classes outside the scale count', () {
      final off = [for (var i = 0; i < 15; i++) note(gMajor.notes[i].midi, i.isEven ? 40 : -40, i * 0.5)]; // all 40 cents off, still G major notes
      expect(gradeScale(gMajor, off, cfg).foreign, isFalse);
    });

    test('too few heard notes are never flagged', () {
      final r = gradeScale(gMajor, [note(55, 0, 0), note(63, 0, 0.5), note(68, 0, 1.0)], cfg);
      expect(r.foreign, isFalse);
    });

    test('notes more than an octave above or below the scale (F7, D#7) are ignored: not extras, not heard', () {
      final far = [note(101, 0, 10), note(99, 0, 11), note(30, 0, 12)]; // F7, D#7, F#1
      final r = gradeScale(gMajor, [...play(gMajor), ...far], cfg);
      expect(r.extras, isEmpty);
      expect(r.heard, 15);
      expect(r.foreign, isFalse);
      expect(r.scorePercent, 100);
      // exactly an octave above the top note is still a note of the run (the player an octave up)
      expect(gradeScale(gMajor, [note(79, 0, 0)], cfg).heard, 1);
      expect(gradeScale(gMajor, [note(80, 0, 0)], cfg).heard, 0);
    });

    test('the thresholds are in grading.json', () {
      final b = GradingConfig.fromJsonString(File('assets/config/grading.json').readAsStringSync());
      expect((b.startGateMs, b.restartProgressNotes, b.foreignFraction, b.foreignMinNotes, b.farNoteSemitones), (200, 3, 0.3, 4, 12));
    });
  });

  group('start gate and restart (Kelechi, 2026-11-29)', () {
    test('the gate opens at the first note of the scale heard for 200 ms within the label window', () {
      final speech = [note(70, 0, 0, ms: 150), note(62, 20, 0.4, ms: 120), note(55, 10, 1.0, ms: 150)]; // the last is too short
      expect(findStartGate(gMajor, speech, cfg), isNull);
      expect(findStartGate(gMajor, [...speech, note(55, 40, 2.0, ms: 210)], cfg), 2.0);
      expect(findStartGate(gMajor, [note(55, 70, 0)], cfg), isNull, reason: '70 cents is outside the label window, and reads as G#3 anyway');
      expect(findStartGate(gMajor, [note(67, 0, 0)], cfg), isNull, reason: 'the octave up is not the first note');
    });

    test('a restart is the first note, then the next two, in order, after the scale has progressed', () {
      final first = play(gMajor).take(8).toList(); // G A B C D E F# G
      final again = [note(55, 0, 10), note(57, 0, 10.5), note(59, 0, 11.0)];
      expect(findRestart(gMajor, [...first, ...again], cfg), 10.0);
      expect(findRestart(gMajor, first, cfg), isNull, reason: 'the opening three notes are not a restart');
      expect(findRestart(gMajor, [...first, note(55, 0, 10), note(57, 0, 10.5)], cfg), isNull, reason: 'two notes are not yet clearly a restart');
      expect(findRestart(gMajor, [...first, note(55, 0, 10), note(59, 0, 10.5), note(57, 0, 11.0)], cfg), isNull, reason: 'not in order');
      expect(findRestart(gMajor, [note(55, 0, 0), note(57, 0, 0.5), note(59, 0, 1.0), note(55, 0, 1.5), note(57, 0, 2.0), note(59, 0, 2.5)], cfg), 1.5);
    });

    test('no scale of the library repeats its opening three notes inside itself (a restart cannot be a false alarm)', () {
      for (final s in lib.scales) {
        final m = [for (final n in s.notes) n.midi];
        for (var k = 1; k + 2 < m.length; k++) {
          expect([m[k], m[k + 1], m[k + 2]], isNot([m[0], m[1], m[2]]), reason: s.id);
        }
      }
    });
  });
}
