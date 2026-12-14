import 'features/work_orders/work_order_api.dart';

/// An application-controlled message that is safe to display to the user.
class TechnicianActionException implements Exception {
  const TechnicianActionException(this.message);

  final String message;

  @override
  String toString() => message;
}

String userFacingErrorMessage(Object error) {
  if (error is TechnicianActionException) return error.message;
  if (error is WorkOrderApiException) return error.message;
  return 'Terjadi kesalahan. Periksa koneksi lalu coba lagi.';
}
