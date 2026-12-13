import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:technician_gps/gps_coordinate.dart';
import 'package:technician_gps/gps_tracking_session.dart';

GpsCoordinate _fix() => GpsCoordinate(
  latitude: -6.2,
  longitude: 106.8,
  accuracy: 4,
  recordedAt: DateTime.now().toUtc(),
);

void main() {
  test(
    'permission failure prevents remote start and location subscription',
    () async {
      final actions = <String>[];
      var persisted = false;
      final positions = StreamController<GpsCoordinate>();
      final session = GpsTrackingSession(
        sessionId: 'test-session',
        nextSequence: () => 1,
        ensurePermissions: () async => throw Exception('permission denied'),
        isLocationServiceEnabled: () async => true,
        readLastKnownPosition: () async => null,
        readCurrentPosition: () async => _fix(),
        watchPositions: () => positions.stream,
        sendUpdate: (payload) async {
          actions.add(payload['action'] as String);
          return {'accepted': true};
        },
        onPosition: (_) {},
        onStatus: (_) {},
        onLocationStreamError: () {},
      );

      await expectLater(
        session.start(persistSession: () async => persisted = true),
        throwsA(isA<Exception>()),
      );

      expect(persisted, isFalse);
      expect(actions, isEmpty);
      expect(session.isSharing, isFalse);
    },
  );

  test(
    'start and stop call the API and stop listening for further GPS fixes',
    () async {
      final actions = <String>[];
      final emitted = <GpsCoordinate>[];
      final positions = StreamController<GpsCoordinate>.broadcast();
      final session = GpsTrackingSession(
        sessionId: 'test-session',
        nextSequence: () => actions.length + 1,
        ensurePermissions: () async {},
        isLocationServiceEnabled: () async => true,
        readLastKnownPosition: () async => null,
        readCurrentPosition: () async => _fix(),
        watchPositions: () => positions.stream,
        sendUpdate: (payload) async {
          actions.add(payload['action'] as String);
          return {'accepted': true};
        },
        onPosition: emitted.add,
        onStatus: (_) {},
        onLocationStreamError: () {},
      );

      await session.start(persistSession: () async {});
      expect(session.isSharing, isTrue);
      expect(actions, ['start']);
      positions.add(_fix());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(emitted, hasLength(1));
      expect(actions, ['start', 'position']);

      await session.stop();
      expect(session.isSharing, isFalse);
      expect(actions.last, 'stop');
      positions.add(_fix());
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(emitted, hasLength(1));
      expect(actions.where((action) => action == 'position'), hasLength(1));
      await positions.close();
    },
  );

  test('retries a failed position upload on the next interval', () async {
    final actions = <String>[];
    final statuses = <String>[];
    var positionAttempts = 0;
    var cachedReads = 0;
    final fix = _fix();
    final positions = StreamController<GpsCoordinate>.broadcast();
    final session = GpsTrackingSession(
      sessionId: 'test-session',
      nextSequence: () => actions.length + positionAttempts + 1,
      ensurePermissions: () async {},
      isLocationServiceEnabled: () async => true,
      readLastKnownPosition: () async {
        cachedReads++;
        return cachedReads == 1 ? null : fix;
      },
      readCurrentPosition: () async => fix,
      watchPositions: () => positions.stream,
      sendUpdate: (payload) async {
        final action = payload['action'] as String;
        actions.add(action);
        if (action == 'position' && ++positionAttempts == 1) {
          throw const SocketException('temporary network failure');
        }
        return {'accepted': true};
      },
      onPosition: (_) {},
      onStatus: statuses.add,
      onLocationStreamError: () {},
      interval: const Duration(milliseconds: 20),
    );

    await session.start(persistSession: () async {});
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(positionAttempts, greaterThanOrEqualTo(2));
    expect(
      statuses,
      contains('Lokasi belum terkirim. Mencoba kembali saat koneksi tersedia.'),
    );
    expect(statuses, contains('Lokasi berhasil dikirim'));
    expect(session.isSharing, isTrue);

    await session.stop();
    await positions.close();
  });

  test(
    'initial GPS fix has a finite timeout and leaves sharing stoppable',
    () async {
      final statuses = <String>[];
      final positions = StreamController<GpsCoordinate>.broadcast();
      final session = GpsTrackingSession(
        sessionId: 'timeout-session',
        nextSequence: () => 1,
        ensurePermissions: () async {},
        isLocationServiceEnabled: () async => true,
        readLastKnownPosition: () async => null,
        readCurrentPosition: () => Completer<GpsCoordinate>().future,
        watchPositions: () => positions.stream,
        sendUpdate: (_) async => {'accepted': true},
        onPosition: (_) {},
        onStatus: statuses.add,
        onLocationStreamError: () {},
        acquireInitialFix: true,
        initialFixTimeout: const Duration(milliseconds: 10),
      );

      await session.start(persistSession: () async {});
      expect(session.isSharing, isTrue);
      expect(
        statuses,
        contains('Koordinat GPS belum tersedia. Mencoba lagi otomatis.'),
      );
      await session.stop();
      await positions.close();
    },
  );

  test(
    'logout halts GPS and clears local credentials when server stop fails',
    () async {
      final events = <String>[];
      final serverStopped = await stopAndLogout(
        haltLocally: () async => events.add('halt'),
        sendStop: () async {
          events.add('server-stop');
          throw const SocketException('offline');
        },
        clearLocalCredentials: () async => events.add('clear-token'),
      );

      expect(serverStopped, isFalse);
      expect(events, ['halt', 'server-stop', 'clear-token']);
    },
  );
}
