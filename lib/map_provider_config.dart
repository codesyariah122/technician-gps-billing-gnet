/// Switchable configuration for the mobile map tile source.
class MapProviderConfig {
  const MapProviderConfig._();

  static const tileUrlTemplate = String.fromEnvironment(
    'OSM_TILE_URL',
    defaultValue: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
  );

  // flutter_map sends this as `flutter_map (id.gnet.mobile)` on native apps.
  static const userAgentPackageName = 'id.gnet.mobile';
}
