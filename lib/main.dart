import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_map/flutter_map.dart';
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
import 'technician_map.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    MaterialApp(
      title: 'GNET Teknisi',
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

class _TechnicianAppState extends State<TechnicianApp> {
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

  @override
  void initState() {
    super.initState();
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

  Future<void> restore() async {
    final saved = await storage.read(key: 'credentials');
    if (saved == null || !mounted) return;
    final data = jsonDecode(saved) as Map<String, dynamic>;
    setState(() {
      token = data['token'];
      name = data['name'];
      server.text = data['server'];
      session = data['session'];
      pendingStop = session != null;
      status = 'Siap bertugas. Tekan Mulai berbagi untuk mengirim lokasi.';
    });
    // A previous process may have ended while sharing. Explicitly close that session.
    if (pendingStop) await run(stop);
  }

  Future<void> save() => storage.write(
    key: 'credentials',
    value: jsonEncode({
      'token': token,
      'name': name,
      'server': server.text,
      'session': session,
    }),
  );

  Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> data,
  ) async {
    final base = Uri.tryParse(server.text.trim());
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
      if (response.statusCode >= 300) {
        if (response.statusCode == 401 || response.statusCode == 403) {
          await trackingSession?.haltLocally();
          sharing = false;
          token = null;
          await storage.delete(key: 'credentials');
        }
        throw Exception(
          'Permintaan gagal (${response.statusCode}). Periksa akun, izin GPS, atau koneksi billing.',
        );
      }
      return jsonDecode(body) as Map<String, dynamic>;
    } finally {
      client.close(force: true);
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
    final currentSession = session;
    final serverStopped = await stopAndLogout(
      haltLocally: () async {
        sharing = false;
        await active?.haltLocally();
      },
      sendStop: () async {
        if (currentSession == null) return;
        if (active != null) {
          await active.sendStop();
        } else {
          await post('update', {
            'action': 'stop',
            'session_id': currentSession,
            'sequence': ++sequence,
          });
        }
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
    status = serverStopped
        ? 'Silakan login kembali.'
        : 'Tracking dihentikan di HP. Stop server belum terkirim, periksa koneksi.';
  }

  @override
  void dispose() {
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
    final current = position;
    return Scaffold(
      appBar: AppBar(
        title: const Text('GNET Teknisi'),
        actions: [
          if (token != null)
            IconButton(
              tooltip: 'Keluar',
              onPressed: busy ? null : () => run(logout),
              icon: const Icon(Icons.logout),
            ),
        ],
      ),
      body: token == null
          ? Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Masuk untuk bertugas',
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 24),
                      TextField(
                        controller: server,
                        keyboardType: TextInputType.url,
                        decoration: const InputDecoration(
                          labelText: 'Alamat HTTPS billing',
                        ),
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
                        decoration: const InputDecoration(
                          labelText: 'Password',
                        ),
                      ),
                      const SizedBox(height: 24),
                      Text(status),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: busy ? null : () => run(login),
                        child: Text(busy ? 'Memproses…' : 'Masuk'),
                      ),
                    ],
                  ),
                ),
              ),
            )
          : Column(
              children: [
                Expanded(
                  child: TechnicianMap(
                    controller: map,
                    coordinate: current,
                    gpsEnabled: gpsEnabled,
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          name,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 20,
                          ),
                        ),
                        Row(
                          children: [
                            Icon(
                              gpsEnabled ? Icons.gps_fixed : Icons.gps_off,
                              color: gpsEnabled
                                  ? Colors.green
                                  : Theme.of(context).colorScheme.error,
                            ),
                            const SizedBox(width: 6),
                            Text(gpsEnabled ? 'GPS aktif' : 'GPS tidak aktif'),
                            const Spacer(),
                            Icon(
                              Icons.cloud_done,
                              size: 18,
                              color: status.contains('Lokasi berhasil')
                                  ? Colors.green
                                  : Colors.blueGrey,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                status,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        if (lastSent != null)
                          Text('Terakhir terkirim ${lastSent!.toLocal()}'),
                        if (current != null)
                          Text('Akurasi ±${current.accuracy.round()} meter'),
                        const SizedBox(height: 12),
                        if (!sharing && !pendingStop)
                          const Text(
                            'Saat aktif, lokasi Anda dibagikan ke admin site, termasuk saat aplikasi berada di latar belakang.',
                          ),
                        FilledButton(
                          onPressed: busy
                              ? null
                              : () =>
                                    run(sharing || pendingStop ? stop : start),
                          child: Text(
                            sharing || pendingStop
                                ? 'Berhenti berbagi'
                                : 'Mulai berbagi',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
