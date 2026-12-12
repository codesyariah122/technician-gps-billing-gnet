import 'package:flutter_test/flutter_test.dart';
import 'package:technician_gps/map_provider_config.dart';

void main() {
  test('default tile source and native app identification are configured', () {
    expect(
      MapProviderConfig.tileUrlTemplate,
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
    );
    expect(MapProviderConfig.userAgentPackageName, 'id.gnet.mobile');
  });
}
