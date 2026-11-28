import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:intono_app/src/debug_export.dart';
import 'package:intono_app/src/engine_api.dart';
import 'package:intono_app/src/scales/grader.dart';
import 'package:intono_app/src/scales/grading_config.dart';
import 'package:intono_app/src/scales/scale.dart';
import 'package:intono_app/src/scales/scale_run.dart';

// The debug export of a run (Kelechi, 2026-11-29; ADR 0013 note): the per-note list, the expected scale and the settings, as JSON.

final lib = ScaleLibrary.fromJsonString(File('assets/scales/beginner.json').readAsStringSync());
final g = lib.byId('g_major_1oct')!;
const cfg = GradingConfig();

Note n(int midi, double cents, double t0, {double ms = 400, double std = 2}) => Note(
    tStart: t0,
    tEnd: t0 + ms / 1000,
    midiNote: midi,
    meanCents: cents,
    stdCents: std,
    vibratoRateHz: 0,
    vibratoWidthCents: 0,
    meanConfidence: 0.99,
    frameCount: (ms / 5.333).round());

Map<String, Object?> export(ScaleRun run, {String? audioFile, double? audioStart}) => buildRunExport(
      scale: g,
      result: run.result(),
      run: run,
      config: cfg,
      startedAt: DateTime.utc(2026, 11, 29, 8, 0, 0),
      endedAt: DateTime.utc(2026, 11, 29, 8, 1, 0),
      audioInfo: 'input: AAudio, 48000 Hz',
      audioFile: audioFile,
      audioStartS: audioStart,
    );

void main() {
  test('the export lists the expected scale, the settings, every note the engine reported and the alignment', () {
    final run = ScaleRun(g, cfg)
      ..addNotes([n(70, 0, 0, ms: 300), n(55, -2.4, 2.0), n(57, 31.2, 2.5, std: 4.2), n(64, 0, 3.0)]); // speech, G3, A3 31 cents sharp, E4 for B3
    final j = export(run);
    expect(j['format'], 1);
    expect((j['scale'] as Map)['id'], 'g_major_1oct');
    expect(((j['scale'] as Map)['expected'] as List).length, 15);
    expect((j['settings'] as Map)['label_window_cents'], 60);
    expect((j['settings'] as Map)['start_gate_ms'], 200);
    expect(j['audio_info'], 'input: AAudio, 48000 Hz');
    final notes = j['notes'] as List;
    expect(notes.length, 4);
    expect((notes[0] as Map)['role'], 'before_start_gate');
    expect((notes[1] as Map)['role'], 'in_run');
    expect((notes[2] as Map)['mean_cents'], 31.2);
    expect((notes[2] as Map)['spread_cents'], 4.2);
    expect((notes[2] as Map)['frames'], 75);
    expect(notes[2], contains('median_cents'));
    expect((notes[2] as Map)['median_cents'], isNull, reason: 'the engine reports the mean only');
    final graded = j['graded'] as List;
    expect(graded.length, 15);
    expect((graded[0] as Map)['alignment'], 'matched');
    expect((graded[0] as Map)['grade'], 'green');
    expect((graded[1] as Map)['grade'], 'red');
    expect((graded[1] as Map)['cents'], 31.2);
    expect((graded[2] as Map)['alignment'], 'wrong');
    expect(((graded[2] as Map)['wrong_note'] as Map)['name'], 'E4');
    expect((graded[3] as Map)['alignment'], 'missed');
    expect((j['run'] as Map)['wrong'], 1);
    expect((j['run'] as Map)['start_gate_s'], 2.0);
    expect(j['audio'], isNull);
  });

  test('a restart and a run that never began are recorded', () {
    final restarted = ScaleRun(g, cfg);
    for (var i = 0; i < 8; i++) {
      restarted.addNotes([n(g.notes[i].midi, 0, i * 0.5)]);
    }
    restarted.addNotes([n(55, 0, 10.0), n(57, 0, 10.5), n(59, 0, 11.0)]);
    final j = export(restarted);
    expect((j['run'] as Map)['restarted'], isTrue);
    expect((j['run'] as Map)['restart_s'], 10.0);
    expect([for (final x in j['notes'] as List) (x as Map)['role']].sublist(8), ['after_restart', 'after_restart', 'after_restart']);
    final never = ScaleRun(g, cfg)..addNotes([n(70, 0, 0), n(62, 0, 1)]);
    final k = export(never);
    expect((k['run'] as Map)['gate_missed'], isTrue);
    expect((k['run'] as Map)['start_gate_s'], isNull);
    expect([for (final x in k['notes'] as List) (x as Map)['role']], ['before_start_gate', 'before_start_gate']);
  });

  test('the kept audio is named in the export with its first-sample time on the notes clock; the export holds no audio', () {
    final run = ScaleRun(g, cfg)..addNotes([n(55, 0, 2.0)]);
    final j = export(run, audioFile: 'run_g_major_1oct_20261129_080000.wav', audioStart: 1.5);
    expect((j['audio'] as Map)['file'], 'run_g_major_1oct_20261129_080000.wav');
    expect((j['audio'] as Map)['first_sample_s'], 1.5);
    final text = runExportText(j);
    expect(jsonDecode(text), isA<Map>());
    expect(text.length, lessThan(20000));
  });

  test('the settings in the export are the ones grading.json spells, so the file can be compared with the bundle', () {
    final bundled = jsonDecode(File('assets/config/grading.json').readAsStringSync()) as Map<String, dynamic>;
    final out = GradingConfig.fromJsonString(File('assets/config/grading.json').readAsStringSync()).toJson();
    for (final k in bundled.keys.where((k) => !k.startsWith('_'))) {
      expect(out[k], bundled[k], reason: k);
    }
  });
}
