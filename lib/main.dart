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
import 'ios_gps_permission_flow.dart';
import 'features/work_orders/work_order.dart';
import 'features/work_orders/work_order_api.dart';
import 'features/navigation/technician_workspace.dart';
import 'technician_session_restore.dart';
import 'technician_gps_api.dart';
import 'technician_gps_identity.dart';
import 'technician_gps_identity_refresh.dart';
import 'user_facing_error.dart';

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
  final TechnicianGpsSiteResolver siteContext = TechnicianGpsSiteResolver();
  final TechnicianGpsApi technicianGpsApi = TechnicianGpsApi();
  final TechnicianSessionGeneration sessionGeneration =
      TechnicianSessionGeneration();
  int gpsIdentityRequestSequence = 0;
  int gpsIdentitySequenceOwner = -1;
  bool backgroundLocationAuthorized = false;
  bool logoutInProgress = false;

  bool _ownsSession(int generation, String? expectedToken) =>
      mounted &&
      !logoutInProgress &&
      sessionGeneration.owns(generation) &&
      token == expectedToken;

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
      if (token != null) unawaited(refreshGpsIdentity());
    }
  }

  Future<void> _refreshPermissionOnResume() async {
    final ownerToken = token;
    final ownerGeneration = sessionGeneration.current;
    if (ownerToken == null ||
        logoutInProgress ||
        trackingSession?.isSharing != true)
      return;
    if (Platform.isIOS) {
      final foregroundPermission = await Permission.locationWhenInUse.status;
      if (!_ownsSession(ownerGeneration, ownerToken)) return;
      if (!foregroundPermission.isGranted) {
        await trackingSession?.haltLocally();
        if (!_ownsSession(ownerGeneration, ownerToken)) return;
        setState(() {
          sharing = false;
          pendingStop = true;
          status =
              'Izin lokasi dicabut. Pengiriman berhenti; periksa izin lalu tutup sesi.';
        });
        return;
      }

      backgroundLocationAuthorized =
          (await Permission.locationAlways.status).isGranted;
      if (!_ownsSession(ownerGeneration, ownerToken)) return;
      if (!backgroundLocationAuthorized && mounted) {
        setState(() {
          status =
              'Berbagi GPS aktif saat aplikasi terbuka. Izin latar belakang belum diaktifkan.';
        });
      }
      return;
    }
    final permission = await Geolocator.checkPermission();
    if (!_ownsSession(ownerGeneration, ownerToken)) return;
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever ||
        (Platform.isAndroid && permission != LocationPermission.always)) {
      await trackingSession?.haltLocally();
      if (!_ownsSession(ownerGeneration, ownerToken)) return;
      setState(() {
        sharing = false;
        pendingStop = true;
        status =
            'Izin lokasi dicabut. Pengiriman berhenti; periksa izin lalu tutup sesi.';
      });
    }
  }

  Future<void> refreshGpsIdentity() async {
    final currentToken = token;
    if (currentToken == null || logoutInProgress) return;
    final generation = sessionGeneration.current;
    if (gpsIdentitySequenceOwner != generation) {
      gpsIdentitySequenceOwner = generation;
      gpsIdentityRequestSequence = 0;
    }
    final requestSequence = ++gpsIdentityRequestSequence;
    bool isLatestRequest() =>
        _ownsSession(generation, currentToken) &&
        gpsIdentitySequenceOwner == generation &&
        gpsIdentityRequestSequence == requestSequence;

    await refreshTechnicianGpsIdentity(
      loadStatus: () =>
          technicianGpsApi.status(Uri.parse(apiBaseUrl), currentToken),
      applyIdentity: (identity) async {
        if (!isLatestRequest()) return;
        setState(() {
          name = identity.name;
          siteContext.applyGpsIdentity(identity);
        });
        await save(generation: generation, isCurrent: isLatestRequest);
      },
      onSiteUnassigned: (_) async {
        if (!isLatestRequest()) return;
        await trackingSession?.haltLocally();
        if (!isLatestRequest()) return;
        setState(() {
          sharing = false;
          pendingStop = false;
          session = null;
          trackingSession = null;
          position = null;
          lastSent = null;
          status = 'Penetapan site tidak aktif. Berbagi GPS dihentikan.';
        });
        await save(generation: generation, isCurrent: isLatestRequest);
      },
      onMalformed: (error) {
        if (error.hasSiteContext && isLatestRequest()) {
          setState(siteContext.markMalformedGpsSite);
        }
      },
      onAuthorizationLost: (error) => _handleGpsAuthorizationLoss(
        error.message,
        expectedGeneration: generation,
        expectedToken: currentToken,
      ),
      onFailure: (error) {
        if (isLatestRequest()) {
          setState(() => status = _safeErrorMessage(error));
        }
      },
      isCurrent: () => _ownsSession(generation, currentToken),
      isLatest: isLatestRequest,
    );
  }

  Future<void> retryGpsFix() async {
    final ownerToken = token;
    final ownerGeneration = sessionGeneration.current;
    if (ownerToken == null || logoutInProgress) return;
    await refreshGpsStatus();
    if (!_ownsSession(ownerGeneration, ownerToken)) return;
    if (!gpsEnabled)
      throw const TechnicianActionException(
        'Aktifkan layanan lokasi HP terlebih dahulu.',
      );
    var permission = await Geolocator.checkPermission();
    if (!_ownsSession(ownerGeneration, ownerToken)) return;
    if (permission == LocationPermission.denied) {
      if (Platform.isIOS) {
        throw const TechnicianActionException(
          'Tekan Mulai berbagi untuk meminta izin lokasi.',
        );
      }
      permission = await Geolocator.requestPermission();
      if (!_ownsSession(ownerGeneration, ownerToken)) return;
    }
    if (permission == LocationPermission.deniedForever ||
        permission == LocationPermission.denied) {
      throw const TechnicianActionException(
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
      if (!_ownsSession(ownerGeneration, ownerToken)) return;
      setState(() {
        position = GpsCoordinate.fromPosition(fix);
        status = 'Koordinat GPS tersedia. Lokasi belum dibagikan.';
      });
    } on TimeoutException {
      throw const TechnicianActionException(
        'GPS belum mendapat koordinat. Coba pindah ke area terbuka lalu ulangi.',
      );
    }
  }

  Future<void> restore() async {
    final initialGeneration = sessionGeneration.current;
    int? restoredGeneration;
    await restoreTechnicianSession(
      readCredentials: () => storage.read(key: 'credentials'),
      applyCredentials: (data) {
        if (!sessionGeneration.owns(initialGeneration) || !mounted) return;
        restoredGeneration = sessionGeneration.advance();
        setState(() {
          token = data['token'];
          name = data['name'];
          email.text = data['email'] ?? '';
          server.text = data['server'];
          session = data['session'];
          siteContext.clear();
          pendingStop = session != null;
          sharing = false;
          status = 'Siap bertugas. Tekan Mulai berbagi untuk mengirim lokasi.';
        });
      },
      closeStaleGpsSession: () => run(stop),
      refreshGpsIdentity: refreshGpsIdentity,
      refreshAuthorizedWorkOrders: loadWorkOrders,
      isCurrent: () => restoredGeneration == null
          ? sessionGeneration.owns(initialGeneration)
          : sessionGeneration.owns(restoredGeneration!),
    );
  }

  Future<void> save({int? generation, bool Function()? isCurrent}) {
    final owner = generation ?? sessionGeneration.current;
    final encoded = jsonEncode({
      'token': token,
      'name': name,
      'email': email.text.trim(),
      'server': apiBaseUrl,
      'session': session,
    });
    return sessionGeneration.persist(
      owner,
      () => storage.write(key: 'credentials', value: encoded),
      isCurrent: isCurrent,
    );
  }

  Future<void> _deleteSavedCredentials(int generation) => sessionGeneration
      .persist(generation, () => storage.delete(key: 'credentials'));

  Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> data, {
    int? ownerGeneration,
    String? ownerToken,
    bool loginRequest = false,
  }) async {
    final generation = ownerGeneration ?? sessionGeneration.current;
    final requestToken = loginRequest ? null : (ownerToken ?? token);
    if (!loginRequest && !_ownsSession(generation, requestToken)) {
      throw const TechnicianActionException('Sesi login telah berubah.');
    }
    final base = Uri.tryParse(apiBaseUrl);
    if (base == null ||
        base.scheme != 'https' ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      throw const TechnicianActionException(
        'Masukkan alamat HTTPS billing yang valid.',
      );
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
      if (requestToken != null) {
        request.headers.set('Authorization', 'Bearer $requestToken');
      }
      request.write(jsonEncode(data));
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final body = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 20));
      if (!loginRequest && !_ownsSession(generation, requestToken)) {
        throw const TechnicianActionException('Sesi login telah berubah.');
      }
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
        if (!loginRequest &&
            (response.statusCode == 401 || response.statusCode == 403) &&
            _ownsSession(generation, requestToken)) {
          await _handleAuthenticationFailure(
            response.statusCode,
            message,
            expectedGeneration: generation,
            expectedToken: requestToken,
          );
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

  Future<void> _handleAuthenticationFailure(
    int code,
    String message, {
    required int expectedGeneration,
    required String? expectedToken,
  }) async {
    if (!_ownsSession(expectedGeneration, expectedToken)) return;
    final invalidatedGeneration = sessionGeneration.advance();
    workOrderRequestGeneration++;
    await trackingSession?.haltLocally();
    if (!sessionGeneration.owns(invalidatedGeneration)) return;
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
      siteContext.clear();
      await _deleteSavedCredentials(invalidatedGeneration);
    } else {
      siteContext.clear();
      await save(generation: invalidatedGeneration);
    }
    if (mounted && sessionGeneration.owns(invalidatedGeneration)) {
      setState(() => status = message);
    }
  }

  Future<void> _handleGpsAuthorizationLoss(
    String message, {
    required int expectedGeneration,
    required String? expectedToken,
  }) async {
    if (!_ownsSession(expectedGeneration, expectedToken)) return;
    final invalidatedGeneration = sessionGeneration.advance();
    workOrderRequestGeneration++;
    await trackingSession?.haltLocally();
    if (!sessionGeneration.owns(invalidatedGeneration)) return;
    sharing = false;
    pendingStop = false;
    session = null;
    trackingSession = null;
    token = null;
    position = null;
    lastSent = null;
    siteContext.clear();
    workOrders = [];
    workOrderSummary = {};
    workOrderPage = 1;
    hasMoreWorkOrders = false;
    workOrdersLoadingMore = false;
    await _deleteSavedCredentials(invalidatedGeneration);
    if (mounted && sessionGeneration.owns(invalidatedGeneration)) {
      setState(() => status = message);
    }
  }

  Future<void> _handleWorkOrderFailure(
    WorkOrderApiException error, {
    required int expectedGeneration,
    required String? expectedToken,
  }) async {
    if (!_ownsSession(expectedGeneration, expectedToken)) return;
    if (error.statusCode == 401) {
      await _handleAuthenticationFailure(
        401,
        error.message,
        expectedGeneration: expectedGeneration,
        expectedToken: expectedToken,
      );
      return;
    }
    if (error.statusCode == 403) {
      workOrderRequestGeneration++;
      workOrders = [];
      workOrderSummary = {};
      workOrderPage = 1;
      hasMoreWorkOrders = false;
      workOrdersLoadingMore = false;
      siteContext.clearLegacyFallback();
      if (mounted) setState(() => status = error.message);
    }
  }

  Future<void> loadWorkOrders() async {
    if (token == null || logoutInProgress) return;
    final requestToken = token!;
    final sessionOwner = sessionGeneration.current;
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
        requestToken,
        page: 1,
      );
      final page = WorkOrderPage.fromJson(result);
      if (!_ownsSession(sessionOwner, requestToken) ||
          generation != workOrderRequestGeneration)
        return;
      setState(() {
        workOrders = page.items;
        workOrderSummary = page.summary;
        siteContext.applyWorkOrderFallback(page.siteName);
        workOrderPage = page.currentPage;
        hasMoreWorkOrders = page.currentPage < page.lastPage;
      });
    } catch (error) {
      if (!_ownsSession(sessionOwner, requestToken) ||
          generation != workOrderRequestGeneration)
        return;
      if (error is WorkOrderApiException) {
        await _handleWorkOrderFailure(
          error,
          expectedGeneration: sessionOwner,
          expectedToken: requestToken,
        );
      }
      if (_ownsSession(sessionOwner, requestToken) &&
          generation == workOrderRequestGeneration) {
        setState(() => workOrdersError = _safeErrorMessage(error));
      }
    } finally {
      if (mounted && generation == workOrderRequestGeneration) {
        setState(() => workOrdersLoading = false);
      }
    }
  }

  Future<void> loadMoreWorkOrders() async {
    if (token == null ||
        logoutInProgress ||
        !hasMoreWorkOrders ||
        workOrdersLoadingMore)
      return;
    final requestToken = token!;
    final sessionOwner = sessionGeneration.current;
    final generation = workOrderRequestGeneration;
    setState(() {
      workOrdersLoadingMore = true;
      workOrdersError = null;
    });
    try {
      final result = await workOrderApi.list(
        Uri.parse(apiBaseUrl),
        requestToken,
        page: workOrderPage + 1,
      );
      if (!_ownsSession(sessionOwner, requestToken) ||
          generation != workOrderRequestGeneration)
        return;
      final page = WorkOrderPage.fromJson(result);
      final additions = page.items;
      final ids = workOrders.map((order) => order.id).toSet();
      setState(() {
        workOrders = [
          ...workOrders,
          ...additions.where((order) => ids.add(order.id)),
        ];
        workOrderPage = page.currentPage;
        hasMoreWorkOrders = page.currentPage < page.lastPage;
      });
    } catch (error) {
      if (!_ownsSession(sessionOwner, requestToken) ||
          generation != workOrderRequestGeneration)
        return;
      if (error is WorkOrderApiException) {
        await _handleWorkOrderFailure(
          error,
          expectedGeneration: sessionOwner,
          expectedToken: requestToken,
        );
      }
      if (_ownsSession(sessionOwner, requestToken) &&
          generation == workOrderRequestGeneration) {
        setState(() => workOrdersError = _safeErrorMessage(error));
      }
    } finally {
      if (mounted && generation == workOrderRequestGeneration) {
        setState(() => workOrdersLoadingMore = false);
      }
    }
  }

  Future<WorkOrder> loadWorkOrderDetail(WorkOrder order) async {
    if (token == null) {
      throw const TechnicianActionException('Sesi login tidak tersedia.');
    }
    final requestToken = token!;
    final sessionOwner = sessionGeneration.current;
    try {
      final result = await workOrderApi.detail(
        Uri.parse(apiBaseUrl),
        requestToken,
        order.id,
      );
      if (!_ownsSession(sessionOwner, requestToken)) {
        throw const TechnicianActionException('Sesi login telah berubah.');
      }
      return WorkOrder.fromJson(result['data'] as Map<String, dynamic>);
    } on WorkOrderApiException catch (error) {
      if (!_ownsSession(sessionOwner, requestToken)) rethrow;
      if (error.statusCode == 404 && mounted) {
        setState(() => workOrders.removeWhere((item) => item.id == order.id));
      }
      await _handleWorkOrderFailure(
        error,
        expectedGeneration: sessionOwner,
        expectedToken: requestToken,
      );
      rethrow;
    }
  }

  Future<void> acceptWorkOrder(WorkOrder order) async {
    if (token == null) {
      throw const TechnicianActionException('Sesi login tidak tersedia.');
    }
    final requestToken = token!;
    final sessionOwner = sessionGeneration.current;
    try {
      await workOrderApi.accept(Uri.parse(apiBaseUrl), requestToken, order.id);
      if (!_ownsSession(sessionOwner, requestToken)) return;
      await loadWorkOrders();
    } on WorkOrderApiException catch (error) {
      if (!_ownsSession(sessionOwner, requestToken)) rethrow;
      if (error.statusCode == 404 && mounted) {
        setState(() => workOrders.removeWhere((item) => item.id == order.id));
      }
      await _handleWorkOrderFailure(
        error,
        expectedGeneration: sessionOwner,
        expectedToken: requestToken,
      );
      rethrow;
    }
  }

  Future<void> transitionWorkOrder(
    WorkOrder order,
    String next,
    String? notes,
  ) async {
    if (token == null) {
      throw const TechnicianActionException('Sesi login tidak tersedia.');
    }
    final requestToken = token!;
    final sessionOwner = sessionGeneration.current;
    try {
      await workOrderApi.transition(
        Uri.parse(apiBaseUrl),
        requestToken,
        order.id,
        next,
        notes: notes,
      );
      if (!_ownsSession(sessionOwner, requestToken)) return;
      await loadWorkOrders();
    } on WorkOrderApiException catch (error) {
      if (!_ownsSession(sessionOwner, requestToken)) rethrow;
      if (error.statusCode == 404 && mounted) {
        setState(() => workOrders.removeWhere((item) => item.id == order.id));
      }
      await _handleWorkOrderFailure(
        error,
        expectedGeneration: sessionOwner,
        expectedToken: requestToken,
      );
      rethrow;
    }
  }

  Future<void> run(Future<void> Function() action) async {
    setState(() => busy = true);
    final operation = action();
    final ownerGeneration = sessionGeneration.current;
    try {
      await operation;
    } catch (error) {
      if (mounted && sessionGeneration.owns(ownerGeneration)) {
        setState(() => status = _safeErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String _safeErrorMessage(Object error) => userFacingErrorMessage(error);

  Future<void> login() async {
    logoutInProgress = false;
    final generation = sessionGeneration.advance();
    workOrderRequestGeneration++;
    final result = await post(
      'login',
      {'email': email.text.trim(), 'password': password.text},
      ownerGeneration: generation,
      ownerToken: null,
      loginRequest: true,
    );
    if (!mounted || !sessionGeneration.owns(generation)) return;
    final identity = TechnicianGpsIdentity.fromJson(result);
    final rawToken = result['token'];
    if (rawToken is! String || rawToken.isEmpty) {
      throw const TechnicianGpsIdentityException(
        'Respons login tidak valid. Silakan coba lagi.',
      );
    }
    await trackingSession?.haltLocally();
    if (!mounted || !sessionGeneration.owns(generation)) return;
    token = rawToken;
    name = identity.name;
    siteContext.clear();
    siteContext.applyGpsIdentity(identity);
    session = null;
    pendingStop = false;
    password.clear();
    await save(generation: generation);
    if (!_ownsSession(generation, rawToken)) return;
    status = 'Siap bertugas. Lokasi dibagikan hanya selama sesi aktif.';
    await loadWorkOrders();
  }

  Future<void> ensureTrackingPermissions() async {
    if (Platform.isAndroid) {
      final notificationStatus = await Permission.notification.request();
      if (!notificationStatus.isGranted) {
        throw const TechnicianActionException(
          'Izinkan notifikasi agar status berbagi GPS terlihat saat aktif.',
        );
      }
    }
    if (!await Geolocator.isLocationServiceEnabled())
      throw const TechnicianActionException(
        'Aktifkan layanan lokasi HP terlebih dahulu.',
      );
    gpsEnabled = true;
    if (Platform.isIOS) {
      final flow = IosGpsPermissionFlow(
        isLocationServiceEnabled: Geolocator.isLocationServiceEnabled,
        checkWhenInUse: () async =>
            _iosPermissionState(await Permission.locationWhenInUse.status),
        requestWhenInUse: () async =>
            _iosPermissionState(await Permission.locationWhenInUse.request()),
        openAppSettings: () async {
          await Geolocator.openAppSettings();
        },
        hasAlwaysPermission: () async =>
            (await Permission.locationAlways.status).isGranted,
        explainBackgroundAccess: _confirmIosBackgroundAccess,
        requestAlways: () async =>
            _iosPermissionState(await Permission.locationAlways.request()),
      );
      backgroundLocationAuthorized = await flow.requestForUserStartedSharing();
      return;
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied)
      permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.deniedForever ||
        (Platform.isAndroid && permission != LocationPermission.always)) {
      await Geolocator.openAppSettings();
      throw const TechnicianActionException(
        'Izinkan lokasi sepanjang waktu di pengaturan aplikasi, lalu kembali dan mulai berbagi lagi.',
      );
    }
    if (permission == LocationPermission.denied) {
      throw const TechnicianActionException(
        'Izinkan akses lokasi untuk mulai berbagi GPS.',
      );
    }
  }

  IosLocationPermissionState _iosPermissionState(PermissionStatus status) {
    if (status.isGranted) return IosLocationPermissionState.granted;
    if (status.isRestricted) return IosLocationPermissionState.restricted;
    if (status.isPermanentlyDenied) {
      return IosLocationPermissionState.permanentlyDenied;
    }
    return IosLocationPermissionState.denied;
  }

  Future<bool> _confirmIosBackgroundAccess() async =>
      await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Berbagi lokasi di latar belakang'),
          content: const Text(
            'Izin Selalu membantu admin GNET memantau tugas lapangan saat layar terkunci. Lokasi hanya dikirim selama Anda memulai sesi berbagi GPS dan dapat dihentikan kapan saja.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Hanya saat aplikasi terbuka'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Lanjutkan'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> start() async {
    if (logoutInProgress) {
      throw const TechnicianActionException('Sesi sedang ditutup.');
    }
    final ownerToken = token;
    if (ownerToken == null) {
      throw const TechnicianActionException('Sesi login tidak tersedia.');
    }
    final ownerGeneration = sessionGeneration.current;
    if (pendingStop) await stop();
    if (!_ownsSession(ownerGeneration, ownerToken)) return;
    backgroundLocationAuthorized = false;
    session = const Uuid().v4();
    final currentSession = session!;
    late final GpsTrackingSession tracking;
    tracking = GpsTrackingSession(
      sessionId: currentSession,
      nextSequence: () => ++sequence,
      ensurePermissions: ensureTrackingPermissions,
      isLocationServiceEnabled: Geolocator.isLocationServiceEnabled,
      readLastKnownPosition: () async {
        if (!_ownsSession(ownerGeneration, ownerToken)) {
          throw const TechnicianActionException('Sesi login telah berubah.');
        }
        final fix = await Geolocator.getLastKnownPosition();
        if (!_ownsSession(ownerGeneration, ownerToken)) {
          throw const TechnicianActionException('Sesi login telah berubah.');
        }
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
        locationSettings: _locationSettings(),
      ).map(GpsCoordinate.fromPosition),
      sendUpdate: (payload) => post(
        'update',
        payload,
        ownerGeneration: ownerGeneration,
        ownerToken: ownerToken,
      ),
      onPosition: (fix) {
        if (_ownsSession(ownerGeneration, ownerToken)) {
          setState(() => position = fix);
        }
      },
      onStatus: (message) {
        if (!_ownsSession(ownerGeneration, ownerToken)) return;
        setState(() {
          status = message;
          lastSent = tracking.lastSent;
        });
      },
      onLocationStreamError: () {
        if (!_ownsSession(ownerGeneration, ownerToken)) return;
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
      await tracking.start(
        persistSession: () => save(generation: ownerGeneration),
      );
      if (!_ownsSession(ownerGeneration, ownerToken)) {
        await tracking.haltLocally();
        return;
      }
      sharing = tracking.isSharing;
      pendingStop = false;
      if (Platform.isIOS && !backgroundLocationAuthorized) {
        status =
            'Berbagi GPS aktif saat aplikasi terbuka. Izin latar belakang belum diaktifkan.';
      }
      if (mounted) setState(() {});
    } catch (_) {
      await tracking.haltLocally();
      if (!_ownsSession(ownerGeneration, ownerToken)) return;
      if (tracking.startRequestSent) {
        pendingStop = true;
        await save(generation: ownerGeneration);
      } else {
        session = null;
        trackingSession = null;
        await save(generation: ownerGeneration);
      }
      rethrow;
    }
  }

  LocationSettings _locationSettings() => Platform.isAndroid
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
          showBackgroundLocationIndicator: backgroundLocationAuthorized,
          allowBackgroundLocationUpdates: backgroundLocationAuthorized,
        );

  Future<void> stop() async {
    final ownerToken = token;
    final ownerGeneration = sessionGeneration.current;
    sharing = false;
    pendingStop = true;
    final active = trackingSession;
    if (active != null) {
      await active.stop();
    } else if (session != null) {
      await post(
        'update',
        {'action': 'stop', 'session_id': session, 'sequence': ++sequence},
        ownerGeneration: ownerGeneration,
        ownerToken: ownerToken,
      );
    }
    if (!_ownsSession(ownerGeneration, ownerToken)) return;
    pendingStop = false;
    session = null;
    trackingSession = null;
    lastSent = null;
    await save(generation: ownerGeneration);
    if (!_ownsSession(ownerGeneration, ownerToken)) return;
    status = 'Berbagi lokasi berhenti.';
  }

  Future<void> logout() async {
    final logoutGeneration = sessionGeneration.advance();
    logoutInProgress = true;
    workOrderRequestGeneration++;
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
      clearLocalCredentials: () => _deleteSavedCredentials(logoutGeneration),
    );
    if (!mounted || !sessionGeneration.owns(logoutGeneration)) return;
    logoutInProgress = false;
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
    siteContext.clear();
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
        siteName: siteContext.site?.name,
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
