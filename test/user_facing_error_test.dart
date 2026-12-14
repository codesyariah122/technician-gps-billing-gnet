import 'package:flutter_test/flutter_test.dart';
import 'package:technician_gps/features/work_orders/work_order_api.dart';
import 'package:technician_gps/user_facing_error.dart';

void main() {
  test('actionable GPS errors remain distinct and user-readable', () {
    expect(
      userFacingErrorMessage(
        const TechnicianActionException(
          'Aktifkan layanan lokasi HP terlebih dahulu.',
        ),
      ),
      'Aktifkan layanan lokasi HP terlebih dahulu.',
    );
    expect(
      userFacingErrorMessage(
        const TechnicianActionException(
          'Izinkan akses lokasi untuk mulai berbagi GPS.',
        ),
      ),
      'Izinkan akses lokasi untuk mulai berbagi GPS.',
    );
    expect(
      userFacingErrorMessage(
        const TechnicianActionException(
          'Izinkan lokasi sepanjang waktu di pengaturan aplikasi.',
        ),
      ),
      'Izinkan lokasi sepanjang waktu di pengaturan aplikasi.',
    );
    expect(
      userFacingErrorMessage(
        const TechnicianActionException(
          'GPS belum mendapat koordinat. Coba pindah ke area terbuka lalu ulangi.',
        ),
      ),
      'GPS belum mendapat koordinat. Coba pindah ke area terbuka lalu ulangi.',
    );
  });

  test('API failures stay actionable and unexpected errors stay sanitized', () {
    expect(
      userFacingErrorMessage(
        const WorkOrderApiException(
          0,
          'Server tidak dapat dijangkau. Periksa koneksi internet.',
        ),
      ),
      'Server tidak dapat dijangkau. Periksa koneksi internet.',
    );
    final message = userFacingErrorMessage(
      StateError('token=secret internal stack details'),
    );
    expect(message, 'Terjadi kesalahan. Periksa koneksi lalu coba lagi.');
    expect(message, isNot(contains('secret')));
    expect(message, isNot(contains('StateError')));
  });
}
