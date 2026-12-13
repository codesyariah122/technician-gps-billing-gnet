class WorkOrder {
  const WorkOrder({
    required this.id,
    required this.number,
    required this.title,
    required this.type,
    required this.priority,
    required this.status,
    required this.description,
    required this.scheduledAt,
    required this.customer,
    required this.odp,
    required this.events,
  });

  factory WorkOrder.fromJson(Map<String, dynamic> json) => WorkOrder(
    id: json['id'] as int,
    number: json['number'] as String? ?? '',
    title: json['title'] as String? ?? '',
    type: json['type'] as String? ?? '',
    priority: json['priority'] as String? ?? 'normal',
    status: json['status'] as String? ?? 'pending',
    description: json['description'] as String? ?? '',
    scheduledAt: DateTime.tryParse(json['scheduled_at'] as String? ?? ''),
    customer: WorkOrderLocation.fromJson(json['customer']),
    odp: WorkOrderLocation.fromJson(json['odp']),
    events: (json['events'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList(growable: false),
  );

  final int id;
  final String number;
  final String title;
  final String type;
  final String priority;
  final String status;
  final String description;
  final DateTime? scheduledAt;
  final WorkOrderLocation? customer;
  final WorkOrderLocation? odp;
  final List<Map<String, dynamic>> events;

  bool get hasCoordinate =>
      customer?.hasCoordinate == true || odp?.hasCoordinate == true;
}

/// UI hint only; the Laravel state machine remains authoritative.
String? nextWorkOrderStatus(String status) => switch (status) {
  'accepted' => 'on_the_way',
  'on_the_way' => 'arrived',
  'arrived' => 'in_progress',
  'in_progress' => 'completed',
  _ => null,
};

class WorkOrderLocation {
  const WorkOrderLocation({
    required this.id,
    required this.name,
    required this.address,
    required this.installationPoint,
    required this.latitude,
    required this.longitude,
  });

  factory WorkOrderLocation.fromJson(dynamic value) {
    if (value is! Map<String, dynamic>) return const WorkOrderLocation.empty();
    return WorkOrderLocation(
      id: value['id'] as int?,
      name: value['name'] as String? ?? '',
      address: value['address'] as String? ?? '',
      installationPoint: value['installation_point'] as String? ?? '',
      latitude: _coordinate(value['latitude'], -90, 90),
      longitude: _coordinate(value['longitude'], -180, 180),
    );
  }

  const WorkOrderLocation.empty()
    : id = null,
      name = '',
      address = '',
      installationPoint = '',
      latitude = null,
      longitude = null;

  final int? id;
  final String name;
  final String address;
  final String installationPoint;
  final double? latitude;
  final double? longitude;

  bool get hasCoordinate => latitude != null && longitude != null;
}

double? _coordinate(dynamic value, double min, double max) {
  final number = value is num ? value.toDouble() : double.tryParse('$value');
  if (number == null || !number.isFinite || number < min || number > max)
    return null;
  return number;
}
