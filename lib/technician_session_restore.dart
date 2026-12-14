import 'dart:convert';

/// Runs the persisted-session restoration sequence used by TechnicianApp.
/// A stale GPS session is closed before authorized work-order/site data refresh.
Future<void> restoreTechnicianSession({
  required Future<String?> Function() readCredentials,
  required void Function(Map<String, dynamic> credentials) applyCredentials,
  required Future<void> Function() closeStaleGpsSession,
  required Future<void> Function() refreshAuthorizedWorkOrders,
}) async {
  final saved = await readCredentials();
  if (saved == null) return;

  final credentials = jsonDecode(saved) as Map<String, dynamic>;
  applyCredentials(credentials);
  if (credentials['session'] != null) await closeStaleGpsSession();
  await refreshAuthorizedWorkOrders();
}
