/// How a hot restart that did not complete ended.
enum RestartFailureKind {
  /// The program did not compile, or `flutter attach` rejected the restart.
  rejected,

  /// The wait ended while the restart was still running.
  timedOut,

  /// Another restart was still running, so this one was not started.
  busy,

  /// The request was refused before a restart started.
  refused,
}

/// Why a hot restart did not complete.
class RestartFailure {
  const RestartFailure(this.message, {required this.kind, this.settled});

  final String message;
  final RestartFailureKind kind;

  /// For [RestartFailureKind.timedOut]: completes with the restart's outcome
  /// once it ends, null when it took effect. Until then the switch stays in
  /// flight and other restarts are refused as [RestartFailureKind.busy].
  final Future<RestartFailure?>? settled;
}
