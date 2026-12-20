import 'data/remote_models.dart';

// UI-only cues. Snapshots and storage never carry animation state.
class TranscriptMotion {
  final Set<TranscriptMessage> _messages = Set.identity();
  Object? _lastCompletedRun;
  Object? completionEvent;
  Object? liveRun;
  bool replying = false;

  void recordMessage(TranscriptMessage message) => _messages.add(message);

  void replaceMessage(TranscriptMessage previous, TranscriptMessage next) {
    if (_messages.remove(previous)) _messages.add(next);
  }

  bool takeMessage(TranscriptMessage message) => _messages.remove(message);

  void completeRun(Object runKey) {
    if (_lastCompletedRun == runKey) return;
    _lastCompletedRun = runKey;
    completionEvent = Object();
  }

  void discardEntrances() {
    _messages.clear();
  }

  void reset({bool preserveCompletedRun = false}) {
    discardEntrances();
    completionEvent = null;
    liveRun = null;
    replying = false;
    if (!preserveCompletedRun) _lastCompletedRun = null;
  }
}
