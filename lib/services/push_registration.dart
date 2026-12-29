import 'dart:async';

/// One registration attempt chain per signed-in session. New tokens replace
/// in-flight reads. Each retry asks the SDK for the current token.
class PushRegistration {
  PushRegistration({
    required this.isCurrent,
    required this.authorize,
    required this.getToken,
    required this.save,
    required this.refreshes,
  });

  final bool Function() isCurrent;
  final Future<bool> Function(bool requestPermission) authorize;
  final Future<String?> Function() getToken;
  final Future<void> Function(String token) save;
  final Stream<String> refreshes;
  static const _delays = [1, 2, 4, 8, 15, 30, 60, 120];
  StreamSubscription<String>? _subscription;
  Timer? _timer;
  int _generation = 0;
  bool _stopped = false;
  bool _needsResume = false;

  bool _active(int generation) =>
      !_stopped && _generation == generation && isCurrent();

  Future<void> start() => _attempt(requestPermission: true);

  void resume() {
    if ((_needsResume || _timer?.isActive == true) &&
        !_stopped &&
        isCurrent()) {
      unawaited(_attempt());
    }
  }

  Future<void> _attempt({
    int retry = 0,
    String? refreshed,
    bool requestPermission = false,
  }) async {
    if (_stopped || !isCurrent()) return;
    final generation = ++_generation;
    _timer?.cancel();
    _needsResume = false;
    try {
      final allowed = await authorize(requestPermission);
      if (!_active(generation)) return;
      if (!allowed) {
        // A later resume can pick up permission changed in system settings.
        _needsResume = true;
        return;
      }
      _subscription ??= refreshes.listen(
        (token) => unawaited(_attempt(refreshed: token)),
        onError: (Object _) => unawaited(_attempt()),
      );
      final token =
          refreshed ?? await getToken().timeout(const Duration(seconds: 12));
      if (!_active(generation)) return;
      if (token != null && token.isNotEmpty) {
        await save(token);
        return;
      }
    } catch (_) {
      // Transient APNs, FCM and callable failures share a bounded backoff.
    }
    if (!_active(generation)) return;
    if (retry >= _delays.length) {
      _needsResume = true;
      return;
    }
    _timer = Timer(Duration(seconds: _delays[retry]), () {
      if (_active(generation)) unawaited(_attempt(retry: retry + 1));
    });
  }

  void stop() {
    _stopped = true;
    _timer?.cancel();
    unawaited(_subscription?.cancel());
  }
}
