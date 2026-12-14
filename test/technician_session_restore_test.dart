import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:technician_gps/features/work_orders/work_order_api.dart';
import 'package:technician_gps/technician_gps_identity.dart';
import 'package:technician_gps/technician_session_restore.dart';

Map<String, dynamic> _workOrderResponse(String? siteName) => {
  'data': <dynamic>[],
  'summary': <dynamic>[],
  'technician': {'name': 'Teknisi Uji', 'site_name': siteName},
  'current_page': 1,
  'last_page': 1,
};

String _credentials({String? session}) => jsonEncode({
  'token': 'local-test-token',
  'name': 'Teknisi Uji',
  'email': 'teknisi@example.test',
  'server': 'https://billing.invalid',
  'session': session,
});

void main() {
  test(
    'serialized credentials prevent an in-flight write undoing logout',
    () async {
      final guard = TechnicianSessionGeneration();
      final sessionA = guard.advance();
      final writeStarted = Completer<void>();
      final releaseWrite = Completer<void>();
      String? stored = 'old';

      final delayedWrite = guard.persist(sessionA, () async {
        writeStarted.complete();
        await releaseWrite.future;
        stored = 'technician A';
      });
      await writeStarted.future;
      final logoutGeneration = guard.advance();
      final logoutDelete = guard.persist(logoutGeneration, () async {
        stored = null;
      });
      releaseWrite.complete();
      await Future.wait([delayedWrite, logoutDelete]);

      expect(stored, isNull);
    },
  );

  test(
    'queued old logout cannot delete a replacement login credentials',
    () async {
      final guard = TechnicianSessionGeneration();
      final sessionA = guard.advance();
      final writeStarted = Completer<void>();
      final releaseWrite = Completer<void>();
      String? stored;

      final delayedWrite = guard.persist(sessionA, () async {
        writeStarted.complete();
        await releaseWrite.future;
        stored = 'technician A';
      });
      await writeStarted.future;
      final logoutGeneration = guard.advance();
      final logoutDelete = guard.persist(logoutGeneration, () async {
        stored = null;
      });
      final sessionB = guard.advance();
      final loginWrite = guard.persist(sessionB, () async {
        stored = 'technician B';
      });
      releaseWrite.complete();
      await Future.wait([delayedWrite, logoutDelete, loginWrite]);

      expect(stored, 'technician B');
    },
  );

  test('restored session refreshes its authorized assigned site', () async {
    final siteContext = TechnicianGpsSiteResolver();
    var sharing = false;
    var refreshCount = 0;

    await restoreTechnicianSession(
      readCredentials: () async => _credentials(),
      applyCredentials: (_) => sharing = false,
      closeStaleGpsSession: () async => fail('No stale session expected'),
      refreshGpsIdentity: () async {
        siteContext.applyGpsIdentity(
          TechnicianGpsIdentity.fromJson({
            'name': 'Teknisi Uji',
            'site': {'id': 2, 'name': 'CMG Cimaung'},
          }),
        );
      },
      refreshAuthorizedWorkOrders: () async {
        refreshCount++;
        final page = WorkOrderPage.fromJson(_workOrderResponse('CMG Cimaung'));
        siteContext.applyWorkOrderFallback(page.siteName);
      },
    );

    expect(refreshCount, 1);
    expect(siteContext.site?.name, 'CMG Cimaung');
    expect(siteContext.site?.id, 2);
    expect(sharing, isFalse);
  });

  test(
    'restored session without an assigned site clears the site value',
    () async {
      final siteContext = TechnicianGpsSiteResolver();

      await restoreTechnicianSession(
        readCredentials: () async => _credentials(),
        applyCredentials: (_) {},
        closeStaleGpsSession: () async => fail('No stale session expected'),
        refreshGpsIdentity: () async {
          siteContext.applyGpsIdentity(
            TechnicianGpsIdentity.fromJson({
              'name': 'Teknisi Uji',
              'site': null,
            }),
          );
        },
        refreshAuthorizedWorkOrders: () async {
          final page = WorkOrderPage.fromJson(_workOrderResponse(null));
          siteContext.applyWorkOrderFallback(page.siteName);
        },
      );

      expect(siteContext.site, isNull);
      expect(siteContext.hasAuthoritativeGpsContext, isTrue);
    },
  );

  test(
    'stale GPS session closes before authorized refresh without starting GPS',
    () async {
      final events = <String>[];
      var sharing = false;
      final siteContext = TechnicianGpsSiteResolver();

      await restoreTechnicianSession(
        readCredentials: () async {
          events.add('read');
          return _credentials(session: 'stale-session-id');
        },
        applyCredentials: (credentials) {
          events.add('apply');
          sharing = false;
          expect(credentials['session'], 'stale-session-id');
        },
        closeStaleGpsSession: () async {
          events.add('close');
          sharing = false;
        },
        refreshGpsIdentity: () async {
          events.add('gps-status');
          siteContext.applyGpsIdentity(
            TechnicianGpsIdentity.fromJson({
              'name': 'Teknisi Uji',
              'site': {'id': 2, 'name': 'CMG Cimaung'},
            }),
          );
        },
        refreshAuthorizedWorkOrders: () async {
          events.add('refresh');
          final page = WorkOrderPage.fromJson(
            _workOrderResponse('CMG Cimaung'),
          );
          siteContext.applyWorkOrderFallback(page.siteName);
        },
      );

      expect(events, ['read', 'apply', 'close', 'gps-status', 'refresh']);
      expect(events, isNot(contains('start')));
      expect(events, isNot(contains('permission')));
      expect(siteContext.site?.name, 'CMG Cimaung');
      expect(sharing, isFalse);
    },
  );
}
