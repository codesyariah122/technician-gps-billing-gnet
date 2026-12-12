// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:technician_gps/technician_map.dart';

class _FailingTileProvider extends TileProvider {
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      const AssetImage('missing-test-tile.png');
}

void main() {
  testWidgets(
    'keeps map usable and reports tile failure without blocking GPS state',
    (tester) async {
      final controller = MapController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 520,
              child: TechnicianMap(
                controller: controller,
                coordinate: null,
                gpsEnabled: true,
                tileProvider: _FailingTileProvider(),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Menunggu koordinat GPS…'), findsOneWidget);
      expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
      expect(find.byTooltip('Perbesar peta'), findsOneWidget);
      expect(find.byTooltip('Perkecil peta'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(seconds: 1));

      expect(
        find.text(
          'Peta gagal dimuat. GPS dan pengiriman lokasi tetap dapat berjalan.',
        ),
        findsOneWidget,
      );
      expect(find.text('Menunggu koordinat GPS…'), findsOneWidget);
      controller.dispose();
    },
  );
}
