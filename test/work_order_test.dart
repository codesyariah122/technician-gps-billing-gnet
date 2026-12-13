import 'package:flutter_test/flutter_test.dart';
import 'package:technician_gps/features/work_orders/work_order.dart';

void main() {
  test('parses assigned work order and safe customer/ODP coordinates', () {
    final order = WorkOrder.fromJson({
      'id': 17,
      'number': 'WO-20261213-ABC123',
      'title': 'Perbaikan pelanggan',
      'type': 'internet_repair',
      'priority': 'high',
      'status': 'assigned',
      'scheduled_at': '2026-12-13T09:00:00+07:00',
      'customer': {
        'id': 9,
        'name': 'Pelanggan Uji',
        'address': 'Jl. Contoh',
        'installation_point': 'Rumah nomor 1',
        'latitude': '-6.2',
        'longitude': 106.8,
      },
      'odp': {
        'id': 4,
        'name': 'ODP Uji',
        'installation_point': 'Tiang 2',
        'latitude': -7.1,
        'longitude': 107.6,
      },
      'events': [
        {'new_status': 'assigned', 'event_at': '2026-12-13T09:00:00Z'},
      ],
    });

    expect(order.status, 'assigned');
    expect(order.customer?.latitude, -6.2);
    expect(order.odp?.hasCoordinate, isTrue);
    expect(order.events, hasLength(1));
  });

  test('drops missing, non-finite, and out-of-range coordinates', () {
    final invalid = WorkOrderLocation.fromJson({
      'id': 1,
      'latitude': 91,
      'longitude': double.nan,
    });
    final missing = WorkOrderLocation.fromJson(null);

    expect(invalid.hasCoordinate, isFalse);
    expect(invalid.latitude, isNull);
    expect(invalid.longitude, isNull);
    expect(missing.hasCoordinate, isFalse);
  });

  test(
    'mobile lifecycle controls expose only the next valid technician step',
    () {
      expect(nextWorkOrderStatus('assigned'), isNull);
      expect(nextWorkOrderStatus('pending'), isNull);
      expect(nextWorkOrderStatus('accepted'), 'on_the_way');
      expect(nextWorkOrderStatus('on_the_way'), 'arrived');
      expect(nextWorkOrderStatus('arrived'), 'in_progress');
      expect(nextWorkOrderStatus('in_progress'), 'completed');
      expect(nextWorkOrderStatus('completed'), isNull);
      expect(nextWorkOrderStatus('verified'), isNull);
      expect(nextWorkOrderStatus('cancelled'), isNull);
    },
  );
}
