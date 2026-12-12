// Flutter 3.50.2 still ships this supported UI library; material_ui is not in this SDK.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'gps_coordinate.dart';
import 'map_provider_config.dart';

class TechnicianMap extends StatefulWidget {
  const TechnicianMap({
    required this.controller,
    required this.coordinate,
    required this.gpsEnabled,
    super.key,
    this.tileProvider,
  });

  final MapController controller;
  final GpsCoordinate? coordinate;
  final bool gpsEnabled;

  /// Allows tile failures to be simulated in widget tests without network use.
  final TileProvider? tileProvider;

  @override
  State<TechnicianMap> createState() => _TechnicianMapState();
}

class _TechnicianMapState extends State<TechnicianMap> {
  bool _tileFailed = false;
  bool _mapReady = false;

  @override
  Widget build(BuildContext context) {
    final coordinate = widget.coordinate;
    final point = coordinate == null
        ? null
        : LatLng(coordinate.latitude, coordinate.longitude);

    return Stack(
      fit: StackFit.expand,
      children: [
        FlutterMap(
          mapController: widget.controller,
          options: MapOptions(
            initialCenter: point ?? const LatLng(-7.0451, 107.5),
            initialZoom: point == null ? 11 : 15,
            minZoom: 3,
            maxZoom: 19,
            onMapReady: () => setState(() => _mapReady = true),
          ),
          children: [
            TileLayer(
              urlTemplate: MapProviderConfig.tileUrlTemplate,
              userAgentPackageName: MapProviderConfig.userAgentPackageName,
              maxNativeZoom: 19,
              panBuffer: 1,
              tileProvider: widget.tileProvider,
              errorTileCallback: (_, __, ___) {
                if (!_tileFailed && mounted) {
                  setState(() => _tileFailed = true);
                }
              },
            ),
            if (coordinate != null && point != null && coordinate.accuracy > 0)
              CircleLayer(
                circles: [
                  CircleMarker(
                    point: point,
                    radius: coordinate.accuracy,
                    useRadiusInMeter: true,
                    color: const Color(0x33087f73),
                    borderColor: const Color(0xff087f73),
                    borderStrokeWidth: 1.5,
                  ),
                ],
              ),
            if (point != null)
              MarkerLayer(
                markers: [
                  Marker(
                    point: point,
                    width: 48,
                    height: 48,
                    child: const Icon(
                      Icons.location_on,
                      color: Color(0xff087f73),
                      size: 42,
                      shadows: [Shadow(color: Colors.white, blurRadius: 4)],
                    ),
                  ),
                ],
              ),
          ],
        ),
        if (point == null)
          Center(
            child: Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.max,
                  children: [
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        widget.gpsEnabled
                            ? 'Menunggu koordinat GPS…'
                            : 'Aktifkan GPS perangkat',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (_tileFailed)
          Positioned(
            top: 8,
            left: 8,
            right: 8,
            child: IgnorePointer(
              child: Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: const Padding(
                  padding: EdgeInsets.all(10),
                  child: Text(
                    'Peta gagal dimuat. GPS dan pengiriman lokasi tetap dapat berjalan.',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
          ),
        Positioned(
          top: 12,
          right: 12,
          child: Column(
            children: [
              _MapControl(
                icon: Icons.add,
                label: 'Perbesar peta',
                onPressed: _mapReady ? () => _zoom(1) : null,
              ),
              const SizedBox(height: 8),
              _MapControl(
                icon: Icons.remove,
                label: 'Perkecil peta',
                onPressed: _mapReady ? () => _zoom(-1) : null,
              ),
            ],
          ),
        ),
        const Positioned(left: 8, bottom: 8, child: _OsmAttribution()),
      ],
    );
  }

  void _zoom(double delta) {
    final camera = widget.controller.camera;
    widget.controller.move(camera.center, camera.zoom + delta);
  }
}

class _MapControl extends StatelessWidget {
  const _MapControl({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Material(
    elevation: 3,
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(8),
    child: IconButton(onPressed: onPressed, tooltip: label, icon: Icon(icon)),
  );
}

class _OsmAttribution extends StatelessWidget {
  const _OsmAttribution();

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.92),
      borderRadius: BorderRadius.circular(4),
    ),
    child: const Padding(
      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: Text(
        '© OpenStreetMap contributors',
        style: TextStyle(fontSize: 11, color: Colors.black87),
      ),
    ),
  );
}
