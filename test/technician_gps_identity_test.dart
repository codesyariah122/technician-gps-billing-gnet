import 'package:flutter_test/flutter_test.dart';
import 'package:technician_gps/technician_gps_identity.dart';

void main() {
  test('parses the assigned site from a GPS login or status identity', () {
    final identity = TechnicianGpsIdentity.fromJson({
      'name': 'Teknisi Uji',
      'site': {'id': 2, 'name': 'CMG Cimaung'},
      'account_active': true,
    });

    expect(identity.name, 'Teknisi Uji');
    expect(identity.hasSiteContext, isTrue);
    expect(identity.site?.id, 2);
    expect(identity.site?.name, 'CMG Cimaung');
  });

  test('explicit null is authoritative and clears a prior site', () {
    final resolver = TechnicianGpsSiteResolver()
      ..applyGpsIdentity(
        TechnicianGpsIdentity.fromJson({
          'name': 'Teknisi Uji',
          'site': {'id': 2, 'name': 'CMG Cimaung'},
        }),
      );

    resolver.applyGpsIdentity(
      TechnicianGpsIdentity.fromJson({'name': 'Teknisi Uji', 'site': null}),
    );
    resolver.applyWorkOrderFallback('Site lama');

    expect(resolver.site, isNull);
    expect(resolver.hasAuthoritativeGpsContext, isTrue);
  });

  test('missing site field remains legacy and permits Work Order fallback', () {
    final resolver = TechnicianGpsSiteResolver();
    final legacy = TechnicianGpsIdentity.fromJson({'name': 'Teknisi Uji'});

    resolver.applyGpsIdentity(legacy);
    resolver.applyWorkOrderFallback('CMG Cimaung');

    expect(legacy.hasSiteContext, isFalse);
    expect(resolver.site?.id, isNull);
    expect(resolver.site?.name, 'CMG Cimaung');
    expect(resolver.hasAuthoritativeGpsContext, isFalse);
  });

  test(
    'authoritative GPS site cannot be overwritten by an older Work Order',
    () {
      final resolver = TechnicianGpsSiteResolver()
        ..applyGpsIdentity(
          TechnicianGpsIdentity.fromJson({
            'name': 'Teknisi Uji',
            'site': {'id': 3, 'name': 'Site Baru'},
          }),
        );

      resolver.applyWorkOrderFallback('Site Lama');

      expect(resolver.site?.id, 3);
      expect(resolver.site?.name, 'Site Baru');
    },
  );

  test('malformed site data becomes unavailable without legacy fallback', () {
    final resolver = TechnicianGpsSiteResolver()
      ..applyGpsIdentity(
        TechnicianGpsIdentity.fromJson({
          'name': 'Teknisi Uji',
          'site': {'id': 2, 'name': 'Site Lama'},
        }),
      );

    try {
      TechnicianGpsIdentity.fromJson({
        'name': 'Teknisi Uji',
        'site': {'id': '2', 'name': 'Site Baru'},
      });
      fail('Malformed site data should be rejected.');
    } on TechnicianGpsIdentityException catch (error) {
      expect(error.hasSiteContext, isTrue);
      resolver.markMalformedGpsSite();
    }

    resolver.applyWorkOrderFallback('Site Lama');
    expect(resolver.site, isNull);
    expect(resolver.hasAuthoritativeGpsContext, isTrue);
  });

  test('legacy fallback is cleared after Work Order access is denied', () {
    final resolver = TechnicianGpsSiteResolver()
      ..applyWorkOrderFallback('CMG Cimaung');

    resolver.clearLegacyFallback();

    expect(resolver.site, isNull);
    expect(resolver.hasAuthoritativeGpsContext, isFalse);
  });
}
