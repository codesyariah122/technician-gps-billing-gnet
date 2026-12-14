import 'dart:convert';

/// Owns async work and secure-storage mutations for one authenticated session.
/// Storage operations are serialized so a pending write cannot overtake logout.
class TechnicianSessionGeneration {
  int _generation = 0;
  Future<void> _storageTail = Future<void>.value();

  int get current => _generation;

  int advance() => ++_generation;

  bool owns(int generation) => generation == _generation;

  Future<void> persist(
    int generation,
    Future<void> Function() operation, {
    bool Function()? isCurrent,
  }) {
    final next = _storageTail.catchError((Object _) {}).then((_) async {
      if (owns(generation) && (isCurrent?.call() ?? true)) await operation();
    });
    _storageTail = next.catchError((Object _) {});
    return next;
  }
}

/// Runs the persisted-session restoration sequence used by TechnicianApp.
/// A stale GPS session is closed before authorized work-order/site data refresh.
Future<void> restoreTechnicianSession({
  required Future<String?> Function() readCredentials,
  required void Function(Map<String, dynamic> credentials) applyCredentials,
  required Future<void> Function() closeStaleGpsSession,
  required Future<void> Function() refreshGpsIdentity,
  required Future<void> Function() refreshAuthorizedWorkOrders,
  bool Function()? isCurrent,
}) async {
  final stillCurrent = isCurrent ?? () => true;
  final saved = await readCredentials();
  if (saved == null || !stillCurrent()) return;

  final credentials = jsonDecode(saved) as Map<String, dynamic>;
  applyCredentials(credentials);
  if (!stillCurrent()) return;
  if (credentials['session'] != null) {
    await closeStaleGpsSession();
    if (!stillCurrent()) return;
  }
  await refreshGpsIdentity();
  if (!stillCurrent()) return;
  await refreshAuthorizedWorkOrders();
}
