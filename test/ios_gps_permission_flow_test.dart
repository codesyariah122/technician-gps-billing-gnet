import 'package:flutter_test/flutter_test.dart';
import 'package:technician_gps/gps_coordinate.dart';
import 'package:technician_gps/gps_tracking_session.dart';
import 'package:technician_gps/ios_gps_permission_flow.dart';

void main() {
  test(
    'requests foreground then Always only after separate user consent',
    () async {
      final calls = <String>[];
      final flow = IosGpsPermissionFlow(
        isLocationServiceEnabled: () async => true,
        checkWhenInUse: () async {
          calls.add('check-foreground');
          return IosLocationPermissionState.denied;
        },
        requestWhenInUse: () async {
          calls.add('request-foreground');
          return IosLocationPermissionState.granted;
        },
        openAppSettings: () async => calls.add('settings'),
        hasAlwaysPermission: () async => false,
        explainBackgroundAccess: () async {
          calls.add('explain-background');
          return true;
        },
        requestAlways: () async {
          calls.add('request-always');
          return IosLocationPermissionState.granted;
        },
      );

      expect(await flow.requestForUserStartedSharing(), isTrue);
      expect(calls, [
        'check-foreground',
        'request-foreground',
        'explain-background',
        'request-always',
      ]);
    },
  );

  test(
    'declining Always allows foreground sharing without an Always request',
    () async {
      var alwaysRequests = 0;
      final flow = IosGpsPermissionFlow(
        isLocationServiceEnabled: () async => true,
        checkWhenInUse: () async => IosLocationPermissionState.granted,
        requestWhenInUse: () async =>
            fail('Foreground permission already exists.'),
        openAppSettings: () async => fail('No settings path expected.'),
        hasAlwaysPermission: () async => false,
        explainBackgroundAccess: () async => false,
        requestAlways: () async {
          alwaysRequests++;
          return IosLocationPermissionState.granted;
        },
      );

      expect(await flow.requestForUserStartedSharing(), isFalse);
      expect(alwaysRequests, 0);
    },
  );

  test('denied Always permission keeps foreground sharing available', () async {
    final flow = IosGpsPermissionFlow(
      isLocationServiceEnabled: () async => true,
      checkWhenInUse: () async => IosLocationPermissionState.granted,
      requestWhenInUse: () async =>
          fail('Foreground permission already exists.'),
      openAppSettings: () async {},
      hasAlwaysPermission: () async => false,
      explainBackgroundAccess: () async => true,
      requestAlways: () async => IosLocationPermissionState.denied,
    );

    expect(await flow.requestForUserStartedSharing(), isFalse);
  });

  test(
    'restricted foreground permission is not requested repeatedly',
    () async {
      var requests = 0;
      final flow = IosGpsPermissionFlow(
        isLocationServiceEnabled: () async => true,
        checkWhenInUse: () async => IosLocationPermissionState.restricted,
        requestWhenInUse: () async {
          requests++;
          return IosLocationPermissionState.granted;
        },
        openAppSettings: () async {},
        hasAlwaysPermission: () async => false,
        explainBackgroundAccess: () async => false,
        requestAlways: () async => IosLocationPermissionState.denied,
      );

      await expectLater(
        flow.requestForUserStartedSharing(),
        throwsA(isA<IosGpsPermissionFlowException>()),
      );
      expect(requests, 0);
    },
  );

  test(
    'permanently denied foreground permission opens Settings once',
    () async {
      var settingsCalls = 0;
      final flow = IosGpsPermissionFlow(
        isLocationServiceEnabled: () async => true,
        checkWhenInUse: () async =>
            IosLocationPermissionState.permanentlyDenied,
        requestWhenInUse: () async => fail('Do not loop system prompts.'),
        openAppSettings: () async => settingsCalls++,
        hasAlwaysPermission: () async => false,
        explainBackgroundAccess: () async => false,
        requestAlways: () async => IosLocationPermissionState.denied,
      );

      await expectLater(
        flow.requestForUserStartedSharing(),
        throwsA(isA<IosGpsPermissionFlowException>()),
      );
      expect(settingsCalls, 1);
    },
  );

  test('disabled location service prevents all permission requests', () async {
    var requests = 0;
    final flow = IosGpsPermissionFlow(
      isLocationServiceEnabled: () async => false,
      checkWhenInUse: () async {
        requests++;
        return IosLocationPermissionState.denied;
      },
      requestWhenInUse: () async => IosLocationPermissionState.denied,
      openAppSettings: () async {},
      hasAlwaysPermission: () async => false,
      explainBackgroundAccess: () async => false,
      requestAlways: () async => IosLocationPermissionState.denied,
    );

    await expectLater(
      flow.requestForUserStartedSharing(),
      throwsA(isA<IosGpsPermissionFlowException>()),
    );
    expect(requests, 0);
  });

  test(
    'foreground denial prevents session persistence and server start',
    () async {
      final flow = IosGpsPermissionFlow(
        isLocationServiceEnabled: () async => true,
        checkWhenInUse: () async => IosLocationPermissionState.denied,
        requestWhenInUse: () async => IosLocationPermissionState.denied,
        openAppSettings: () async {},
        hasAlwaysPermission: () async => false,
        explainBackgroundAccess: () async =>
            fail('Do not ask Always without foreground access.'),
        requestAlways: () async =>
            fail('Do not request Always without foreground access.'),
      );
      var persisted = false;
      final actions = <String>[];
      final session = GpsTrackingSession(
        sessionId: 'denied-session',
        nextSequence: () => 1,
        ensurePermissions: () async {
          await flow.requestForUserStartedSharing();
        },
        isLocationServiceEnabled: () async => true,
        readLastKnownPosition: () async => null,
        readCurrentPosition: () async => GpsCoordinate(
          latitude: -6.2,
          longitude: 106.8,
          accuracy: 5,
          recordedAt: DateTime.now().toUtc(),
        ),
        watchPositions: Stream<GpsCoordinate>.empty,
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
        throwsA(isA<IosGpsPermissionFlowException>()),
      );

      expect(persisted, isFalse);
      expect(actions, isEmpty);
      expect(session.isSharing, isFalse);
    },
  );
}
