// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:technician_gps/features/navigation/technician_workspace.dart';

Widget _workspace({String? siteName}) => MaterialApp(
  home: TechnicianWorkspace(
    name: 'Teknisi Uji',
    email: 'teknisi@example.com',
    siteName: siteName,
    gpsEnabled: true,
    sharing: false,
    busy: false,
    status: 'Siap',
    position: null,
    lastSent: null,
    workOrders: const [],
    workOrderSummary: const {},
    workOrdersLoading: false,
    workOrdersLoadingMore: false,
    hasMoreWorkOrders: false,
    workOrdersError: null,
    onLoadMoreWorkOrders: () async {},
    onRefreshWorkOrders: () async {},
    onLoadWorkOrder: (_) async => throw StateError('unused'),
    onStartStopTracking: () async {},
    onRetryGps: () async {},
    onLogout: () async {},
    onAcceptWorkOrder: (_) async {},
    onTransitionWorkOrder: (_, __, ___) async {},
  ),
);

void main() {
  testWidgets('Home sharing label and controls fit a 320px screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_workspace());
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Berbagi lokasi berhenti'), findsOneWidget);
    expect(find.text('Mulai berbagi lokasi'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Profile shows authorized site name and missing-site fallback', (
    tester,
  ) async {
    await tester.pumpWidget(_workspace(siteName: 'CMG Cimaung'));
    await tester.tap(find.text('Profil'));
    await tester.pump();
    expect(find.text('CMG Cimaung'), findsOneWidget);

    await tester.pumpWidget(_workspace());
    await tester.tap(find.text('Profil'));
    await tester.pump();
    expect(find.text('Belum tersedia'), findsOneWidget);
  });
}
