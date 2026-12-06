import 'dart:async';
import 'dart:convert';
import 'dart:io';

// Flutter 3.50.2 marks this SDK library deprecated, but does not ship the
// suggested material_ui package. Keep using the SDK's supported components.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:uuid/uuid.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(MaterialApp(
    title: 'GNET Teknisi',
    theme: ThemeData(colorSchemeSeed: const Color(0xff087f73), useMaterial3: true),
    home: const TechnicianApp(),
  ));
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
  bool sending = false;
  bool pendingStop = false;
  int sequence = DateTime.now().millisecondsSinceEpoch;
  Position? position;
  DateTime? lastSent;
  StreamSubscription<Position>? subscription;
  Timer? timer;
  GoogleMapController? map;

  @override
  void initState() {
    super.initState();
    restore();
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

  Future<void> save() => storage.write(key: 'credentials', value: jsonEncode({
    'token': token, 'name': name, 'server': server.text, 'session': session,
  }));

  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> data) async {
    final base = Uri.tryParse(server.text.trim());
    if (base == null || base.scheme != 'https' || base.host.isEmpty || base.userInfo.isNotEmpty || base.hasQuery || base.hasFragment) {
      throw Exception('Masukkan alamat HTTPS billing yang valid.');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.postUrl(Uri.parse('${base.toString().replaceAll(RegExp(r'/$'), '')}/api/technician-gps/$path'));
      request.followRedirects = false;
      request.headers.contentType = ContentType.json;
      request.headers.set('Accept', 'application/json');
      if (token != null) request.headers.set('Authorization', 'Bearer $token');
      request.write(jsonEncode(data));
      final response = await request.close().timeout(const Duration(seconds: 20));
      final body = await utf8.decoder.bind(response).join().timeout(const Duration(seconds: 20));
      if (response.statusCode >= 300) {
        if (response.statusCode == 401 || response.statusCode == 403) {
          await halt();
          token = null;
          await storage.delete(key: 'credentials');
        }
        throw Exception('Permintaan gagal (${response.statusCode}). Periksa akun, izin GPS, atau koneksi billing.');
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
      if (mounted) setState(() => status = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> login() async {
    final result = await post('login', {'email': email.text.trim(), 'password': password.text});
    token = result['token'] as String;
    name = result['name'] as String;
    session = null;
    pendingStop = false;
    password.clear();
    await save();
    status = 'Siap bertugas. Lokasi dibagikan hanya selama sesi aktif.';
  }

  Future<void> start() async {
    if (Platform.isAndroid) {
      final notificationStatus = await Permission.notification.request();
      if (!notificationStatus.isGranted) {
        throw Exception('Izinkan notifikasi agar status berbagi GPS terlihat saat aktif.');
      }
    }
    if (!await Geolocator.isLocationServiceEnabled()) throw Exception('Aktifkan layanan lokasi HP terlebih dahulu.');
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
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
    if (pendingStop) await stop();
    session = const Uuid().v4();
    await save();
    await post('update', {'action': 'start', 'session_id': session, 'sequence': ++sequence});
    sharing = true;
    final LocationSettings settings = Platform.isAndroid
        ? AndroidSettings(
            accuracy: LocationAccuracy.high, distanceFilter: 0,
            intervalDuration: const Duration(seconds: 15),
            foregroundNotificationConfig: const ForegroundNotificationConfig(
              notificationTitle: 'GNET • Berbagi lokasi aktif',
              notificationText: 'Lokasi dikirim ke admin billing. Buka aplikasi untuk berhenti.',
              enableWakeLock: true,
            ),
          )
        : AppleSettings(
            accuracy: LocationAccuracy.high, distanceFilter: 0,
            activityType: ActivityType.otherNavigation,
            pauseLocationUpdatesAutomatically: false,
            showBackgroundLocationIndicator: true,
            allowBackgroundLocationUpdates: true,
          );
    final cachedPosition = await Geolocator.getLastKnownPosition();
    if (cachedPosition != null && mounted) {
      setState(() => position = cachedPosition);
    }
    subscription = Geolocator.getPositionStream(locationSettings: settings).listen((value) {
      if (!sharing) return;
      if (mounted) setState(() => position = value);
      sendPosition();
    }, onError: (Object error) {
      stopAfterLocationError();
      pendingStop = true;
      if (mounted) setState(() => status = 'GPS terhenti. Tekan Berhenti untuk menutup sesi, lalu coba kembali.');
    });
    timer = Timer.periodic(const Duration(seconds: 15), (_) => refreshAndSendPosition());
    status = 'Berbagi aktif. Menunggu koordinat GPS…';
    await sendPosition();
  }

  Future<void> stopAfterLocationError() async => halt();

  Future<void> refreshAndSendPosition() async {
    if (!sharing || sending) return;
    final current = position;
    if (current == null || DateTime.now().difference(current.timestamp).inSeconds > 90) {
      try {
        final fresh = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 10),
          ),
        );
        if (!sharing) return;
        if (mounted) setState(() => position = fresh);
      } on TimeoutException {
        return;
      } on LocationServiceDisabledException {
        if (mounted) setState(() => status = 'Layanan lokasi mati. Aktifkan GPS untuk melanjutkan.');
        return;
      }
    }
    await sendPosition();
  }

  Future<void> sendPosition() async {
    final current = position;
    if (!sharing || sending || current == null || DateTime.now().difference(current.timestamp).inSeconds > 90) return;
    if (lastSent != null && DateTime.now().difference(lastSent!).inSeconds < 10) return;
    sending = true;
    final currentSession = session;
    try {
      final result = await post('update', {
        'action': 'position', 'session_id': currentSession, 'sequence': ++sequence,
        'latitude': current.latitude, 'longitude': current.longitude,
        'accuracy': current.accuracy, 'recorded_at': current.timestamp.toUtc().toIso8601String(),
      });
      if (sharing && session == currentSession && result['accepted'] == true && mounted) {
        setState(() { lastSent = DateTime.now(); status = 'Lokasi berhasil dikirim'; });
      }
    } catch (error) {
      if (mounted && sharing) setState(() => status = 'Lokasi belum terkirim. Mencoba kembali saat koneksi tersedia.');
    } finally {
      sending = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> halt() async {
    sharing = false;
    timer?.cancel();
    await subscription?.cancel();
    subscription = null;
  }

  Future<void> stop() async {
    await halt();
    pendingStop = true;
    await post('update', {'action': 'stop', 'session_id': session, 'sequence': ++sequence});
    pendingStop = false;
    session = null;
    await save();
    status = 'Berbagi lokasi berhenti.';
  }

  Future<void> logout() async {
    if (session != null) await stop();
    await storage.delete(key: 'credentials');
    token = null;
    position = null;
    lastSent = null;
    status = 'Silakan login kembali.';
  }

  @override
  void dispose() {
    timer?.cancel();
    subscription?.cancel();
    map?.dispose();
    email.dispose(); password.dispose(); server.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = position;
    return Scaffold(
      appBar: AppBar(title: const Text('GNET Teknisi'), actions: [
        if (token != null) IconButton(tooltip: 'Keluar', onPressed: busy ? null : () => run(logout), icon: const Icon(Icons.logout)),
      ]),
      body: token == null
          ? Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('Masuk untuk bertugas', style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold)),
                const SizedBox(height: 24),
                TextField(controller: server, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'Alamat HTTPS billing')),
                TextField(controller: email, keyboardType: TextInputType.emailAddress, autocorrect: false, decoration: const InputDecoration(labelText: 'Email')),
                TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: 'Password')),
                const SizedBox(height: 24),
                Text(status), const SizedBox(height: 16),
                FilledButton(onPressed: busy ? null : () => run(login), child: Text(busy ? 'Memproses…' : 'Masuk')),
              ]),
            )))
          : Column(children: [
              Expanded(child: GoogleMap(
                initialCameraPosition: const CameraPosition(target: LatLng(-7.0451, 107.5), zoom: 11),
                onMapCreated: (controller) => map = controller,
                markers: current == null ? {} : {Marker(markerId: const MarkerId('self'), position: LatLng(current.latitude, current.longitude), infoWindow: InfoWindow(title: name))},
              )),
              SafeArea(top: false, child: Padding(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 20)),
                Text(status),
                if (lastSent != null) Text('Terakhir terkirim ${lastSent!.toLocal()}'),
                if (current != null) Text('Akurasi ±${current.accuracy.round()} meter'),
                const SizedBox(height: 12),
                if (!sharing && !pendingStop) const Text('Saat aktif, lokasi Anda dibagikan ke admin site, termasuk saat aplikasi berada di latar belakang.'),
                FilledButton(onPressed: busy ? null : () => run(sharing || pendingStop ? stop : start), child: Text(sharing || pendingStop ? 'Berhenti berbagi' : 'Mulai berbagi')),
                TextButton(onPressed: current == null ? null : () => map?.animateCamera(CameraUpdate.newLatLngZoom(LatLng(current.latitude, current.longitude), 16)), child: const Text('Pusatkan lokasi saya')),
              ]))),
            ]),
    );
  }
}
