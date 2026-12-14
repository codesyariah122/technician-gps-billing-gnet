import 'package:flutter_test/flutter_test.dart';
import 'package:technician_gps/features/work_orders/work_order_api.dart';

void main() {
  test('HTTP failures return safe actionable messages', () {
    expect(WorkOrderApiException.messageFor(401), contains('login berakhir'));
    expect(
      WorkOrderApiException.messageFor(403),
      contains('izin Anda telah berubah'),
    );
    expect(
      WorkOrderApiException.messageFor(404),
      contains('tidak lagi ditugaskan'),
    );
    expect(WorkOrderApiException.messageFor(429), contains('Tunggu sebentar'));
    expect(WorkOrderApiException.messageFor(503), contains('Server billing'));
    expect(
      WorkOrderApiException.messageFor(
        422,
        body: {
          'errors': {
            'notes': ['Catatan wajib diisi.'],
          },
        },
      ),
      'Catatan wajib diisi.',
    );
  });

  test(
    'work order page accepts Laravel empty summary array and empty rows',
    () {
      final page = WorkOrderPage.fromJson({
        'data': <dynamic>[],
        'summary': <dynamic>[],
        'technician': {'name': 'Teknisi', 'site_name': 'CMG Cimaung'},
        'current_page': 1,
        'last_page': 1,
      });
      expect(page.items, isEmpty);
      expect(page.summary, isEmpty);
      expect(page.siteName, 'CMG Cimaung');
      expect(page.currentPage, 1);
      expect(page.lastPage, 1);
    },
  );

  test('work order page parses populated rows, summary, and pagination', () {
    final page = WorkOrderPage.fromJson({
      'data': [
        {'id': 9, 'title': 'Perbaikan', 'customer': null, 'odp': null},
      ],
      'summary': {'assigned': 4},
      'technician': {'site_name': null},
      'current_page': 2,
      'last_page': 3,
    });
    expect(page.items.single.id, 9);
    expect(page.summary['assigned'], 4);
    expect(page.siteName, isNull);
    expect(page.currentPage, 2);
    expect(page.lastPage, 3);
  });

  test('malformed non-empty summaries and rows are errors', () {
    expect(
      () => WorkOrderPage.fromJson({
        'data': <dynamic>[],
        'summary': ['assigned'],
      }),
      throwsA(isA<WorkOrderApiException>()),
    );
    expect(
      () => WorkOrderPage.fromJson({
        'data': ['invalid row'],
        'summary': <dynamic>[],
      }),
      throwsA(isA<WorkOrderApiException>()),
    );
  });

  test('mobile API rejects non HTTPS origins before sending a token', () async {
    final api = WorkOrderApi();
    await expectLater(
      api.list(Uri.parse('http://billing.gnetnetwork.com'), 'test-token'),
      throwsA(
        isA<WorkOrderApiException>().having((e) => e.statusCode, 'status', 0),
      ),
    );
  });

  test(
    'pagination requests carry the requested page and bounded page size',
    () {
      final api = WorkOrderApi();
      final uri = api.listUri(
        Uri.parse('https://billing.gnetnetwork.com'),
        page: 3,
        perPage: 20,
      );

      expect(uri.path, '/api/technician/work-orders');
      expect(uri.queryParameters, {'page': '3', 'per_page': '20'});
    },
  );

  test(
    'mobile API rejects origins containing credentials or query parameters',
    () async {
      final api = WorkOrderApi();
      await expectLater(
        api.list(
          Uri.parse('https://user:password@billing.gnetnetwork.com'),
          'test-token',
        ),
        throwsA(isA<WorkOrderApiException>()),
      );
      await expectLater(
        api.list(
          Uri.parse('https://billing.gnetnetwork.com?redirect=other'),
          'test-token',
        ),
        throwsA(isA<WorkOrderApiException>()),
      );
    },
  );
}
