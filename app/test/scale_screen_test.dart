import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intono_app/src/debug_export.dart';
import 'package:intono_app/src/engine_api.dart';
import 'package:intono_app/src/scales/grader.dart';
import 'package:intono_app/src/scales/grading_config.dart';
import 'package:intono_app/src/scales/scale.dart';
import 'package:intono_app/src/scales/scale_screen.dart';

import 'fake_audio.dart';
import 'fake_engine.dart';

// The scale screen (ADR 0011 item 4): choose a scale, glance view while playing, results with every note coloured, play again.
// Written before the screen.

final lib = ScaleLibrary.fromJsonString(File('assets/scales/beginner.json').readAsStringSync());
final g = lib.byId('g_major_1oct')!;

Note n(int midi, double cents, double t0) => Note(
    tStart: t0,
    tEnd: t0 + 0.4,
    midiNote: midi,
    meanCents: cents,
    stdCents: 2,
    vibratoRateHz: 0,
    vibratoWidthCents: 0,
    meanConfidence: 0.99,
    frameCount: 75);

/// In-tune notes from the start of the scale. Four (27 %) are enough to count as heard (GradingConfig.minHeardFraction, 25 %); eight
/// leave at most half missed, so the run is saved without asking (GradingConfig.badRunFraction, 50 %).
List<Note> heardEnough([int from = 0, int to = 4]) => [for (var i = from; i < to; i++) n(g.notes[i].midi, 0, i * 0.5)];
List<Note> savable() => heardEnough(0, 8);

/// A debug exporter that records instead of touching the disk and the share sheet.
class FakeExporter implements DebugRunExporter {
  final files = <String, String>{};
  final shared = <List<String>>[];
  int cleared = 0;
  bool canShare = true;

  @override
  Future<String> pathFor(String fileName) async => '/cache/debug_runs/$fileName';

  @override
  Future<void> writeText(String path, String text) async => files[path] = text;

  @override
  Future<void> clear() async => cleared++;

  @override
  Future<bool> share(List<String> paths) async {
    shared.add(paths);
    return canShare;
  }
}

Widget host(Widget w) => Directionality(textDirection: TextDirection.ltr, child: w);

Color glance(WidgetTester t) => t.widget<ColoredBox>(find.byKey(const Key('glance'))).color;

Finder keyed(String prefix) =>
    find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('$prefix:'));

