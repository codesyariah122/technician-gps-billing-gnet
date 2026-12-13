import 'dart:async';

import 'gps_coordinate.dart';

/// Coordinates one user-started GPS sharing session, independent of map tiles.
class GpsTrackingSession {
  GpsTrackingSession({
    required this.sessionId,
    required this.nextSequence,
    required this.ensurePermissions,
    required this.isLocationServiceEnabled,
    required this.readLastKnownPosition,
    required this.readCurrentPosition,
    required this.watchPositions,
    required this.sendUpdate,
    required this.onPosition,
    required this.onStatus,
    required this.onLocationStreamError,
    this.interval = const Duration(seconds: 15),
    this.acquireInitialFix = false,
    this.initialFixTimeout = const Duration(seconds: 12),
  });

  final String sessionId;
  final int Function() nextSequence;
  final Future<void> Function() ensurePermissions;
  final Future<bool> Function() isLocationServiceEnabled;
  final Future<GpsCoordinate?> Function() readLastKnownPosition;
  final Future<GpsCoordinate> Function() readCurrentPosition;
  final Stream<GpsCoordinate> Function() watchPositions;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) sendUpdate;
  final void Function(GpsCoordinate) onPosition;
  final void Function(String) onStatus;
  final void Function() onLocationStreamError;
  final Duration interval;
  final bool acquireInitialFix;
  final Duration initialFixTimeout;

  bool isSharing = false;
  bool startRequestSent = false;
  bool sending = false;
  DateTime? lastSent;
  StreamSubscription<GpsCoordinate>? _positionSubscription;
  Timer? _timer;

  Future<void> start({required Future<void> Function() persistSession}) async {
    await ensurePermissions();
    if (!await isLocationServiceEnabled()) {
      throw Exception('Aktifkan layanan lokasi HP terlebih dahulu.');
    }

    await persistSession();
    startRequestSent = true;
    await sendUpdate({
      'action': 'start',
      'session_id': sessionId,
      'sequence': nextSequence(),
    });

    isSharing = true;
    final cached = await readLastKnownPosition();
    if (cached != null) onPosition(cached);
    _positionSubscription = watchPositions().listen(
      (coordinate) {
        if (!isSharing) return;
        onPosition(coordinate);
        unawaited(_sendPosition(coordinate));
      },
      onError: (_) {
        unawaited(_haltAfterLocationError());
      },
    );
    _timer = Timer.periodic(interval, (_) => unawaited(_refreshAndSend()));
    onStatus('Berbagi aktif. Menunggu koordinat GPS…');
    if (cached != null) {
      await _sendPosition(cached);
    } else if (acquireInitialFix) {
      onStatus('Mencari koordinat GPS (maksimal 12 detik)…');
      try {
        final initial = await readCurrentPosition().timeout(initialFixTimeout);
        if (isSharing) {
          onPosition(initial);
          await _sendPosition(initial);
        }
      } on Object {
        if (isSharing) {
          onStatus('Koordinat GPS belum tersedia. Mencoba lagi otomatis.');
        }
      }
    }
  }

  Future<void> _refreshAndSend() async {
    if (!isSharing || sending) return;
    var coordinate = await readLastKnownPosition();
    if (coordinate == null ||
        _isOlderThan(coordinate, const Duration(seconds: 90))) {
      try {
        coordinate = await readCurrentPosition().timeout(
          const Duration(seconds: 10),
        );
      } on TimeoutException {
        return;
      } on Object {
        if (isSharing)
          onStatus(
            'GPS tidak tersedia. Aktifkan layanan lokasi untuk melanjutkan.',
          );
        return;
      }
      if (!isSharing) return;
      onPosition(coordinate);
    }
    await _sendPosition(coordinate);
  }

  Future<void> _sendPosition(GpsCoordinate coordinate) async {
    if (!isSharing ||
        sending ||
        _isOlderThan(coordinate, const Duration(seconds: 90))) {
      return;
    }
    if (lastSent != null &&
        DateTime.now().difference(lastSent!).inSeconds < 10) {
      return;
    }

    sending = true;
    try {
      final response = await sendUpdate({
        'action': 'position',
        'session_id': sessionId,
        'sequence': nextSequence(),
        ...coordinate.toApiPayload(),
      });
      if (isSharing && response['accepted'] == true) {
        lastSent = DateTime.now();
        onStatus('Lokasi berhasil dikirim');
      }
    } catch (_) {
      if (isSharing) {
        onStatus(
          'Lokasi belum terkirim. Mencoba kembali saat koneksi tersedia.',
        );
      }
    } finally {
      sending = false;
    }
  }

  Future<void> stop() async {
    await _halt();
    await sendStop();
  }

  Future<void> sendStop() async {
    await sendUpdate({
      'action': 'stop',
      'session_id': sessionId,
      'sequence': nextSequence(),
    });
  }

  Future<void> haltLocally() => _halt();

  Future<void> _haltAfterLocationError() async {
    await _halt();
    onLocationStreamError();
  }

  Future<void> _halt() async {
    isSharing = false;
    _timer?.cancel();
    _timer = null;
    await _positionSubscription?.cancel();
    _positionSubscription = null;
  }

  bool _isOlderThan(GpsCoordinate coordinate, Duration maxAge) =>
      DateTime.now().difference(coordinate.recordedAt) > maxAge;
}

/// Ends collection before attempting server stop, then always clears local auth.
Future<bool> stopAndLogout({
  required Future<void> Function() haltLocally,
  required Future<void> Function() sendStop,
  required Future<void> Function() clearLocalCredentials,
}) async {
  await haltLocally();
  var serverStopped = true;
  try {
    await sendStop();
  } catch (_) {
    serverStopped = false;
  }
  await clearLocalCredentials();
  return serverStopped;
}
