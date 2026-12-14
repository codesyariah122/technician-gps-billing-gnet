import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:technician_gps/features/work_orders/work_order_api.dart';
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
  test('restored session refreshes its authorized assigned site', () async {
    var siteName = 'cached old site';
    var sharing = false;
    var refreshCount = 0;

    await restoreTechnicianSession(
      readCredentials: () async => _credentials(),
      applyCredentials: (_) => sharing = false,
      closeStaleGpsSession: () async => fail('No stale session expected'),
      refreshAuthorizedWorkOrders: () async {
        refreshCount++;
        final page = WorkOrderPage.fromJson(_workOrderResponse('CMG Cimaung'));
        siteName = page.siteName ?? '';
      },
    );

    expect(refreshCount, 1);
    expect(siteName, 'CMG Cimaung');
    expect(sharing, isFalse);
  });

  test(
    'restored session without an assigned site clears the site value',
    () async {
      var siteName = 'cached old site';

      await restoreTechnicianSession(
        readCredentials: () async => _credentials(),
        applyCredentials: (_) {},
        closeStaleGpsSession: () async => fail('No stale session expected'),
        refreshAuthorizedWorkOrders: () async {
          final page = WorkOrderPage.fromJson(_workOrderResponse(null));
          siteName = page.siteName ?? '';
        },
      );

      expect(siteName, isEmpty);
    },
  );

  test(
    'stale GPS session closes before authorized refresh without starting GPS',
    () async {
      final events = <String>[];
      var sharing = false;
      var siteName = '';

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
        refreshAuthorizedWorkOrders: () async {
          events.add('refresh');
          final page = WorkOrderPage.fromJson(
            _workOrderResponse('CMG Cimaung'),
          );
          siteName = page.siteName ?? '';
        },
      );

      expect(events, ['read', 'apply', 'close', 'refresh']);
      expect(events, isNot(contains('start')));
      expect(siteName, 'CMG Cimaung');
      expect(sharing, isFalse);
    },
  );
}
