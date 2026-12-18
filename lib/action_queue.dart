import 'dart:async';
import 'dart:collection';

/// Runs player actions (open, close, add to playlist) one at a time, so a
/// request that arrives while another is still running is never lost.
///
/// Latest wins: an action that replaces what is playing (open a new file,
/// close the player) drops every action still waiting, because it would undo
/// them anyway. Adding to the playlist ([replaces] false) waits its turn.
/// The action that is already running always finishes.
class ActionQueue {
  final Queue<_Job> _waiting = Queue<_Job>();
  bool _running = false;

  /// True while an action runs or waits.
  bool get busy => _running || _waiting.isNotEmpty;

  /// Runs [action] after the ones before it. Completes with true when it ran,
  /// false when a later replacing action dropped it before it started; an
  /// error thrown by [action] completes this future with that error.
  Future<bool> run(Future<void> Function() action, {bool replaces = true}) {
    if (replaces) {
      while (_waiting.isNotEmpty) {
        _waiting.removeFirst().done.complete(false);
      }
    }
    final job = _Job(action);
    _waiting.add(job);
    if (!_running) unawaited(_drain());
    return job.done.future;
  }

  Future<void> _drain() async {
    _running = true;
    try {
      while (_waiting.isNotEmpty) {
        final job = _waiting.removeFirst();
        try {
          await job.action();
          job.done.complete(true);
        } catch (e, stack) {
          job.done.completeError(e, stack);
        }
      }
    } finally {
      _running = false;
    }
  }
}

class _Job {
  _Job(this.action);
  final Future<void> Function() action;
  final Completer<bool> done = Completer<bool>();
}
