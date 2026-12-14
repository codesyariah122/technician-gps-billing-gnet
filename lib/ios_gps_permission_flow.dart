enum IosLocationPermissionState {
  granted,
  denied,
  permanentlyDenied,
  restricted,
}

class IosGpsPermissionFlowException implements Exception {
  const IosGpsPermissionFlowException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Requests foreground permission first, then asks separately before Always.
class IosGpsPermissionFlow {
  const IosGpsPermissionFlow({
    required this.isLocationServiceEnabled,
    required this.checkWhenInUse,
    required this.requestWhenInUse,
    required this.openAppSettings,
    required this.hasAlwaysPermission,
    required this.explainBackgroundAccess,
    required this.requestAlways,
  });

  final Future<bool> Function() isLocationServiceEnabled;
  final Future<IosLocationPermissionState> Function() checkWhenInUse;
  final Future<IosLocationPermissionState> Function() requestWhenInUse;
  final Future<void> Function() openAppSettings;
  final Future<bool> Function() hasAlwaysPermission;
  final Future<bool> Function() explainBackgroundAccess;
  final Future<IosLocationPermissionState> Function() requestAlways;

  /// Returns whether Always authorization is available for this session.
  Future<bool> requestForUserStartedSharing() async {
    if (!await isLocationServiceEnabled()) {
      throw const IosGpsPermissionFlowException(
        'Aktifkan layanan lokasi HP terlebih dahulu.',
      );
    }

    var foreground = await checkWhenInUse();
    if (foreground == IosLocationPermissionState.restricted) {
      throw const IosGpsPermissionFlowException(
        'Akses lokasi dibatasi oleh pengaturan perangkat.',
      );
    }
    if (foreground == IosLocationPermissionState.permanentlyDenied) {
      await openAppSettings();
      throw const IosGpsPermissionFlowException(
        'Izinkan akses lokasi saat aplikasi digunakan di Pengaturan.',
      );
    }
    if (foreground == IosLocationPermissionState.denied) {
      foreground = await requestWhenInUse();
      if (foreground == IosLocationPermissionState.permanentlyDenied) {
        await openAppSettings();
      }
      if (foreground != IosLocationPermissionState.granted) {
        throw const IosGpsPermissionFlowException(
          'Izinkan akses lokasi saat aplikasi digunakan untuk mulai berbagi GPS.',
        );
      }
    }

    if (await hasAlwaysPermission()) return true;
    if (!await explainBackgroundAccess()) return false;

    // A denied or restricted Always upgrade still permits foreground sharing.
    return await requestAlways() == IosLocationPermissionState.granted;
  }
}
