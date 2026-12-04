import 'dart:async';

import 'package:flutter/foundation.dart';

import 'demo.dart';
import 'ids.dart';
import 'pipeline.dart';
import 'store.dart';

enum JobState { waiting, running, done, rejected, failed }

/// One clip waiting for, or through, the pipeline.
class Job {
  Job({required this.uri, required this.meta, required this.pass2Model, this.label = '', this.demo = false}) : id = uuidV7();
  final String id, uri, pass2Model, label;
  final Map<String, Object?> meta;
  final bool demo;
  JobState state = JobState.waiting;

  /// Set when done: the saved delivery's id.
  String? resultId;

  /// Set when rejected or failed: the reason code (reasons.dart) and the phone's words.
  String? code, message, fix, detail;

  String? get bowlerId => meta['bowlerId'] as String?;
  bool get finished => state == JobState.done || state == JobState.rejected || state == JobState.failed;
}

/// Clips are analysed one at a time, in the order the coach gave them (F5). The coach can leave the
/// progress screen and record the next delivery while one runs (A8, FR-M7-11); the phone keeps the run
/// alive with a foreground service. Finishing a run (save, measure, upload) happens here, not in a screen,
/// so it completes even when nobody is watching.
class AnalysisQueue extends ChangeNotifier {
  AnalysisQueue._() {
    Pipeline.instance.addListener(_changed);
  }
  static final instance = AnalysisQueue._();

  final jobs = <Job>[];
  Job? get current => jobs.where((j) => j.state == JobState.running).firstOrNull;
  int get waiting => jobs.where((j) => j.state == JobState.waiting).length;

  /// Unfinished first, then the last few finished ones (for the queue card), newest last.
  List<Job> get visible => jobs.where((j) => !j.demo).toList();

  /// The thresholds the result is judged with (FR-M5-03) and the policy version (FR-M13-01).
  static Map<String, Object?> policy(ScreeningSettings st) =>
      {'minScore': st.minScore, 'maxSpread': st.maxSpread, 'policyVersion': st.version, 'policy': st.gates};

  /// Queues a coach's clip. Everything the result belongs to is written with it, in one save (A3).
  Job add(String uri, {String? bowlerId, String? sessionId, String label = ''}) {
    final st = Store.instance.settings;
    final j = Job(
        uri: uri,
        label: label,
        pass2Model: st.pass2Model,
        meta: {'coachId': Store.instance.account?.id, 'bowlerId': bowlerId, 'sessionId': sessionId, ...policy(st)});
    return _push(j);
  }

  /// The bundled demo clip: kept out of the squad, lists and uploads.
  Job addDemo(String uri) {
    final st = Store.instance.settings;
    return _push(Job(
        uri: uri,
        demo: true,
        label: 'Demo clip',
        pass2Model: st.pass2Model,
        meta: {'coachId': Demo.coachId, 'source': 'Demo clip', 'demo': Demo.tag(), ...policy(st)}));
  }

  Job _push(Job j) {
    jobs.add(j);
    _trim();
    notifyListeners();
    _next();
    return j;
  }

  /// Stops the running clip, or takes a waiting one out of the queue.
  Future<void> cancel(Job j) async {
    if (j.state == JobState.running) {
      await Pipeline.instance.cancel();
    } else if (j.state == JobState.waiting) {
      jobs.remove(j);
      notifyListeners();
    }
  }

  /// Clears a finished job from the queue card.
  void dismiss(Job j) {
    if (j.finished) jobs.remove(j);
    notifyListeners();
  }

  void _trim() {
    final done = jobs.where((j) => j.finished).toList();
    if (done.length > 12) jobs.removeWhere((j) => done.take(done.length - 12).contains(j));
  }

  void _next() {
    final p = Pipeline.instance;
    if (current != null || p.state != RunState.idle) return;
    final j = jobs.where((j) => j.state == JobState.waiting).firstOrNull;
    if (j == null) return;
    j.state = JobState.running;
    notifyListeners();
    unawaited(p.analyze(j.uri, pass2Model: j.pass2Model, meta: j.meta));
  }

  bool _finishing = false;

  Future<void> _changed() async {
    final p = Pipeline.instance, j = current;
    if (j == null || _finishing) {
      notifyListeners();
      return;
    }
    switch (p.state) {
      case RunState.done when p.runId != null:
        _finishing = true;
        try {
          final a = await p.finished();
          if (a != null) {
            if (j.demo) {
              await Demo.replaced(a.id);
            } else {
              // The coach chose to upload every delivery after analysis (their standing confirmation, FR-M7-02).
              final b = Store.instance.bowler(j.bowlerId);
              if (Store.instance.autoUpload && b != null && b.consent) await Store.instance.upload(a);
            }
            j.resultId = a.id;
            j.state = JobState.done;
          } else {
            j.state = JobState.failed;
            j.message = 'The result could not be read.';
          }
        } finally {
          _finishing = false;
        }
      case RunState.rejected || RunState.failed:
        j
          ..state = p.state == RunState.rejected ? JobState.rejected : JobState.failed
          ..code = p.code
          ..message = p.message
          ..fix = p.fix
          ..detail = p.detail;
      case RunState.cancelled:
        jobs.remove(j);
      default:
        notifyListeners();
        return;
    }
    p.reset();
    Store.instance.deliveriesChanged();
    notifyListeners();
    _next();
  }
}
