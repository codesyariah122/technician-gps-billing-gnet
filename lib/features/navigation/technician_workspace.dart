import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../gps_coordinate.dart';
import '../work_orders/work_order.dart';
import '../../user_facing_error.dart';

class TechnicianWorkspace extends StatefulWidget {
  const TechnicianWorkspace({
    required this.name,
    required this.email,
    required this.siteName,
    required this.gpsEnabled,
    required this.sharing,
    required this.busy,
    required this.status,
    required this.position,
    required this.lastSent,
    required this.workOrders,
    required this.workOrderSummary,
    required this.workOrdersLoading,
    required this.workOrdersLoadingMore,
    required this.hasMoreWorkOrders,
    required this.workOrdersError,
    required this.onLoadMoreWorkOrders,
    required this.onRefreshWorkOrders,
    required this.onLoadWorkOrder,
    required this.onStartStopTracking,
    required this.onRetryGps,
    required this.onLogout,
    required this.onAcceptWorkOrder,
    required this.onTransitionWorkOrder,
    super.key,
  });

  final String name;
  final String email;
  final String? siteName;
  final bool gpsEnabled;
  final bool sharing;
  final bool busy;
  final String status;
  final GpsCoordinate? position;
  final DateTime? lastSent;
  final List<WorkOrder> workOrders;
  final Map<String, dynamic> workOrderSummary;
  final bool workOrdersLoading;
  final bool workOrdersLoadingMore;
  final bool hasMoreWorkOrders;
  final String? workOrdersError;
  final Future<void> Function() onRefreshWorkOrders;
  final Future<void> Function() onLoadMoreWorkOrders;
  final Future<WorkOrder> Function(WorkOrder) onLoadWorkOrder;
  final Future<void> Function() onStartStopTracking;
  final Future<void> Function() onRetryGps;
  final Future<void> Function() onLogout;
  final Future<void> Function(WorkOrder) onAcceptWorkOrder;
  final Future<void> Function(WorkOrder, String, String?) onTransitionWorkOrder;

  @override
  State<TechnicianWorkspace> createState() => _TechnicianWorkspaceState();
}

class _TechnicianWorkspaceState extends State<TechnicianWorkspace> {
  int selectedTab = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      _HomePage(widget: widget),
      _OperationalMapPage(widget: widget),
      _WorkOrdersPage(widget: widget),
      _ProfilePage(widget: widget),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('GNET Teknisi'),
        actions: [
          IconButton(
            tooltip: 'Perbarui tugas',
            onPressed: widget.workOrdersLoading
                ? null
                : widget.onRefreshWorkOrders,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: IndexedStack(index: selectedTab, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: selectedTab,
        onDestinationSelected: (index) => setState(() => selectedTab = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.map_outlined),
            selectedIcon: Icon(Icons.map),
            label: 'Peta',
          ),
          NavigationDestination(
            icon: Icon(Icons.assignment_outlined),
            selectedIcon: Icon(Icons.assignment),
            label: 'Tugas',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Profil',
          ),
        ],
      ),
    );
  }
}

class _HomePage extends StatelessWidget {
  const _HomePage({required this.widget});
  final TechnicianWorkspace widget;

  int count(String status) =>
      (widget.workOrderSummary[status] as num?)?.toInt() ??
      widget.workOrders.where((order) => order.status == status).length;

