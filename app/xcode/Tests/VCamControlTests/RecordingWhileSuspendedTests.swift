import Testing

/// Tests that suspend while recording take turns: the app has one avatar backend, and a test
/// that resumes after another one replaced it would miss its calls. The tests of the controls
/// that run animations go along, since a change through those controls ends a running animation.
@Suite(.serialized)
enum RecordingWhileSuspendedTests {}
