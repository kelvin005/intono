import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'engine_api.dart';
import 'meter_state.dart' show noteName;
import 'scales/grader.dart';
import 'scales/grading_config.dart';
import 'scales/scale.dart';
import 'scales/scale_run.dart';

/// The developer tools of a run (Kelechi, 2026-11-29; ADR 0013 note): after a run, "Export run (debug)" shares a JSON file with the
/// per-note list, the expected scale and the settings; with "Keep this run's audio" on, also the run's WAV. Debug and profile builds
/// only: main.dart creates an exporter only when `kReleaseMode` is false, and the Kotlin side is a stub in release.
abstract class DebugRunExporter {
  /// A path for a new file inside the app's debug folder (created if needed).
  Future<String> pathFor(String fileName);

  Future<void> writeText(String path, String text);

  /// Deletes every file in the debug folder (a new run starts: last run's export, and its audio, are gone).
  Future<void> clear();

  /// Opens the system share sheet with these files; false if this platform has none (the caller falls back to the clipboard).
  Future<bool> share(List<String> paths);
}

class PlatformDebugRunExporter implements DebugRunExporter {
  PlatformDebugRunExporter([MethodChannel? channel]) : _ch = channel ?? const MethodChannel('intono/audio');

  final MethodChannel _ch;

  @override
  Future<String> pathFor(String fileName) async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/debug_runs');
    await dir.create(recursive: true);
    return '${dir.path}/$fileName';
  }

  @override
  Future<void> writeText(String path, String text) => File(path).writeAsString(text);

  @override
  Future<void> clear() async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/debug_runs');
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  @override
  Future<bool> share(List<String> paths) async {
    try {
      return await _ch.invokeMethod<bool>('debugShare', {'paths': paths}) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

double _r(double v, int digits) => double.parse(v.toStringAsFixed(digits));

Map<String, Object?> _noteJson(Note n) => {
      'start_s': _r(n.tStart, 3),
      'end_s': _r(n.tEnd, 3),
      'midi': n.midiNote,
      'name': noteName(n.midiNote),
      'mean_cents': _r(n.meanCents, 2),
      'median_cents': null, // the engine's note summary carries the mean only (intono.h), no median
      'spread_cents': _r(n.stdCents, 2),
      'frames': n.frameCount,
      'confidence': _r(n.meanConfidence, 3),
      'vibrato_rate_hz': _r(n.vibratoRateHz, 2),
      'vibrato_width_cents': _r(n.vibratoWidthCents, 1),
    };

/// Everything needed to look at a run afterwards: the expected scale, the settings it was graded with, every note the engine reported
/// (with where it fell: before the start gate, in the run, after a restart), the graded alignment and the extras. No audio.
Map<String, Object?> buildRunExport({
  required ScaleDef scale,
  required ScaleResult result,
  required ScaleRun run,
  required GradingConfig config,
  required DateTime startedAt,
  required DateTime endedAt,
  String audioInfo = '',
  String? audioFile,
  double? audioStartS,
  bool shifted = false,
}) {
  final gate = run.gateTime, restart = run.restartTime;
  String role(Note n) {
    if (gate == null || n.tStart < gate - 1e-9) return 'before_start_gate';
    if (restart != null && n.tStart >= restart - 1e-9) return 'after_restart';
    return 'in_run';
  }

  return {
    'format': 1,
    'kind': 'intono debug run export',
    'started_at': startedAt.toUtc().toIso8601String(),
    'ended_at': endedAt.toUtc().toIso8601String(),
    'scale': {
      'id': scale.id,
      'title': scale.title,
      'graded_as': result.scale.id,
      'shifted': shifted,
      'expected': [
        for (var i = 0; i < scale.notes.length; i++)
          {'index': i, 'name': scale.notes[i].name, 'midi': scale.notes[i].midi, 'string': scale.notes[i].string, 'finger': scale.notes[i].finger},
      ],
    },
    'settings': config.toJson(),
    'audio_info': audioInfo,
    'run': {
      'start_gate_s': gate,
      'restart_s': restart,
      'restarted': run.restarted,
      'gate_missed': run.gateMissed,
      'heard': result.heard,
      'not_heard': result.notHeard,
      'bad_run': result.badRun,
      'foreign': result.foreign,
      'wrong': result.wrong,
      'score_percent': _r(result.scorePercent, 1),
      'green': result.green,
      'yellow': result.yellow,
      'red': result.red,
      'missed': result.missed,
    },
    'notes': [for (final n in run.rawNotes) {..._noteJson(n), 'role': role(n)}],
    'graded': [
      for (final g in result.notes)
        {
          'index': g.index,
          'expected': g.expected.name,
          'expected_midi': g.expected.midi,
          'alignment': g.isWrong ? 'wrong' : (g.played == null ? 'missed' : 'matched'),
          'grade': g.isWrong ? 'red' : g.grade.name,
          'cents': g.cents == null ? null : _r(g.cents!, 2),
          'played': g.played == null ? null : _noteJson(g.played!),
          'wrong_note': g.wrong == null ? null : _noteJson(g.wrong!),
        },
    ],
    'extras': [for (final n in result.extras) _noteJson(n)],
    'audio': audioFile == null ? null : {'file': audioFile, 'first_sample_s': audioStartS, 'note': 'note times are on the same clock'},
  };
}

String runExportText(Map<String, Object?> export) => const JsonEncoder.withIndent('  ').convert(export);