  @override
  Widget build(BuildContext context) {
    final recent = widget.workOrders.take(5).toList();
    return RefreshIndicator(
      onRefresh: widget.onRefreshWorkOrders,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            color: const Color(0xffe7f5ef),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Selamat bertugas,',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    widget.name,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (widget.siteName != null && widget.siteName!.isNotEmpty)
                    Text('Site ${widget.siteName}'),
                  const SizedBox(height: 12),
                  Column(
                    children: [
                      Row(
                        children: [
                          Icon(
                            widget.gpsEnabled ? Icons.gps_fixed : Icons.gps_off,
                            color: widget.gpsEnabled
                                ? Colors.green
                                : Colors.red,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              widget.gpsEnabled
                                  ? 'GPS aktif'
                                  : 'GPS tidak aktif',
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          Icon(
                            widget.sharing
                                ? Icons.cloud_upload
                                : Icons.cloud_off,
                            color: widget.sharing
                                ? Colors.green
                                : Colors.blueGrey,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              widget.sharing
                                  ? 'Berbagi lokasi aktif'
                                  : 'Berbagi lokasi berhenti',
                              softWrap: true,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  if (widget.lastSent != null)
                    Text(
                      'Lokasi terakhir dikirim ${_formatDate(widget.lastSent!)}',
                    ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: widget.busy ? null : widget.onStartStopTracking,
                    icon: Icon(
                      widget.sharing
                          ? Icons.stop_circle_outlined
                          : Icons.play_circle_outline,
                    ),
                    label: Text(
                      widget.sharing
                          ? 'Berhenti berbagi lokasi'
                          : 'Mulai berbagi lokasi',
                      softWrap: true,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(widget.status, softWrap: true),
                  if (widget.position == null && widget.gpsEnabled)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: widget.busy ? null : widget.onRetryGps,
                        icon: const Icon(Icons.my_location),
                        label: const Text('Coba cek GPS'),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (widget.workOrdersError != null)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(widget.workOrdersError!),
              ),
            ),
          const SizedBox(height: 8),
          Text(
            'Ringkasan tugas',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _CountCard(
                label: 'Tugas baru',
                value: count('assigned') + count('pending'),
              ),
              _CountCard(
                label: 'Dalam proses',
                value:
                    count('accepted') +
                    count('on_the_way') +
                    count('arrived') +
                    count('in_progress'),
              ),
              _CountCard(
                label: 'Selesai',
                value: count('completed') + count('verified'),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Penugasan terbaru',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              IconButton(
                onPressed: widget.workOrdersLoading
                    ? null
                    : widget.onRefreshWorkOrders,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          if (widget.workOrdersLoading && widget.workOrders.isEmpty)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(28),
                child: CircularProgressIndicator(),
              ),
            )
          else if (recent.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Belum ada tugas yang ditugaskan. Tarik ke bawah untuk memperbarui.',
                ),
              ),
            )
          else
            ...recent.map(
              (order) => _WorkOrderCard(
                order: order,
                onTap: () =>
                    _showWorkOrder(context, order, widget.onLoadWorkOrder),
              ),
            ),
        ],
      ),
    );
  }
}

class _CountCard extends StatelessWidget {
  const _CountCard({required this.label, required this.value});
  final String label;
  final int value;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 155,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$value',
              style: Theme.of(
                context,
              ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            Text(label),
          ],
        ),
      ),
    ),
  );
}

class _WorkOrdersPage extends StatelessWidget {
  const _WorkOrdersPage({required this.widget});
  final TechnicianWorkspace widget;

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: widget.onRefreshWorkOrders,
    child: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Tugas saya',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            IconButton(
              onPressed: widget.workOrdersLoading
                  ? null
                  : widget.onRefreshWorkOrders,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (widget.workOrdersError != null)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(widget.workOrdersError!),
            ),
          ),
        if (widget.workOrdersLoading && widget.workOrders.isEmpty)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(28),
              child: CircularProgressIndicator(),
            ),
          ),
        if (!widget.workOrdersLoading && widget.workOrders.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('Belum ada Work Order.'),
            ),
          ),
        ...widget.workOrders.map(
          (order) => _WorkOrderCard(
            order: order,
            onTap: () => _showWorkOrder(context, order, widget.onLoadWorkOrder),
            onAccept: order.status == 'assigned'
                ? () => _perform(context, widget.onAcceptWorkOrder(order))
                : null,
            onNext: nextWorkOrderStatus(order.status) == null
                ? null
                : () => _advance(context, order),
          ),
        ),
        if (widget.workOrdersError != null && widget.workOrders.isNotEmpty)
          TextButton.icon(
            onPressed: widget.workOrdersLoadingMore
                ? null
                : widget.onLoadMoreWorkOrders,
            icon: const Icon(Icons.refresh),
            label: const Text('Coba muat tugas lagi'),
          ),
        if (widget.hasMoreWorkOrders)
          OutlinedButton.icon(
            onPressed: widget.workOrdersLoadingMore
                ? null
                : widget.onLoadMoreWorkOrders,
            icon: widget.workOrdersLoadingMore
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.expand_more),
            label: Text(
              widget.workOrdersLoadingMore
                  ? 'Memuat tugas…'
                  : 'Muat tugas lainnya',
            ),
          ),
      ],
    ),
  );

  Future<void> _advance(BuildContext context, WorkOrder order) async {
    final next = nextWorkOrderStatus(order.status);
    if (next == null) return;
    String? notes;
    if (next == 'completed') {
      final controller = TextEditingController();
      notes = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Catatan penyelesaian'),
          content: TextField(
            controller: controller,
            minLines: 3,
            maxLines: 5,
            decoration: const InputDecoration(
              hintText: 'Jelaskan pekerjaan dan hasilnya',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, controller.text.trim()),
              child: const Text('Selesaikan'),
            ),
          ],
        ),
      );
      if (notes == null || notes.trim().isEmpty) return;
    }
    await _perform(context, widget.onTransitionWorkOrder(order, next, notes));
  }

  Future<void> _perform(BuildContext context, Future<void> action) async {
    try {
      await action;
    } catch (error) {
      if (context.mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(userFacingErrorMessage(error))));
    }
  }
}