void main() {
  late FakeAudio audio;
  late FakeEngine engine;
  late List<(ScaleResult, DateTime, DateTime)> saved;
  Widget screen() => host(ScaleScreen(
        audio: audio,
        engineFactory: (_) => engine,
        library: lib,
        config: const GradingConfig(),
        onClose: () {},
        onRunFinished: (r, s, e) async => saved.add((r, s, e)),
      ));

  setUp(() {
    audio = FakeAudio();
    engine = FakeEngine();
    saved = [];
  });

  testWidgets('a finished run is handed to the store once, with its start and end times (ADR 0015)', (t) async {
    await t.pumpWidget(screen());
    await t.tap(find.text('G major, 1 octave'));
    await t.pump();
    await t.pump();
    await t.tap(find.text('Start'));
    await t.pump();
    await t.pump();
    engine.queuedNotes.addAll([n(55, 1, 0), n(57, 2, 0.5), ...heardEnough(2, 8)]);
    await t.pump(const Duration(milliseconds: 150));
    await t.tap(find.text('Stop'));
    await t.pump();
    expect(saved.length, 1);
    final (r, start, end) = saved.single;
    expect(r.scale.id, 'g_major_1oct');
    expect(r.notes.where((x) => x.played != null).length, 8);
    expect(end.isBefore(start), isFalse);
  });

  testWidgets('the coaching tips appear on the results, after the run is saved (ADR 0016)', (t) async {
    final order = <String>[];
    await t.pumpWidget(host(ScaleScreen(
      audio: audio,
      engineFactory: (_) => engine,
      library: lib,
      config: const GradingConfig(),
      onClose: () {},
      onRunFinished: (r, s, e) async => order.add('saved'),
      coach: (r) async {
        order.add('coach');
        return ['Your 3rd finger on A is often 15¢ sharp. Play F major, 1 octave slowly with the drone.', 'Second tip.'];
      },
    )));
    await t.tap(find.text('G major, 1 octave'));
    await t.pump();
    await t.pump();
    await t.tap(find.text('Start'));
    await t.pump();
    await t.pump();
    engine.queuedNotes.addAll(savable());
    await t.pump(const Duration(milliseconds: 150));
    await t.tap(find.text('Stop'));
    await t.pump();
    await t.pump();
    expect(order, ['saved', 'coach']);
    expect(find.text('Your 3rd finger on A is often 15¢ sharp. Play F major, 1 octave slowly with the drone.'), findsOneWidget);
    expect(find.text('Second tip.'), findsOneWidget);
  });

  testWidgets('a coaching failure leaves the results without tips', (t) async {
    await t.pumpWidget(host(ScaleScreen(
      audio: audio,
      engineFactory: (_) => engine,
      library: lib,
      config: const GradingConfig(),
      onClose: () {},
      coach: (r) async => throw StateError('db'),
    )));
    await t.tap(find.text('G major, 1 octave'));
    await t.pump();
    await t.pump();
    await t.tap(find.text('Start'));
    await t.pump();
    await t.pump();
    engine.queuedNotes.addAll(savable());
    await t.pump(const Duration(milliseconds: 150));
    await t.tap(find.text('Stop'));
    await t.pump();
    await t.pump();
    expect(find.text('Play again'), findsOneWidget);
  });

  testWidgets('a store failure is shown on the results and does not hide them', (t) async {
    await t.pumpWidget(host(ScaleScreen(
      audio: audio,
      engineFactory: (_) => engine,
      library: lib,
      config: const GradingConfig(),
      onClose: () {},
      onRunFinished: (r, s, e) async => throw StateError('disk full'),
    )));
    await t.tap(find.text('G major, 1 octave'));
    await t.pump();
    await t.pump();
    await t.tap(find.text('Start'));
    await t.pump();
    await t.pump();
    engine.queuedNotes.addAll(savable());
    await t.pump(const Duration(milliseconds: 150));
    await t.tap(find.text('Stop'));
    await t.pump();
    await t.pump();
    expect(find.text('Play again'), findsOneWidget);
    expect(find.textContaining('could not be saved'), findsOneWidget);
  });

  testWidgets('the picker lists every scale', (t) async {
    await t.pumpWidget(screen());
    expect(find.text('G major, 1 octave'), findsOneWidget);
    expect(find.text('A melodic minor, 2 octaves'), findsOneWidget);
    expect(keyed('scale-tile'), findsNWidgets(lib.scales.length));
  });

  testWidgets('choosing a scale does not start a run: the Start screen shows the scale; Start begins it, neutral until the first note', (t) async {
    await t.pumpWidget(screen());
    await t.tap(find.text('G major, 1 octave'));
    await t.pump();
    await t.pump();
    expect(find.text('Start'), findsOneWidget);
    expect(find.text('Stop'), findsNothing);
    expect(find.textContaining('G3  A3  B3'), findsOneWidget);
    expect(engine.expectedCalls, isEmpty, reason: 'nothing is graded before Start');
    expect(audio.calls, isNot(contains('arm')), reason: 'nothing is kept before Start (ADR 0013)');
    engine.queuedNotes.addAll(heardEnough());
    await t.pump(const Duration(milliseconds: 250));
    await t.tap(find.text('Start'));
    await t.pump();
    await t.pump();
    expect(audio.started, isTrue);
    expect(glance(t), ScaleColors.neutral, reason: 'notes heard before Start are not part of the run');
    expect(find.text('Stop'), findsOneWidget);
    expect(find.text('0 of 15 notes'), findsOneWidget);
  });

  testWidgets('Back from the Start screen closes the microphone', (t) async {
    await t.pumpWidget(screen());
    await t.tap(find.text('G major, 1 octave'));
    await t.pump();
    await t.pump();
    expect(audio.started, isTrue);
    await t.tap(find.text('Back'));
    await t.pump();
    expect(audio.started, isFalse);
    expect(find.text('Choose a scale'), findsOneWidget);
  });

  testWidgets('count-in: 3, 2, 1, then the run; nothing is graded or kept until it ends; Cancel returns to Start', (t) async {
    await t.pumpWidget(host(ScaleScreen(
      audio: audio,
      engineFactory: (_) => engine,
      library: lib,
      config: const GradingConfig(countInSeconds: 3),
      onClose: () {},
    )));
    await t.tap(find.text('G major, 1 octave'));
    await t.pump();
    await t.pump();
    expect(find.text('Count-in: on'), findsOneWidget);
    await t.tap(find.text('Start'));
    await t.pump();
    expect(t.widget<Text>(find.byKey(const Key('count-in'))).data, '3');
    expect(engine.expectedCalls, isEmpty);
    await t.pump(const Duration(seconds: 1));
    expect(t.widget<Text>(find.byKey(const Key('count-in'))).data, '2');
    await t.tap(find.text('Cancel'));
    await t.pump();
    expect(find.text('Start'), findsOneWidget);
    await t.tap(find.text('Start'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    expect(t.widget<Text>(find.byKey(const Key('count-in'))).data, '1');
    expect(find.text('Stop'), findsNothing);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(find.text('Stop'), findsOneWidget);
    expect(engine.expectedCalls.length, 1);
  });

  testWidgets('the count-in can be switched off on the Start screen', (t) async {
    await t.pumpWidget(host(ScaleScreen(
      audio: audio,
      engineFactory: (_) => engine,
      library: lib,
      config: const GradingConfig(countInSeconds: 3),
      onClose: () {},
    )));
    await t.tap(find.text('G major, 1 octave'));
    await t.pump();
    await t.pump();
    await t.tap(find.text('Count-in: on'));
    await t.pump();
    expect(find.text('Count-in: off'), findsOneWidget);
    await t.tap(find.text('Start'));
    await t.pump();
    await t.pump();
    expect(find.text('Stop'), findsOneWidget);
  });

  testWidgets('a run gives the engine the scale as its expected sequence, and Stop returns it to free mode (ADR 0014)', (t) async {
    await t.pumpWidget(screen());
    await t.tap(find.text('G major, 1 octave'));
    await t.pump();
    await t.pump();
    await t.tap(find.text('Start'));
    await t.pump();
    await t.pump();
    expect(engine.expectedCalls, [
      [for (final s in g.notes) s.midi]
    ]);
    await t.tap(find.text('Stop'));
    await t.pump();
    expect(engine.expectedCalls.last, isEmpty);
  });

  testWidgets('the whole screen takes the grade of the last note', (t) async {
    await t.pumpWidget(screen());
    await t.tap(find.text('G major, 1 octave'));
    await t.pump();
    await t.pump();
    await t.tap(find.text('Start'));
    await t.pump();
    await t.pump();
    engine.queuedNotes.add(n(55, 1, 0));
    await t.pump(const Duration(milliseconds: 150));
    expect(glance(t), ScaleColors.green);
    engine.queuedNotes.add(n(57, 12, 0.5));
    await t.pump(const Duration(milliseconds: 150));
    expect(glance(t), ScaleColors.yellow);
    engine.queuedNotes.add(n(59, -40, 1.0));
    await t.pump(const Duration(milliseconds: 150));
    expect(glance(t), ScaleColors.red);
  });

  testWidgets('the last note of the scale ends the run: results with the score, the counts and every note', (t) async {
    await t.pumpWidget(screen());
    await t.tap(find.text('G major, 1 octave'));
    await t.pump();
    await t.pump();
    await t.tap(find.text('Start'));
    await t.pump();
    await t.pump();
    for (var i = 0; i < g.notes.length; i++) {
      engine.queuedNotes.add(n(g.notes[i].midi, i == 3 ? 10 : 0, i * 0.5));
    }
    await t.pump(const Duration(milliseconds: 150));
    expect(find.text('Stop'), findsOneWidget, reason: 'the run goes on for 2 s after the last note of the scale is graded');
    await t.pump(const Duration(milliseconds: 1500));
    expect(find.text('Stop'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 1000));
    await t.pump();
    expect(audio.calls, contains('freeze'), reason: 'the microphone stops feeding the engine with the run (ADR 0013: review)');
    expect(find.text('97 %'), findsOneWidget); // (14 + 0.5) / 15 = 96.7
    expect(find.text('🟢 14   🟡 1   🔴 0'), findsOneWidget);
    expect(keyed('result-note'), findsNWidgets(15));
    expect(find.textContaining('C4'), findsWidgets);
    expect(find.text('Play again'), findsOneWidget);
  });

  testWidgets('Stop ends the run early: unplayed notes are missed', (t) async {
    await t.pumpWidget(screen());
    await t.tap(find.text('G major, 1 octave'));
    await t.pump();
    await t.pump();
    await t.tap(find.text('Start'));
    await t.pump();
    await t.pump();
    engine.queuedNotes.addAll(heardEnough());
    await t.pump(const Duration(milliseconds: 150));
    await t.tap(find.text('Stop'));
    await t.pump();
    await t.pump();
    expect(find.text('🟢 4   🟡 0   🔴 11'), findsOneWidget);
    expect(find.text('27 %'), findsOneWidget);
  });

  testWidgets('Play again goes to the Start screen of the same scale', (t) async {
    await t.pumpWidget(screen());
    await t.tap(find.text('G major, 1 octave'));
    await t.pump();
    await t.pump();
    await t.tap(find.text('Start'));
    await t.pump();
    await t.pump();
    await t.tap(find.text('Stop'));
    await t.pump();
    await t.pump();
    await t.tap(find.text('Play again'));
    await t.pump();
    await t.pump();
    expect(audio.started, isTrue);
    expect(find.text('Start'), findsOneWidget);
    expect(find.text('G major, 1 octave'), findsOneWidget);
    await t.tap(find.text('Start'));
    await t.pump();
    await t.pump();
    expect(glance(t), ScaleColors.neutral);
  });

  testWidgets('no microphone: says so on the picker', (t) async {
    audio.startResult = false;
    await t.pumpWidget(screen());
    await t.tap(find.text('G major, 1 octave'));
    await t.pump();
    await t.pump();
    expect(find.textContaining('no microphone permission'), findsOneWidget);
    expect(keyed('scale-tile'), findsWidgets);
  });

  group('a note far from the expected one shows the nearest semitone (ADR 0018 note)', () {
    Future<void> playAndStop(WidgetTester t, List<Note> notes) async {
      await t.pumpWidget(screen());
      await t.tap(find.text('G major, 1 octave'));
      await t.pump();
      await t.pump();
      await t.tap(find.text('Start'));
      await t.pump();
      await t.pump();
      engine.queuedNotes.addAll([...notes, n(59, 0, 1.0), n(60, 0, 1.5)]); // four notes: enough to count as heard
      await t.pump(const Duration(milliseconds: 150));
      await t.tap(find.text('Stop'));
      await t.pump();
    }

    testWidgets('55 cents flat: "sounds closer to F#" in that note\'s result cell, and only there', (t) async {
      await playAndStop(t, [n(55, -55, 0), n(57, 2, 0.5)]);
      expect(find.text('G3\n-55¢\nG open\nsounds closer to F#'), findsOneWidget);
      expect(find.textContaining('sounds closer to'), findsOneWidget);
    });

    testWidgets('45 cents sharp: "almost G#"', (t) async {
      await playAndStop(t, [n(55, 45, 0), n(57, 2, 0.5)]);
      expect(find.textContaining('almost G#'), findsOneWidget);
      expect(find.textContaining('sounds closer to'), findsNothing);
    });

    testWidgets('30 cents off: no hint', (t) async {
      await playAndStop(t, [n(55, 30, 0), n(57, 2, 0.5)]);
      expect(find.textContaining('closer to'), findsNothing);
      expect(find.textContaining('almost'), findsNothing);
    });
  });

  group('what a run is worth (Kelechi phone test, 2026-11-28)', () {
    Future<void> playAndStop(WidgetTester t, List<Note> notes, {Future<List<String>> Function(ScaleResult)? coach}) async {
      await t.pumpWidget(host(ScaleScreen(
        audio: audio,
        engineFactory: (_) => engine,
        library: lib,
        config: const GradingConfig(),
        onClose: () {},
        onRunFinished: (r, s, e) async => saved.add((r, s, e)),
        coach: coach,
      )));
      await t.tap(find.text('G major, 1 octave'));
      await t.pump();
      await t.pump();
      await t.tap(find.text('Start'));
      await t.pump();
      await t.pump();
      engine.queuedNotes.addAll(notes);
      await t.pump(const Duration(milliseconds: 150));
      await t.tap(find.text('Stop'));
      await t.pump();
      await t.pump();
    }

    testWidgets("silence: \"I didn't hear you play\", no grade, nothing saved, no tips", (t) async {
      var coached = 0;
      await playAndStop(t, const [], coach: (r) async {
        coached++;
        return ['a tip'];
      });
      expect(find.textContaining("I didn't hear you play"), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
      expect(find.text('a tip'), findsNothing);
      expect(saved, isEmpty);
      expect(coached, 0);
      expect(find.text('Play again'), findsOneWidget);
    });

    testWidgets('a wrong note is named with its expected note, with no cents', (t) async {
      await playAndStop(t, [n(55, 0, 0), n(64, 0, 0.6), for (var i = 2; i < 9; i++) n(g.notes[i].midi, 0, i * 0.6)]); // E4 where A3 was due
      expect(find.textContaining('played E4, expected A3'), findsOneWidget);
      expect(find.textContaining('+0¢'), findsWidgets);
      expect(find.textContaining('1029'), findsNothing);
      expect(saved.length, 1);
    });

    testWidgets('more than half missed or wrong: results are shown, "Save this run?" is asked, nothing is saved until Save', (t) async {
      await playAndStop(t, [n(55, 0, 0), for (var i = 1; i < 10; i++) n(73, 0, i * 0.6)]); // G3, then C#5 nine times
      expect(find.textContaining('Save this run?'), findsOneWidget);
      expect(find.text("Don't save"), findsOneWidget);
      expect(saved, isEmpty);
      await t.tap(find.text('Save'));
      await t.pump();
      expect(saved.length, 1);
      expect(find.textContaining('Save this run?'), findsNothing);
    });

    testWidgets('"Don\'t save" keeps the run out of the history and out of the tips', (t) async {
      var coached = 0;
      await playAndStop(t, [n(55, 0, 0), for (var i = 1; i < 10; i++) n(73, 0, i * 0.6)], coach: (r) async {
        coached++;
        return ['a tip'];
      });
      await t.tap(find.text("Don't save"));
      await t.pump();
      await t.pump();
      expect(saved, isEmpty);
      expect(coached, 0);
      expect(find.textContaining('Not saved'), findsOneWidget);
    });
  });

  group('octave and scale suggestions', () {
    Future<void> playAll(WidgetTester t, List<Note> notes) async {
      await t.pumpWidget(host(ScaleScreen(
        audio: audio,
        engineFactory: (_) => engine,
        library: lib,
        config: const GradingConfig(),
        onClose: () {},
        onRunFinished: (r, s, e) async => saved.add((r, s, e)),
      )));
      await t.tap(find.text('G major, 1 octave'));
      await t.pump();
      await t.pump();
      await t.tap(find.text('Start'));
      await t.pump();
      await t.pump();
      engine.queuedNotes.addAll(notes);
      await t.pump(const Duration(milliseconds: 150));
      if (t.any(find.text('Stop'))) await t.tap(find.text('Stop'));
      await t.pump();
      await t.pump();
    }

    List<Note> played(ScaleDef s, int semitones) => [for (var i = 0; i < s.notes.length; i++) n(s.notes[i].midi + semitones, 0, i * 0.6)];

    testWidgets('a scale played an octave higher: the suggestion is shown, nothing is saved yet; one tap regrades it, and it is never stored', (t) async {
      await playAll(t, played(g, 12));
      expect(find.text('You seem to be playing an octave higher. Switch?'), findsOneWidget);
      expect(saved, isEmpty);
      await t.tap(find.text('Switch'));
      await t.pump();
      await t.pump();
      expect(find.text('100 %'), findsOneWidget);
      expect(find.textContaining('Graded at the octave you played'), findsOneWidget);
      expect(find.textContaining('Save this run?'), findsNothing);
      expect(saved, isEmpty, reason: 'the string and finger data do not fit the octave played');
      await t.tap(find.text('Play again'));
      await t.pump();
      await t.pump();
      expect(find.text('G major, 1 octave'), findsOneWidget, reason: 'Play again repeats the chosen scale, not the shifted one');
    });

    testWidgets('another scale played: Switch regrades it as that scale and saves it', (t) async {
      final d = lib.byId('d_major_1oct')!;
      await playAll(t, played(d, 0));
      expect(find.text('This sounds like D major, 1 octave. Switch?'), findsOneWidget);
      expect(saved, isEmpty);
      await t.tap(find.text('Switch'));
      await t.pump();
      await t.pump();
      expect(find.text('100 %'), findsOneWidget);
      expect(saved.length, 1);
      expect(saved.single.$1.scale.id, 'd_major_1oct');
    });

    testWidgets('a good run on the chosen scale has no suggestion and is saved', (t) async {
      await playAll(t, played(g, 0));
      expect(find.textContaining('Switch?'), findsNothing);
      expect(saved.length, 1);
    });
  });

  group('Start / Stop, live colour and "am I being heard?" (Kelechi phone test, 2026-11-28)', () {
    Future<void> toReady(WidgetTester t) async {
      await t.pumpWidget(screen());
      await t.tap(find.text('G major, 1 octave'));
      await t.pump();
      await t.pump();
    }

    Future<void> startRun(WidgetTester t) async {
      await toReady(t);
      await t.tap(find.text('Start'));
      await t.pump();
      await t.pump();
    }

    /// 200 ms of steady G3 in the frame stream, one frame per poll: the start gate opens before any note summary arrives.
    Future<void> openGate(WidgetTester t) async {
      for (final ms in [0, 100, 250]) {
        engine.queuedFrames.add(frame(t: ms / 1000, midi: 55, cents: 0));
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('live colour: during a note the glance view shows the pitch against the note due, before the note summary', (t) async {
      await startRun(t);
      expect(glance(t), ScaleColors.neutral);
      await openGate(t);
      engine.queuedFrames.add(frame(t: 0.3, midi: 55, cents: 3)); // G3 sounding, 3 cents sharp
      await t.pump(const Duration(milliseconds: 50));
      expect(glance(t), ScaleColors.green, reason: 'no note summary has arrived yet');
      engine.queuedFrames.add(frame(t: 0.35, midi: 55, cents: 12));
      await t.pump(const Duration(milliseconds: 50));
      expect(glance(t), ScaleColors.yellow);
      engine.queuedFrames.add(frame(t: 0.4, midi: 55, cents: 30));
      await t.pump(const Duration(milliseconds: 50));
      expect(glance(t), ScaleColors.red);
      engine.queuedFrames.add(frame(t: 0.45, midi: 60, cents: 0)); // C4 where G3 is due: a wrong note is red at once
      await t.pump(const Duration(milliseconds: 50));
      expect(glance(t), ScaleColors.red);
    });

    testWidgets('the confirmed grade replaces the live colour when the note summary arrives; the next note is then compared with the next due', (t) async {
      await startRun(t);
      await openGate(t);
      engine.queuedFrames.add(frame(t: 0.3, midi: 55, cents: 30));
      await t.pump(const Duration(milliseconds: 50));
      expect(glance(t), ScaleColors.red);
      engine.queuedFrames.add(frame(t: 0.5, voiced: false));
      engine.queuedNotes.add(n(55, 2, 0)); // the engine's verdict: 2 cents, green
      await t.pump(const Duration(milliseconds: 150));
      expect(glance(t), ScaleColors.green);
      engine.queuedFrames.add(frame(t: 0.6, midi: 57, cents: 2)); // A3, the second note
      await t.pump(const Duration(milliseconds: 50));
      expect(glance(t), ScaleColors.green);
      engine.queuedFrames.add(frame(t: 0.7, midi: 57, cents: -40));
      await t.pump(const Duration(milliseconds: 50));
      expect(glance(t), ScaleColors.red);
    });

    testWidgets('"hearing: D4" and the level bar show the note the phone hears, on the Start screen and during the run', (t) async {
      await toReady(t);
      expect(find.text('hearing: --'), findsOneWidget);
      expect(t.widget<Container>(find.byKey(const Key('input-level'))).color, ScaleColors.missed);
      engine.queuedFrames.add(frame(t: 0.1, midi: 62, cents: 4));
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('hearing: D4'), findsOneWidget);
      expect(t.widget<Container>(find.byKey(const Key('input-level'))).color, ScaleColors.green);
      await t.tap(find.text('Start'));
      await t.pump();
      await t.pump();
      engine.queuedFrames.add(frame(t: 0.2, midi: 57, cents: 1));
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('hearing: A3'), findsOneWidget);
    });

    testWidgets("before Start, 2 s without sound shows \"It's very quiet\"; sound clears it", (t) async {
      await toReady(t);
      await t.pump(const Duration(milliseconds: 1500));
      expect(find.textContaining("It's very quiet"), findsNothing);
      await t.pump(const Duration(milliseconds: 1000));
      expect(find.text("It's very quiet. Move the phone closer."), findsOneWidget);
      engine.queuedFrames.add(frame(t: 3.0, midi: 55, cents: 0));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.textContaining("It's very quiet"), findsNothing);
    });

    testWidgets('a run ends 10 s after the last sound once playing has started, not before', (t) async {
      await startRun(t);
      engine.queuedNotes.addAll(heardEnough());
      await t.pump(const Duration(milliseconds: 150));
      engine.queuedFrames.add(frame(t: 2.0, voiced: false));
      await t.pump(const Duration(seconds: 9));
      expect(find.text('Stop'), findsOneWidget);
      await t.pump(const Duration(milliseconds: 1500));
      await t.pump();
      expect(find.text('Stop'), findsNothing);
      expect(find.text('Play again'), findsOneWidget);
    });

    testWidgets('silence before anything is played never ends the run: only Stop does', (t) async {
      await startRun(t);
      await t.pump(const Duration(seconds: 30));
      expect(find.text('Stop'), findsOneWidget);
      await t.tap(find.text('Stop'));
      await t.pump();
      await t.pump();
      expect(find.textContaining("I didn't hear you play"), findsOneWidget);
      expect(saved, isEmpty);
    });

    testWidgets('the app going to the background on the Start screen closes the microphone', (t) async {
      await toReady(t);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await t.pump();
      expect(audio.started, isFalse);
      expect(find.text('Choose a scale'), findsOneWidget);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
  });

  group('start gate, restart and other instruments (Kelechi, 2026-11-29)', () {
    Future<void> startRun(WidgetTester t) async {
      await t.pumpWidget(screen());
      await t.tap(find.text('G major, 1 octave'));
      await t.pump();
      await t.pump();
      await t.tap(find.text('Start'));
      await t.pump();
      await t.pump();
    }

    testWidgets('speech before the first note leaves the screen neutral and does not start the run; the first steady G3 does', (t) async {
      await startRun(t);
      for (var i = 0; i < 6; i++) {
        engine.queuedFrames.add(frame(t: i * 0.1, midi: 62 + i, cents: 5)); // a teacher talking: the pitch wanders
        await t.pump(const Duration(milliseconds: 50));
        expect(glance(t), ScaleColors.neutral);
      }
      engine.queuedNotes.addAll([n(70, 0, 0, ), n(62, 0, 0.5)]);
      await t.pump(const Duration(milliseconds: 150));
      expect(glance(t), ScaleColors.neutral);
      // ten seconds of silence after speech only: the run is still waiting for the first note, it does not end
      await t.pump(const Duration(seconds: 12));
      expect(find.text('Stop'), findsOneWidget);
      engine.queuedNotes.add(n(55, 1, 20));
      await t.pump(const Duration(milliseconds: 150));
      expect(glance(t), ScaleColors.green);
    });

    testWidgets('only speech played: the run never began, and the screen says which note it waited for', (t) async {
      await startRun(t);
      engine.queuedNotes.addAll([n(70, 0, 0), n(62, 0, 0.5), n(58, 0, 1.0)]);
      await t.pump(const Duration(milliseconds: 150));
      await t.tap(find.text('Stop'));
      await t.pump();
      expect(find.textContaining("I didn't hear the first note, G3"), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
      expect(saved, isEmpty);
    });

    testWidgets('the scale played again from the tonic ends the run at the restart: "Run restarted. Graded up to the restart."', (t) async {
      await startRun(t);
      engine.queuedNotes.addAll([for (var i = 0; i < 8; i++) n(g.notes[i].midi, 0, i * 0.5)]);
      await t.pump(const Duration(milliseconds: 150));
      expect(find.text('Stop'), findsOneWidget);
      engine.queuedNotes.addAll([n(55, 0, 10.0), n(57, 0, 10.5), n(59, 0, 11.0)]);
      await t.pump(const Duration(milliseconds: 150));
      await t.pump();
      expect(find.text('Stop'), findsNothing, reason: 'the run ended by itself at the restart');
      expect(find.text('Run restarted. Graded up to the restart.'), findsOneWidget);
      expect(find.text('🟢 8   🟡 0   🔴 7'), findsOneWidget);
    });

    testWidgets('other instruments: the hint is shown, the run is not saved unless the player says so', (t) async {
      await startRun(t);
      final scale = [for (var i = 0; i < g.notes.length; i++) n(g.notes[i].midi, 0, i * 0.5)];
      final piano = [for (var i = 0; i < 7; i++) n(const [63, 73, 68][i % 3], 0, 20.0 + i)]; // D#4, C#5, G#4
      engine.queuedNotes.addAll([...scale, ...piano]);
      await t.pump(const Duration(milliseconds: 150));
      await t.tap(find.text('Stop'));
      await t.pump();
      await t.pump();
      expect(find.text('Hearing other instruments? Play along with headphones so the mic only hears your violin.'), findsOneWidget);
      expect(find.textContaining('Save this run?'), findsOneWidget);
      expect(saved, isEmpty);
      await t.tap(find.text('Save'));
      await t.pump();
      expect(saved.length, 1);
    });

    testWidgets('notes far outside the scale (F7, D#7) are not counted as extras and do not raise the hint', (t) async {
      await startRun(t);
      engine.queuedNotes.addAll([for (var i = 0; i < 8; i++) n(g.notes[i].midi, 0, i * 0.5), n(101, 0, 5.0), n(99, 0, 6.0)]);
      await t.pump(const Duration(milliseconds: 150));
      await t.tap(find.text('Stop'));
      await t.pump();
      await t.pump();
      expect(find.textContaining('Hearing other instruments?'), findsNothing);
      expect(find.textContaining('extra notes'), findsNothing);
      expect(saved.length, 1);
    });
  });

  group('debug export of a run (Kelechi, 2026-11-29; ADR 0013 note)', () {
    late FakeExporter exporter;
    setUp(() => exporter = FakeExporter());

    Widget debugScreen() => host(ScaleScreen(
          audio: audio,
          engineFactory: (_) => engine,
          library: lib,
          config: const GradingConfig(),
          onClose: () {},
          onRunFinished: (r, s, e) async => saved.add((r, s, e)),
          debugExporter: exporter,
        ));

    Future<void> toReady(WidgetTester t, {Widget? w}) async {
      await t.pumpWidget(w ?? debugScreen());
      await t.tap(find.text('G major, 1 octave'));
      await t.pump();
      await t.pump();
    }

    Future<void> playAndStop(WidgetTester t) async {
      await t.tap(find.text('Start'));
      await t.pump();
      await t.pump();
      engine.queuedNotes.addAll(savable());
      await t.pump(const Duration(milliseconds: 150));
      await t.tap(find.text('Stop'));
      await t.pump();
      await t.pump();
    }

    testWidgets('a release build (no exporter) has neither control', (t) async {
      await toReady(t, w: screen());
      expect(find.textContaining('Keep this run'), findsNothing);
      await playAndStop(t);
      expect(find.text('Export run (debug)'), findsNothing);
    });

    testWidgets('"Keep this run\'s audio" is off by default and no audio is written unless it is turned on', (t) async {
      await toReady(t);
      expect(find.text("Keep this run's audio (debug): off"), findsOneWidget);
      await playAndStop(t);
      expect(audio.exportedAudio, isEmpty);
      await t.tap(find.text('Export run (debug)'));
      await t.pump();
      await t.pump();
      expect(audio.exportedAudio, isEmpty);
      expect(exporter.shared.single.length, 1);
      expect(exporter.shared.single.single, endsWith('.json'));
    });

    testWidgets('turned on, the run\'s WAV is written once the run has ended and shared with the JSON, which names it', (t) async {
      await toReady(t);
      await t.tap(find.text("Keep this run's audio (debug): off"));
      await t.pump();
      expect(find.text("Keep this run's audio (debug): on"), findsOneWidget);
      await playAndStop(t);
      expect(audio.exportedAudio.length, 1);
      expect(audio.exportedAudio.single, matches(r'/cache/debug_runs/run_g_major_1oct_\d{8}_\d{6}\.wav$'));
      expect(audio.calls, containsAllInOrder(['arm', 'freeze']));
      await t.tap(find.text('Export run (debug)'));
      await t.pump();
      await t.pump();
      expect(exporter.shared.single.length, 2);
      final jsonPath = exporter.shared.single.firstWhere((p) => p.endsWith('.json'));
      final j = jsonDecode(exporter.files[jsonPath]!) as Map<String, dynamic>;
      expect((j['audio'] as Map)['first_sample_s'], 0.5);
      expect(((j['audio'] as Map)['file'] as String), endsWith('.wav'));
      expect((j['run'] as Map)['green'], 8);
      expect((j['notes'] as List).length, 8);
      expect(find.text('Run exported.'), findsOneWidget);
    });

    testWidgets('the Keep switch is off again on the next Start screen', (t) async {
      await toReady(t);
      await t.tap(find.text("Keep this run's audio (debug): off"));
      await t.pump();
      await playAndStop(t);
      await t.tap(find.text('Play again'));
      await t.pump();
      await t.pump();
      expect(find.text("Keep this run's audio (debug): off"), findsOneWidget);
      expect(exporter.cleared, 2, reason: "each Start screen clears last run's export and audio");
    });

    testWidgets('with no share sheet the JSON goes to the clipboard and the screen says so', (t) async {
      String? clip;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') clip = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      exporter.canShare = false;
      await toReady(t);
      await playAndStop(t);
      await t.tap(find.text('Export run (debug)'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      await t.pump();
      expect(find.textContaining('copied to the clipboard'), findsOneWidget);
      expect((jsonDecode(clip!) as Map)['kind'], 'intono debug run export');
    });

    testWidgets('a run nobody heard can still be exported (to see why)', (t) async {
      await toReady(t);
      await t.tap(find.text('Start'));
      await t.pump();
      await t.pump();
      engine.queuedNotes.addAll([n(70, 0, 0), n(62, 0, 0.5)]);
      await t.pump(const Duration(milliseconds: 150));
      await t.tap(find.text('Stop'));
      await t.pump();
      await t.pump();
      await t.tap(find.text('Export run (debug)'));
      await t.pump();
      await t.pump();
      final j = jsonDecode(exporter.files.values.single) as Map<String, dynamic>;
      expect((j['run'] as Map)['gate_missed'], isTrue);
    });
  });
}
