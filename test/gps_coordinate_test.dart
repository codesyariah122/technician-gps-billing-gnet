import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:technician_gps/gps_coordinate.dart';

void main() {
  test(
    'GPS fix keeps latitude/longitude order and serializes timestamp as UTC',
    () {
      final coordinate = GpsCoordinate.fromPosition(
        Position(
          latitude: -6.2,
          longitude: 106.8,
          timestamp: DateTime.utc(2026, 12, 12, 3, 4, 5),
          accuracy: 7.5,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        ),
      );

      expect(coordinate.latitude, -6.2);
      expect(coordinate.longitude, 106.8);
      expect(coordinate.accuracy, 7.5);
      expect(coordinate.toApiPayload(), {
        'latitude': -6.2,
        'longitude': 106.8,
        'accuracy': 7.5,
        'recorded_at': '2026-12-12T03:04:05.000Z',
      });
    },
  );
}
