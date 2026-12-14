import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:technician_gps/technician_gps_api.dart';
import 'package:technician_gps/technician_gps_identity.dart';
import 'package:technician_gps/technician_gps_identity_refresh.dart';
import 'package:technician_gps/technician_session_restore.dart';

void main() {
  test('authenticated status refresh replaces the authorized site', () async {
    final resolver = TechnicianGpsSiteResolver()
      ..applyGpsIdentity(
        TechnicianGpsIdentity.fromJson({
          'name': 'Teknisi Uji',
          'site': {'id': 2, 'name': 'Site Lama'},
        }),
      );
    String? name;

    await refreshTechnicianGpsIdentity(
      loadStatus: () async => {
        'name': 'Teknisi Uji',
        'site': {'id': 3, 'name': 'Site Baru'},
      },
      applyIdentity: (identity) {
        name = identity.name;
        resolver.applyGpsIdentity(identity);
      },
      onMalformed: (_) => fail('Response should be valid.'),
      onAuthorizationLost: (_) async => fail('Authorization is valid.'),
      onFailure: (_) => fail('Status should refresh.'),
    );

    expect(name, 'Teknisi Uji');
    expect(resolver.site?.id, 3);
    expect(resolver.site?.name, 'Site Baru');
  });

  test(
    'explicit null status clears site while legacy omission preserves state',
    () async {
      final resolver = TechnicianGpsSiteResolver()
        ..applyGpsIdentity(
          TechnicianGpsIdentity.fromJson({
            'name': 'Teknisi Uji',
            'site': {'id': 2, 'name': 'Site Lama'},
          }),
        );
      var siteUnassignedCallbacks = 0;

      await refreshTechnicianGpsIdentity(
        loadStatus: () async => {'name': 'Teknisi Uji'},
        applyIdentity: resolver.applyGpsIdentity,
        onSiteUnassigned: (_) => siteUnassignedCallbacks++,
        onMalformed: (_) => fail('Legacy response should parse.'),
        onAuthorizationLost: (_) async => fail('Authorization is valid.'),
        onFailure: (_) => fail('Legacy status should be accepted.'),
      );
      expect(resolver.site?.name, 'Site Lama');
      expect(siteUnassignedCallbacks, 0);

      await refreshTechnicianGpsIdentity(
        loadStatus: () async => {'name': 'Teknisi Uji', 'site': null},
        applyIdentity: resolver.applyGpsIdentity,
        onSiteUnassigned: (_) => siteUnassignedCallbacks++,
        onMalformed: (_) => fail('Explicit null is valid.'),
        onAuthorizationLost: (_) async => fail('Authorization is valid.'),
        onFailure: (_) => fail('Status should refresh.'),
      );
      expect(resolver.site, isNull);
      expect(resolver.hasAuthoritativeGpsContext, isTrue);
      expect(siteUnassignedCallbacks, 1);
    },
  );

  for (final code in [401, 403]) {
    test('GPS status $code invalidates the local session and site', () async {
      final resolver = TechnicianGpsSiteResolver()
        ..applyGpsIdentity(
          TechnicianGpsIdentity.fromJson({
            'name': 'Teknisi Uji',
            'site': {'id': 2, 'name': 'CMG Cimaung'},
          }),
        );
      var authorizationLost = false;

      await refreshTechnicianGpsIdentity(
        loadStatus: () async =>
            throw TechnicianGpsApiException(code, 'Sesi tidak lagi berwenang.'),
        applyIdentity: (_) => fail('Unauthorized identity must not apply.'),
        onMalformed: (_) => fail('Error is authorization related.'),
        onAuthorizationLost: (_) async {
          authorizationLost = true;
          resolver.clear();
        },
        onFailure: (_) => fail('Authorization failure must not be transient.'),
      );

      expect(authorizationLost, isTrue);
      expect(resolver.site, isNull);
      expect(resolver.hasAuthoritativeGpsContext, isFalse);
    });
  }

  test(
    'transient status failure preserves known site and does not log out',
    () async {
      final resolver = TechnicianGpsSiteResolver()
        ..applyGpsIdentity(
          TechnicianGpsIdentity.fromJson({
            'name': 'Teknisi Uji',
            'site': {'id': 2, 'name': 'CMG Cimaung'},
          }),
        );
      var authorizationLost = false;
      var failureReported = false;

      await refreshTechnicianGpsIdentity(
        loadStatus: () async =>
            throw const TechnicianGpsApiException(0, 'Koneksi server gagal.'),
        applyIdentity: (_) => fail('Network failure has no identity.'),
        onMalformed: (_) => fail('Error is a network failure.'),
        onAuthorizationLost: (_) async {
          authorizationLost = true;
        },
        onFailure: (_) => failureReported = true,
      );

      expect(authorizationLost, isFalse);
      expect(failureReported, isTrue);
      expect(resolver.site?.name, 'CMG Cimaung');
    },
  );

  test('malformed returned site is cleared and blocks fallback', () async {
    final resolver = TechnicianGpsSiteResolver()
      ..applyGpsIdentity(
        TechnicianGpsIdentity.fromJson({
          'name': 'Teknisi Uji',
          'site': {'id': 2, 'name': 'CMG Cimaung'},
        }),
      );
    var failureReported = false;

    await refreshTechnicianGpsIdentity(
      loadStatus: () async => {
        'name': 'Teknisi Uji',
        'site': {'id': 'bad', 'name': 'Other Site'},
      },
      applyIdentity: (_) => fail('Malformed identity must not apply.'),
      onMalformed: (error) {
        expect(error.hasSiteContext, isTrue);
        resolver.markMalformedGpsSite();
      },
      onAuthorizationLost: (_) async => fail('Authorization is valid.'),
      onFailure: (_) => failureReported = true,
    );

    resolver.applyWorkOrderFallback('Stale Site');
    expect(failureReported, isTrue);
    expect(resolver.site, isNull);
    expect(resolver.hasAuthoritativeGpsContext, isTrue);
  });

  test(
    'latest same-session GPS response wins when the older request finishes last',
    () async {
      final resolver = TechnicianGpsSiteResolver();
      final responseA = Completer<Map<String, dynamic>>();
      final responseB = Completer<Map<String, dynamic>>();
      var latestSequence = 1;
      var currentName = '';

      Future<void> refresh(
        int sequence,
        Future<Map<String, dynamic>> Function() load,
      ) => refreshTechnicianGpsIdentity(
        loadStatus: load,
        applyIdentity: (identity) {
          currentName = identity.name;
          resolver.applyGpsIdentity(identity);
        },
        onMalformed: (_) => fail('Response must be valid.'),
        onAuthorizationLost: (_) async => fail('Authorization is valid.'),
        onFailure: (_) => fail('Response should succeed.'),
        isCurrent: () => true,
        isLatest: () => sequence == latestSequence,
      );

      final requestA = refresh(1, () => responseA.future);
      latestSequence = 2;
      final requestB = refresh(2, () => responseB.future);

      responseB.complete({
        'name': 'Technician B',
        'site': {'id': 22, 'name': 'New Site'},
      });
      await requestB;
      responseA.complete({
        'name': 'Technician A',
        'site': {'id': 11, 'name': 'Old Site'},
      });
      await requestA;

      expect(currentName, 'Technician B');
      expect(resolver.site?.id, 22);
      expect(resolver.site?.name, 'New Site');
    },
  );

  test(
    'obsolete identity response cannot enqueue stale secure storage data',
    () async {
      final guard = TechnicianSessionGeneration();
      final owner = guard.advance();
      final queueStarted = Completer<void>();
      final releaseQueue = Completer<void>();
      var latestSequence = 1;
      String? storedIdentity;
      final writes = <String>[];

      final blocker = guard.persist(owner, () async {
        queueStarted.complete();
        await releaseQueue.future;
      });
      await queueStarted.future;
      final obsoleteWrite = guard.persist(owner, () async {
        storedIdentity = 'old site';
        writes.add(storedIdentity!);
      }, isCurrent: () => latestSequence == 1);
      latestSequence = 2;
      final currentWrite = guard.persist(owner, () async {
        storedIdentity = 'new site';
        writes.add(storedIdentity!);
      }, isCurrent: () => latestSequence == 2);
      releaseQueue.complete();
      await Future.wait([blocker, obsoleteWrite, currentWrite]);

      expect(writes, ['new site']);
      expect(storedIdentity, 'new site');
    },
  );

  test(
    'obsolete transient failure cannot replace newer successful state',
    () async {
      final resolver = TechnicianGpsSiteResolver();
      final responseA = Completer<Map<String, dynamic>>();
      final responseB = Completer<Map<String, dynamic>>();
      var latestSequence = 1;
      var status = 'Ready';

      Future<void> refresh(
        int sequence,
        Future<Map<String, dynamic>> Function() load,
      ) => refreshTechnicianGpsIdentity(
        loadStatus: load,
        applyIdentity: resolver.applyGpsIdentity,
        onMalformed: (_) => fail('Response must be valid.'),
        onAuthorizationLost: (_) async => fail('Authorization is valid.'),
        onFailure: (error) => status = error.toString(),
        isCurrent: () => true,
        isLatest: () => sequence == latestSequence,
      );

      final requestA = refresh(1, () => responseA.future);
      latestSequence = 2;
      final requestB = refresh(2, () => responseB.future);
      responseB.complete({
        'name': 'Technician',
        'site': {'id': 22, 'name': 'New Site'},
      });
      await requestB;
      responseA.completeError(
        const TechnicianGpsApiException(503, 'Temporary network failure'),
      );
      await requestA;

      expect(status, 'Ready');
      expect(resolver.site?.id, 22);
      expect(resolver.site?.name, 'New Site');
    },
  );

  for (final code in [401, 403]) {
    test(
      'same-session GPS status $code remains fail-safe when obsolete',
      () async {
        final responseA = Completer<Map<String, dynamic>>();
        final responseB = Completer<Map<String, dynamic>>();
        var latestSequence = 1;
        var authorizationLosses = 0;

        Future<void> refresh(
          int sequence,
          Future<Map<String, dynamic>> Function() load,
        ) => refreshTechnicianGpsIdentity(
          loadStatus: load,
          applyIdentity: (_) {},
          onMalformed: (_) {},
          onAuthorizationLost: (_) async => authorizationLosses++,
          onFailure: (_) {},
          isCurrent: () => true,
          isLatest: () => sequence == latestSequence,
        );

        final requestA = refresh(1, () => responseA.future);
        latestSequence = 2;
        final requestB = refresh(2, () => responseB.future);
        responseB.complete({'name': 'Technician', 'site': null});
        await requestB;
        responseA.completeError(
          TechnicianGpsApiException(code, 'Authorization lost'),
        );
        await requestA;

        expect(authorizationLosses, 1);
      },
    );
  }

  test(
    'status response completing after logout cannot restore identity',
    () async {
      final guard = TechnicianSessionGeneration();
      final owner = guard.advance();
      final response = Completer<Map<String, dynamic>>();
      final resolver = TechnicianGpsSiteResolver();
      var applied = false;

      final refresh = refreshTechnicianGpsIdentity(
        loadStatus: () => response.future,
        applyIdentity: (identity) {
          applied = true;
          resolver.applyGpsIdentity(identity);
        },
        onMalformed: (_) {},
        onAuthorizationLost: (_) async => fail('stale 401 must be ignored'),
        onFailure: (_) => fail('stale failure must be ignored'),
        isCurrent: () => guard.owns(owner),
      );

      guard.advance(); // Logout invalidates outstanding requests.
      response.complete({
        'name': 'A',
        'site': {'id': 2, 'name': 'Old Site'},
      });
      await refresh;

      expect(applied, isFalse);
      expect(resolver.site, isNull);
    },
  );

  for (final code in [401, 403]) {
    test('stale GPS status $code cannot invalidate the next login', () async {
      final guard = TechnicianSessionGeneration();
      final ownerA = guard.advance();
      final response = Completer<Map<String, dynamic>>();
      var authorizationLosses = 0;

      final refresh = refreshTechnicianGpsIdentity(
        loadStatus: () => response.future,
        applyIdentity: (_) => fail('Authorization error has no identity'),
        onMalformed: (_) {},
        onAuthorizationLost: (_) async => authorizationLosses++,
        onFailure: (_) {},
        isCurrent: () => guard.owns(ownerA),
      );

      guard.advance(); // Technician B has replaced A.
      response.completeError(
        TechnicianGpsApiException(code, 'Authorization failure'),
      );
      await refresh;

      expect(authorizationLosses, 0);
    });
  }
}
