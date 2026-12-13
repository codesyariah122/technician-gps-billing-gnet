import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_map/flutter_map.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
// Flutter 3.50.2 marks this SDK library deprecated, but does not ship the
// suggested material_ui package. Keep using the SDK's supported components.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart' hide ServiceStatus;
import 'package:uuid/uuid.dart';

import 'gps_coordinate.dart';
import 'gps_tracking_session.dart';
import 'features/work_orders/work_order.dart';
import 'features/work_orders/work_order_api.dart';
import 'features/navigation/technician_workspace.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    MaterialApp(
      title: 'GNET Technician GPS',
      theme: ThemeData(
        colorSchemeSeed: const Color(0xff087f73),
        useMaterial3: true,
      ),
      home: const TechnicianApp(),
    ),
  );
}

class TechnicianApp extends StatefulWidget {
  const TechnicianApp({super.key});
  @override
  State<TechnicianApp> createState() => _TechnicianAppState();
}

class _TechnicianAppState extends State<TechnicianApp>
    with WidgetsBindingObserver {
  final storage = const FlutterSecureStorage();
  final email = TextEditingController();
  final password = TextEditingController();
  final server = TextEditingController(
    text: const String.fromEnvironment(
      'BILLING_URL',
      defaultValue: 'https://billing.gnetnetwork.com',
    ),
  );
  String? token;
  String? session;
  String name = '';
  String status = 'Login untuk berbagi lokasi saat bertugas.';
  bool busy = false;
  bool sharing = false;
  bool pendingStop = false;
  int sequence = DateTime.now().millisecondsSinceEpoch;
  GpsCoordinate? position;
  DateTime? lastSent;
  StreamSubscription<ServiceStatus>? serviceStatusSubscription;
  final MapController map = MapController();
  GpsTrackingSession? trackingSession;
  bool gpsEnabled = false;
  final WorkOrderApi workOrderApi = WorkOrderApi();
  List<WorkOrder> workOrders = [];
  Map<String, dynamic> workOrderSummary = {};
  bool workOrdersLoading = false;
  bool workOrdersLoadingMore = false;
  bool hasMoreWorkOrders = false;
  int workOrderPage = 1;
  int workOrderRequestGeneration = 0;
  String? workOrdersError;
  String? siteName;

  String get apiBaseUrl =>
      kReleaseMode ? 'https://billing.gnetnetwork.com' : server.text.trim();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    refreshGpsStatus();
    serviceStatusSubscription = Geolocator.getServiceStatusStream().listen(
      (serviceStatus) {
        if (mounted) {
          setState(() => gpsEnabled = serviceStatus == ServiceStatus.enabled);
        }
      },
      onError: (_) {
        if (mounted) setState(() => gpsEnabled = false);
      },
    );
    restore();
  }

  Future<void> refreshGpsStatus() async {
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (mounted) setState(() => gpsEnabled = enabled);
    } catch (_) {
      if (mounted) setState(() => gpsEnabled = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(refreshGpsStatus());
      unawaited(_refreshPermissionOnResume());
    }
  }

  Future<void> _refreshPermissionOnResume() async {
    if (token == null || trackingSession?.isSharing != true) return;
    final permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever ||
        (Platform.isAndroid && permission != LocationPermission.always)) {
      await trackingSession?.haltLocally();
      if (!mounted) return;
      setState(() {
        sharing = false;
        pendingStop = true;
        status =
            'Izin lokasi dicabut. Pengiriman berhenti; periksa izin lalu tutup sesi.';
      });
    }
  }

  Future<void> retryGpsFix() async {
    await refreshGpsStatus();
    if (!gpsEnabled)
      throw Exception('Aktifkan layanan lokasi HP terlebih dahulu.');
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever ||
        permission == LocationPermission.denied) {
      throw Exception(
        'Izin lokasi belum tersedia. Periksa pengaturan aplikasi.',
      );
    }
    if (mounted)
      setState(() => status = 'Mencari koordinat GPS (maksimal 12 detik)…');
    try {
      final fix = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      if (!mounted) return;
      setState(() {
        position = GpsCoordinate.fromPosition(fix);
        status = 'Koordinat GPS tersedia. Lokasi belum dibagikan.';
      });
    } on TimeoutException {
      throw Exception(
        'GPS belum mendapat koordinat. Coba pindah ke area terbuka lalu ulangi.',
      );
    }
  }

  Future<void> restore() async {
    final saved = await storage.read(key: 'credentials');
    if (saved == null || !mounted) return;
    final data = jsonDecode(saved) as Map<String, dynamic>;
    setState(() {
      token = data['token'];
      name = data['name'];
      email.text = data['email'] ?? '';
      server.text = data['server'];
      session = data['session'];
      pendingStop = session != null;
      status = 'Siap bertugas. Tekan Mulai berbagi untuk mengirim lokasi.';
    });
    // A previous process may have ended while sharing. Explicitly close that session.
    if (pendingStop) {
      await run(stop);
    } else {
      await loadWorkOrders();
    }
  }

  Future<void> save() => storage.write(
    key: 'credentials',
    value: jsonEncode({
      'token': token,
      'name': name,
      'email': email.text.trim(),
      'server': apiBaseUrl,
      'session': session,
    }),
  );

  Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> data,
  ) async {
    final base = Uri.tryParse(apiBaseUrl);
    if (base == null ||
        base.scheme != 'https' ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      throw Exception('Masukkan alamat HTTPS billing yang valid.');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.postUrl(
        Uri.parse(
          '${base.toString().replaceAll(RegExp(r'/$'), '')}/api/technician-gps/$path',
        ),
      );
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.headers.set('Accept', 'application/json');
      if (token != null) request.headers.set('Authorization', 'Bearer $token');
      request.write(jsonEncode(data));
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final body = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 20));
      Map<String, dynamic>? decoded;
      if (body.trim().isNotEmpty) {
        try {
          final value = jsonDecode(body);
          if (value is Map<String, dynamic>) decoded = value;
        } on FormatException {
          decoded = null;
        }
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final message = WorkOrderApiException.messageFor(
          response.statusCode,
          body: decoded,
        );
        if (response.statusCode == 401 || response.statusCode == 403) {
          await _handleAuthenticationFailure(response.statusCode, message);
        }
        throw WorkOrderApiException(response.statusCode, message);
      }
      if (decoded == null) {
        throw const WorkOrderApiException(
          0,
          'Respons server tidak valid. Coba lagi.',
        );
      }
      return decoded;
    } on TimeoutException {
      throw const WorkOrderApiException(
        0,
        'Koneksi melewati batas waktu. Coba lagi.',
      );
    } on SocketException {
      throw const WorkOrderApiException(
        0,
        'Server tidak dapat dijangkau. Periksa koneksi internet.',
      );
    } on HttpException {
      throw const WorkOrderApiException(0, 'Koneksi server gagal. Coba lagi.');
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _handleAuthenticationFailure(int code, String message) async {
    workOrderRequestGeneration++;
    await trackingSession?.haltLocally();
    sharing = false;
    pendingStop = false;
    session = null;
    trackingSession = null;
    workOrders = [];
    workOrderSummary = {};
    workOrderPage = 1;
    hasMoreWorkOrders = false;
    workOrdersLoadingMore = false;
    position = null;
    lastSent = null;
    if (code == 401) {
      token = null;
      siteName = null;
      await storage.delete(key: 'credentials');
    } else {
      await save();
    }
    if (mounted) setState(() => status = message);
  }

  Future<void> _handleWorkOrderFailure(WorkOrderApiException error) async {
    if (error.statusCode == 401) {
      await _handleAuthenticationFailure(401, error.message);
      return;
    }
    if (error.statusCode == 403) {
      workOrderRequestGeneration++;
      workOrders = [];
      workOrderSummary = {};
      workOrderPage = 1;
      hasMoreWorkOrders = false;
      workOrdersLoadingMore = false;
      if (mounted) setState(() => status = error.message);
    }
  }

  Future<void> loadWorkOrders() async {
    if (token == null) return;
    final generation = ++workOrderRequestGeneration;
    if (mounted)
      setState(() {
        workOrdersLoading = true;
        workOrdersError = null;
        workOrderPage = 1;
        hasMoreWorkOrders = false;
        workOrdersLoadingMore = false;
      });
    try {
      final result = await workOrderApi.list(
        Uri.parse(apiBaseUrl),
        token!,
        page: 1,
      );
      final rows = result['data'] as List<dynamic>? ?? const [];
      final technician = result['technician'] as Map<String, dynamic>?;
      if (!mounted || generation != workOrderRequestGeneration) return;
      setState(() {
        workOrders = rows
            .whereType<Map<String, dynamic>>()
            .map(WorkOrder.fromJson)
            .toList();
        workOrderSummary = result['summary'] as Map<String, dynamic>? ?? {};
        siteName = technician?['site_name'] as String?;
        workOrderPage = (result['current_page'] as num?)?.toInt() ?? 1;
        hasMoreWorkOrders =
            workOrderPage <
            ((result['last_page'] as num?)?.toInt() ?? workOrderPage);
      });
    } catch (error) {
      if (error is WorkOrderApiException) await _handleWorkOrderFailure(error);
      if (mounted && generation == workOrderRequestGeneration) {
        setState(() => workOrdersError = error.toString());
      }
    } finally {
      if (mounted && generation == workOrderRequestGeneration) {
        setState(() => workOrdersLoading = false);
      }
    }
  }

  Future<void> loadMoreWorkOrders() async {
    if (token == null || !hasMoreWorkOrders || workOrdersLoadingMore) return;
    final generation = workOrderRequestGeneration;
    setState(() {
      workOrdersLoadingMore = true;
      workOrdersError = null;
    });
    try {
      final result = await workOrderApi.list(
        Uri.parse(apiBaseUrl),
        token!,
        page: workOrderPage + 1,
      );
      if (!mounted || generation != workOrderRequestGeneration) return;
      final rows = result['data'] as List<dynamic>? ?? const [];
      final additions = rows.whereType<Map<String, dynamic>>().map(
        WorkOrder.fromJson,
      );
      final ids = workOrders.map((order) => order.id).toSet();
      setState(() {
        workOrders = [
          ...workOrders,
          ...additions.where((order) => ids.add(order.id)),
        ];
        workOrderPage =
            (result['current_page'] as num?)?.toInt() ?? workOrderPage + 1;
        hasMoreWorkOrders =
            workOrderPage <
            ((result['last_page'] as num?)?.toInt() ?? workOrderPage);
      });
    } catch (error) {
      if (error is WorkOrderApiException) await _handleWorkOrderFailure(error);
      if (mounted && generation == workOrderRequestGeneration) {
        setState(() => workOrdersError = error.toString());
      }
    } finally {
      if (mounted && generation == workOrderRequestGeneration) {
        setState(() => workOrdersLoadingMore = false);
      }
    }
  }

  Future<WorkOrder> loadWorkOrderDetail(WorkOrder order) async {
    if (token == null) throw Exception('Sesi login tidak tersedia.');
    try {
      final result = await workOrderApi.detail(
        Uri.parse(apiBaseUrl),
        token!,
        order.id,
      );
      return WorkOrder.fromJson(result['data'] as Map<String, dynamic>);
    } on WorkOrderApiException catch (error) {
      if (error.statusCode == 404 && mounted) {
        setState(() => workOrders.removeWhere((item) => item.id == order.id));
      }
      await _handleWorkOrderFailure(error);
      rethrow;
    }
  }

  Future<void> acceptWorkOrder(WorkOrder order) async {
    if (token == null) throw Exception('Sesi login tidak tersedia.');
    try {
      await workOrderApi.accept(Uri.parse(apiBaseUrl), token!, order.id);
      await loadWorkOrders();
    } on WorkOrderApiException catch (error) {
      if (error.statusCode == 404 && mounted) {
        setState(() => workOrders.removeWhere((item) => item.id == order.id));
      }
      await _handleWorkOrderFailure(error);
      rethrow;
    }
  }

  Future<void> transitionWorkOrder(
    WorkOrder order,
    String next,
    String? notes,
  ) async {
    if (token == null) throw Exception('Sesi login tidak tersedia.');
    try {
      await workOrderApi.transition(
        Uri.parse(apiBaseUrl),
        token!,
        order.id,
        next,
        notes: notes,
      );
      await loadWorkOrders();
    } on WorkOrderApiException catch (error) {
      if (error.statusCode == 404 && mounted) {
        setState(() => workOrders.removeWhere((item) => item.id == order.id));
      }
      await _handleWorkOrderFailure(error);
      rethrow;
    }
  }

  Future<void> run(Future<void> Function() action) async {
    setState(() => busy = true);
    try {
      await action();
    } catch (error) {
      if (mounted)
        setState(
          () => status = error.toString().replaceFirst('Exception: ', ''),
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> login() async {
    final result = await post('login', {
      'email': email.text.trim(),
      'password': password.text,
    });
    token = result['token'] as String;
    name = result['name'] as String;
    session = null;
    pendingStop = false;
    password.clear();
    await save();
    status = 'Siap bertugas. Lokasi dibagikan hanya selama sesi aktif.';
    await loadWorkOrders();
  }

  Future<void> ensureTrackingPermissions() async {
    if (Platform.isAndroid) {
      final notificationStatus = await Permission.notification.request();
      if (!notificationStatus.isGranted) {
        throw Exception(
          'Izinkan notifikasi agar status berbagi GPS terlihat saat aktif.',
        );
      }
    }
    if (!await Geolocator.isLocationServiceEnabled())
      throw Exception('Aktifkan layanan lokasi HP terlebih dahulu.');
    gpsEnabled = true;
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied)
      permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.deniedForever ||
        (Platform.isAndroid && permission != LocationPermission.always)) {
      await Geolocator.openAppSettings();
      throw Exception(
        'Izinkan lokasi sepanjang waktu di pengaturan aplikasi, lalu kembali dan mulai berbagi lagi.',
      );
    }
    if (permission == LocationPermission.denied) {
      throw Exception('Izinkan akses lokasi untuk mulai berbagi GPS.');
    }
  }

  Future<void> start() async {
    if (pendingStop) await stop();
    session = const Uuid().v4();
    final LocationSettings settings = Platform.isAndroid
        ? AndroidSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: 0,
            intervalDuration: const Duration(seconds: 15),
            foregroundNotificationConfig: const ForegroundNotificationConfig(
              notificationTitle: 'GNET • Berbagi lokasi aktif',
              notificationText:
                  'Lokasi dikirim ke admin billing. Buka aplikasi untuk berhenti.',
              enableWakeLock: true,
            ),
          )
        : AppleSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: 0,
            activityType: ActivityType.otherNavigation,
            pauseLocationUpdatesAutomatically: false,
            showBackgroundLocationIndicator: true,
            allowBackgroundLocationUpdates: true,
          );
    final currentSession = session!;
    late final GpsTrackingSession tracking;
    tracking = GpsTrackingSession(
      sessionId: currentSession,
      nextSequence: () => ++sequence,
      ensurePermissions: ensureTrackingPermissions,
      isLocationServiceEnabled: Geolocator.isLocationServiceEnabled,
      readLastKnownPosition: () async {
        final fix = await Geolocator.getLastKnownPosition();
        return fix == null ? null : GpsCoordinate.fromPosition(fix);
      },
      readCurrentPosition: () async => GpsCoordinate.fromPosition(
        await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 10),
          ),
        ),
      ),
      acquireInitialFix: true,
      watchPositions: () => Geolocator.getPositionStream(
        locationSettings: settings,
      ).map(GpsCoordinate.fromPosition),
      sendUpdate: (payload) => post('update', payload),
      onPosition: (fix) {
        if (mounted) setState(() => position = fix);
      },
      onStatus: (message) {
        if (!mounted) return;
        setState(() {
          status = message;
          lastSent = tracking.lastSent;
        });
      },
      onLocationStreamError: () {
        pendingStop = true;
        sharing = false;
        if (mounted) {
          setState(
            () => status =
                'GPS terhenti. Tekan Berhenti untuk menutup sesi, lalu coba kembali.',
          );
        }
      },
    );
    trackingSession = tracking;
    try {
      await tracking.start(persistSession: save);
      sharing = tracking.isSharing;
      pendingStop = false;
      if (mounted) setState(() {});
    } catch (_) {
      await tracking.haltLocally();
      if (tracking.startRequestSent) {
        pendingStop = true;
        await save();
      } else {
        session = null;
        trackingSession = null;
        await save();
      }
      rethrow;
    }
  }

  Future<void> stop() async {
    sharing = false;
    pendingStop = true;
    final active = trackingSession;
    if (active != null) {
      await active.stop();
    } else if (session != null) {
      await post('update', {
        'action': 'stop',
        'session_id': session,
        'sequence': ++sequence,
      });
    }
    pendingStop = false;
    session = null;
    trackingSession = null;
    lastSent = null;
    await save();
    status = 'Berbagi lokasi berhenti.';
  }

  Future<void> logout() async {
    final active = trackingSession;
    final logoutToken = token;
    final serverStopped = await stopAndLogout(
      haltLocally: () async {
        sharing = false;
        await active?.haltLocally();
      },
      sendStop: () async {
        if (logoutToken != null)
          await workOrderApi.logout(Uri.parse(apiBaseUrl), logoutToken);
      },
      clearLocalCredentials: () => storage.delete(key: 'credentials'),
    );
    token = null;
    session = null;
    pendingStop = false;
    sharing = false;
    trackingSession = null;
    position = null;
    lastSent = null;
    workOrders = [];
    workOrderSummary = {};
    workOrdersError = null;
    siteName = null;
    workOrderPage = 1;
    hasMoreWorkOrders = false;
    status = serverStopped
        ? 'Silakan login kembali.'
        : 'Tracking dihentikan di HP. Stop server belum terkirim, periksa koneksi.';
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    trackingSession?.haltLocally();
    serviceStatusSubscription?.cancel();
    map.dispose();
    email.dispose();
    password.dispose();
    server.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (token != null) {
      return TechnicianWorkspace(
        name: name,
        email: email.text.trim(),
        siteName: siteName,
        gpsEnabled: gpsEnabled,
        sharing: sharing,
        busy: busy,
        status: status,
        position: position,
        lastSent: lastSent,
        workOrders: workOrders,
        workOrderSummary: workOrderSummary,
        workOrdersLoading: workOrdersLoading,
        workOrdersLoadingMore: workOrdersLoadingMore,
        hasMoreWorkOrders: hasMoreWorkOrders,
        workOrdersError: workOrdersError,
        onLoadMoreWorkOrders: loadMoreWorkOrders,
        onRefreshWorkOrders: loadWorkOrders,
        onLoadWorkOrder: loadWorkOrderDetail,
        onStartStopTracking: () => run(sharing || pendingStop ? stop : start),
        onRetryGps: () => run(retryGpsFix),
        onLogout: () => run(logout),
        onAcceptWorkOrder: (order) =>
            _runWorkOrderAction(() => acceptWorkOrder(order)),
        onTransitionWorkOrder: (order, next, notes) =>
            _runWorkOrderAction(() => transitionWorkOrder(order, next, notes)),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('GNET Technician GPS')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(28),
                    gradient: const LinearGradient(
                      colors: [Color(0xffe4f4ec), Color(0xfff7fbf9)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: Column(
                    children: [
                      Image.asset(
                        'assets/gnet_logo.png',
                        height: 132,
                        fit: BoxFit.contain,
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Teknisi selalu terhubung',
                        style: TextStyle(
                          fontSize: 15,
                          color: Color(0xff397466),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: const Color(0xff087f73),
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: const Row(
                          children: [
                            Icon(
                              Icons.location_on_rounded,
                              color: Colors.white,
                              size: 38,
                            ),
                            SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Masuk untuk bertugas',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 20,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  SizedBox(height: 4),
                                  Text(
                                    'Lihat tugas dan bagikan lokasi hanya saat sesi aktif.',
                                    style: TextStyle(color: Color(0xffd9f1e9)),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                if (!kReleaseMode)
                  TextField(
                    controller: server,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'Alamat HTTPS billing',
                    ),
                  ),
                if (kReleaseMode)
                  const ListTile(
                    leading: Icon(Icons.lock_outline),
                    title: Text('GNET Billing'),
                    subtitle: Text('Koneksi HTTPS resmi'),
                  ),
                TextField(
                  controller: email,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'Email'),
                ),
                TextField(
                  controller: password,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Password'),
                ),
                const SizedBox(height: 20),
                Text(status),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: busy ? null : () => run(login),
                  child: Text(busy ? 'Memproses…' : 'Masuk'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _runWorkOrderAction(Future<void> Function() action) async {
    if (mounted) setState(() => busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}