class _WorkOrderCard extends StatelessWidget {
  const _WorkOrderCard({
    required this.order,
    this.onTap,
    this.onAccept,
    this.onNext,
  });
  final WorkOrder order;
  final VoidCallback? onTap;
  final VoidCallback? onAccept;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(top: 8),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    order.number,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                Chip(label: Text(_statusLabel(order.status))),
              ],
            ),
            Text(order.title, style: Theme.of(context).textTheme.titleMedium),
            Text(
              '${_humanize(order.type)} · Prioritas ${_humanize(order.priority)}',
            ),
            if (order.scheduledAt != null)
              Text('Jadwal ${_formatDate(order.scheduledAt!)}'),
            if (order.customer != null)
              Text('Pelanggan: ${order.customer!.name}'),
            if (order.odp != null) Text('ODP: ${order.odp!.name}'),
            if (onAccept != null || onNext != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: onAccept ?? onNext,
                  child: Text(
                    onAccept != null
                        ? 'Terima tugas'
                        : _nextAction(order.status),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class _OperationalMapPage extends StatefulWidget {
  const _OperationalMapPage({required this.widget});
  final TechnicianWorkspace widget;
  @override
  State<_OperationalMapPage> createState() => _OperationalMapPageState();
}

class _OperationalMapPageState extends State<_OperationalMapPage> {
  final MapController controller = MapController();
  bool showCustomers = true;
  bool showOdps = true;
  bool ready = false;
  bool tileFailed = false;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  List<_MapTarget> get targets {
    final result = <_MapTarget>[];
    if (widget.widget.position case final position?) {
      result.add(
        _MapTarget(
          'Lokasi saya',
          LatLng(position.latitude, position.longitude),
          Icons.my_location,
          Colors.teal,
        ),
      );
    }
    for (final order in widget.widget.workOrders) {
      final customer = order.customer;
      if (showCustomers && customer?.hasCoordinate == true)
        result.add(
          _MapTarget(
            'Pelanggan · ${customer!.name}',
            LatLng(customer.latitude!, customer.longitude!),
            Icons.home_work,
            Colors.blue,
          ),
        );
      final odp = order.odp;
      if (showOdps && odp?.hasCoordinate == true)
        result.add(
          _MapTarget(
            'ODP · ${odp!.name}',
            LatLng(odp.latitude!, odp.longitude!),
            Icons.hub,
            Colors.deepOrange,
          ),
        );
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final initial = widget.widget.position == null
        ? const LatLng(-7.0451, 107.5)
        : LatLng(
            widget.widget.position!.latitude,
            widget.widget.position!.longitude,
          );
    final points = targets;
    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              FlutterMap(
                mapController: controller,
                options: MapOptions(
                  initialCenter: initial,
                  initialZoom: 12,
                  minZoom: 3,
                  maxZoom: 19,
                  onMapReady: () => setState(() => ready = true),
                ),
                children: [
                  TileLayer(
                    urlTemplate:
                        'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'id.gnet.mobile',
                    maxNativeZoom: 19,
                    errorTileCallback: (_, __, ___) {
                      if (mounted && !tileFailed)
                        setState(() => tileFailed = true);
                    },
                  ),
                  MarkerLayer(
                    markers: points
                        .map(
                          (target) => Marker(
                            point: target.point,
                            width: 46,
                            height: 48,
                            child: IconButton(
                              tooltip: target.label,
                              onPressed: () => _focus(target.point),
                              icon: Icon(
                                target.icon,
                                color: target.color,
                                size: 36,
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ],
              ),
              if (tileFailed)
                const Positioned(
                  top: 8,
                  left: 8,
                  right: 8,
                  child: Card(
                    child: Padding(
                      padding: EdgeInsets.all(10),
                      child: Text(
                        'Peta gagal dimuat; GPS tetap dapat berjalan.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
              Positioned(
                top: 10,
                right: 10,
                child: Column(
                  children: [
                    _MapButton(
                      icon: Icons.add,
                      label: 'Perbesar',
                      onPressed: ready ? () => _zoom(1) : null,
                    ),
                    const SizedBox(height: 6),
                    _MapButton(
                      icon: Icons.remove,
                      label: 'Perkecil',
                      onPressed: ready ? () => _zoom(-1) : null,
                    ),
                    const SizedBox(height: 6),
                    _MapButton(
                      icon: Icons.my_location,
                      label: 'Fokus lokasi saya',
                      onPressed: ready && widget.widget.position != null
                          ? () => _focus(initial)
                          : null,
                    ),
                  ],
                ),
              ),
              const Positioned(left: 8, bottom: 8, child: _OsmAttribution()),
            ],
          ),
        ),
        Container(
          color: Theme.of(context).colorScheme.surface,
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                children: [
                  FilterChip(
                    label: const Text('Pelanggan'),
                    selected: showCustomers,
                    onSelected: (value) =>
                        setState(() => showCustomers = value),
                  ),
                  FilterChip(
                    label: const Text('ODP'),
                    selected: showOdps,
                    onSelected: (value) => setState(() => showOdps = value),
                  ),
                ],
              ),
              if (widget.widget.position != null)
                Text(
                  'GPS ${widget.widget.gpsEnabled ? 'aktif' : 'tidak aktif'} · akurasi ±${widget.widget.position!.accuracy.round()} m',
                ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    widget.widget.sharing
                        ? 'Lokasi dibagikan ke admin'
                        : 'Lokasi tidak dibagikan',
                  ),
                  const SizedBox(height: 6),
                  FilledButton(
                    onPressed: widget.widget.busy
                        ? null
                        : widget.widget.onStartStopTracking,
                    child: Text(
                      widget.widget.sharing
                          ? 'Berhenti berbagi'
                          : 'Mulai berbagi',
                    ),
                  ),
                ],
              ),
              if (points.length > 1)
                SizedBox(
                  height: 76,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: points
                        .where((point) => point.label != 'Lokasi saya')
                        .map((target) {
                          final distance = widget.widget.position == null
                              ? null
                              : Distance().as(
                                  LengthUnit.Meter,
                                  LatLng(
                                    widget.widget.position!.latitude,
                                    widget.widget.position!.longitude,
                                  ),
                                  target.point,
                                );
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ActionChip(
                              label: Text(
                                '${target.label}${distance == null ? '' : ' · ${distance < 1000 ? distance.round() : (distance / 1000).toStringAsFixed(1)} ${distance >= 1000 ? 'km' : 'm'}'}',
                              ),
                              onPressed: ready
                                  ? () => _focus(target.point)
                                  : null,
                            ),
                          );
                        })
                        .toList(),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  void _focus(LatLng point) {
    if (ready)
      controller.move(
        point,
        controller.camera.zoom < 14 ? 14 : controller.camera.zoom,
      );
  }

  void _zoom(double delta) {
    final camera = controller.camera;
    controller.move(camera.center, camera.zoom + delta);
  }
}

class _MapTarget {
  const _MapTarget(this.label, this.point, this.icon, this.color);
  final String label;
  final LatLng point;
  final IconData icon;
  final Color color;
}

class _MapButton extends StatelessWidget {
  const _MapButton({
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
    child: IconButton(tooltip: label, onPressed: onPressed, icon: Icon(icon)),
  );
}

class _OsmAttribution extends StatelessWidget {
  const _OsmAttribution();
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: .92),
      borderRadius: BorderRadius.circular(4),
    ),
    child: const Padding(
      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: Text(
        '© OpenStreetMap contributors',
        style: TextStyle(fontSize: 11),
      ),
    ),
  );
}

class _ProfilePage extends StatelessWidget {
  const _ProfilePage({required this.widget});
  final TechnicianWorkspace widget;
  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const CircleAvatar(
                radius: 32,
                child: Icon(Icons.person, size: 36),
              ),
              const SizedBox(height: 14),
              Text(
                widget.name,
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              Text(widget.email),
              const Divider(height: 28),
              _InfoRow(label: 'Peran', value: 'Teknisi GNET'),
              _InfoRow(
                label: 'Site',
                value: widget.siteName ?? 'Belum tersedia',
              ),
              _InfoRow(
                label: 'Status GPS',
                value: widget.gpsEnabled ? 'GPS aktif' : 'GPS tidak aktif',
              ),
              _InfoRow(
                label: 'Berbagi lokasi',
                value: widget.sharing ? 'Aktif' : 'Berhenti',
              ),
              _InfoRow(
                label: 'Update terakhir',
                value: widget.lastSent == null
                    ? 'Belum ada'
                    : _formatDate(widget.lastSent!),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      OutlinedButton.icon(
        onPressed: widget.busy ? null : widget.onLogout,
        icon: const Icon(Icons.logout),
        label: const Text('Keluar dari aplikasi'),
      ),
      const Padding(
        padding: EdgeInsets.all(10),
        child: Text(
          'Lokasi hanya dibagikan saat Anda menekan Mulai berbagi. Berhenti berbagi menghentikan pengiriman lokasi.',
        ),
      ),
    ],
  );
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 125,
          child: Text(label, style: const TextStyle(color: Colors.black54)),
        ),
        Expanded(child: Text(value)),
      ],
    ),
  );
}

Future<void> _showWorkOrder(
  BuildContext context,
  WorkOrder order,
  Future<WorkOrder> Function(WorkOrder) loadDetails,
) async {
  try {
    order = await loadDetails(order);
  } catch (_) {
    if (context.mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Detail Work Order tidak dapat dimuat. Periksa koneksi lalu coba lagi.',
          ),
        ),
      );
    return;
  }
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(order.number, style: Theme.of(context).textTheme.titleLarge),
              Text(order.title, style: Theme.of(context).textTheme.titleMedium),
              Text(
                '${_humanize(order.type)} · ${_humanize(order.priority)} · ${_statusLabel(order.status)}',
              ),
              if (order.scheduledAt != null)
                Text('Jadwal ${_formatDate(order.scheduledAt!)}'),
              const SizedBox(height: 12),
              Text(
                order.description.isEmpty
                    ? 'Tidak ada deskripsi.'
                    : order.description,
              ),
              if (order.customer != null) ...[
                const Divider(),
                Text(
                  'Pelanggan: ${order.customer!.name}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(order.customer!.address),
                Text(order.customer!.installationPoint),
                if (order.customer!.hasCoordinate)
                  _NavigateButton(
                    location: order.customer!,
                    label: 'Navigasi ke pelanggan',
                  ),
              ],
              if (order.odp != null) ...[
                const Divider(),
                Text(
                  'Master ODP: ${order.odp!.name}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(order.odp!.installationPoint),
                if (order.odp!.hasCoordinate)
                  _NavigateButton(
                    location: order.odp!,
                    label: 'Navigasi ke ODP',
                  ),
              ],
              if (order.events.isNotEmpty) ...[
                const Divider(),
                const Text(
                  'Riwayat status',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                ...order.events.map(
                  (event) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _statusLabel(event['new_status'] as String? ?? ''),
                    ),
                    subtitle: Text(
                      '${event['event_at'] ?? ''}${event['notes'] == null ? '' : '\n${event['notes']}'}',
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

class _NavigateButton extends StatelessWidget {
  const _NavigateButton({required this.location, required this.label});
  final WorkOrderLocation location;
  final String label;
  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: () async {
      final coordinates = '${location.latitude},${location.longitude}';
      final uri = Platform.isIOS
          ? Uri.parse('https://maps.apple.com/?daddr=$coordinates')
          : Uri.parse('geo:$coordinates?q=$coordinates');
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
          context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Aplikasi navigasi tidak tersedia.')),
        );
      }
    },
    icon: const Icon(Icons.navigation),
    label: Text(label),
  );
}

String _humanize(String value) => value
    .replaceAll('_', ' ')
    .split(' ')
    .map(
      (word) =>
          word.isEmpty ? word : '${word[0].toUpperCase()}${word.substring(1)}',
    )
    .join(' ');
String _statusLabel(String status) => _humanize(status);
String _nextAction(String status) => switch (status) {
  'accepted' => 'Berangkat',
  'on_the_way' => 'Tiba di lokasi',
  'arrived' => 'Mulai pekerjaan',
  'in_progress' => 'Selesaikan',
  _ => 'Perbarui status',
};
String _formatDate(DateTime value) {
  final local = value.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(local.day)}/${two(local.month)}/${local.year} ${two(local.hour)}:${two(local.minute)}';
}
