import 'package:flutter_test/flutter_test.dart';
import 'package:technician_gps/technician_gps_api.dart';

void main() {
  test('status request uses the authenticated GPS status endpoint', () async {
    Uri? requestedBase;
    String? requestedToken;
    final api = TechnicianGpsApi(
      loadStatus: (base, token) async {
        requestedBase = base;
        requestedToken = token;
        return {'name': 'Teknisi Uji', 'site': null};
      },
    );

    final response = await api.status(
      Uri.parse('https://billing.example.test'),
      'local-test-token',
    );

    expect(requestedBase?.host, 'billing.example.test');
    expect(requestedToken, 'local-test-token');
    expect(response['site'], isNull);
  });

  test('status API refuses non-HTTPS or credential-bearing origins', () async {
    final api = TechnicianGpsApi(
      loadStatus: (_, _) async => fail('Invalid origin must not send a token.'),
    );

    await expectLater(
      api.status(Uri.parse('http://billing.example.test'), 'local-token'),
      throwsA(isA<TechnicianGpsApiException>()),
    );
    await expectLater(
      api.status(
        Uri.parse('https://user:secret@billing.example.test'),
        'local-token',
      ),
      throwsA(isA<TechnicianGpsApiException>()),
    );
  });
}
