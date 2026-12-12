import 'package:geolocator/geolocator.dart';

/// Immutable coordinate snapshot used by the map and REST API payload.
class GpsCoordinate {
  const GpsCoordinate({
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.recordedAt,
  });

  factory GpsCoordinate.fromPosition(Position position) => GpsCoordinate(
    latitude: position.latitude,
    longitude: position.longitude,
    accuracy: position.accuracy,
    recordedAt: position.timestamp,
  );

  final double latitude;
  final double longitude;
  final double accuracy;
  final DateTime recordedAt;

  Map<String, Object> toApiPayload() => {
    'latitude': latitude,
    'longitude': longitude,
    'accuracy': accuracy,
    'recorded_at': recordedAt.toUtc().toIso8601String(),
  };
}
