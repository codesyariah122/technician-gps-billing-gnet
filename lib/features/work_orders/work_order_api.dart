import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'work_order.dart';

class WorkOrderApiException implements Exception {
  const WorkOrderApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => message;

  static String messageFor(int statusCode, {Map<String, dynamic>? body}) {
    switch (statusCode) {
      case 401:
        return 'Sesi login berakhir. Silakan masuk kembali.';
      case 403:
        return 'Akses tugas atau izin Anda telah berubah. Muat ulang data.';
      case 404:
        return 'Work Order sudah tidak tersedia atau tidak lagi ditugaskan kepada Anda.';
      case 422:
        final errors = body?['errors'];
        if (errors is Map) {
          for (final value in errors.values) {
            if (value is List && value.isNotEmpty && value.first is String) {
              return value.first as String;
            }
          }
        }
        return 'Data tugas tidak valid. Periksa isian lalu coba lagi.';
      case 429:
        return 'Terlalu banyak permintaan. Tunggu sebentar lalu coba lagi.';
      default:
        if (statusCode >= 500)
          return 'Server billing sedang bermasalah. Coba lagi nanti.';
        return 'Permintaan gagal ($statusCode). Coba lagi.';
    }
  }
}

class WorkOrderPage {
  const WorkOrderPage({
    required this.items,
    required this.summary,
    required this.currentPage,
    required this.lastPage,
    required this.siteName,
  });

  final List<WorkOrder> items;
  final Map<String, dynamic> summary;
  final int currentPage;
  final int lastPage;
  final String? siteName;

  factory WorkOrderPage.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    final rawSummary = json['summary'];
    final rawTechnician = json['technician'];
    if (rawData is! List ||
        rawData.any((row) => row is! Map<String, dynamic>) ||
        !(rawSummary is Map<String, dynamic> ||
            (rawSummary is List && rawSummary.isEmpty)) ||
        (rawTechnician != null && rawTechnician is! Map<String, dynamic>)) {
      throw const WorkOrderApiException(
        0,
        'Respons daftar tugas tidak valid. Coba lagi.',
      );
    }
    final currentPage = _pageNumber(json['current_page'], 1);
    final lastPage = _pageNumber(json['last_page'], currentPage);
    final technician = rawTechnician as Map<String, dynamic>?;
    final rawSite = technician?['site_name'];
    if ((rawSite != null && rawSite is! String) ||
        (rawSummary is Map &&
            rawSummary.values.any((value) => value is! num))) {
      throw const WorkOrderApiException(
        0,
        'Respons profil teknisi tidak valid. Coba lagi.',
      );
    }
    try {
      return WorkOrderPage(
        items: rawData
            .cast<Map<String, dynamic>>()
            .map(WorkOrder.fromJson)
            .toList(),
        summary: rawSummary is Map<String, dynamic> ? rawSummary : const {},
        currentPage: currentPage,
        lastPage: lastPage,
        siteName: rawSite as String?,
      );
    } on WorkOrderApiException {
      rethrow;
    } catch (_) {
      throw const WorkOrderApiException(
        0,
        'Data tugas tidak valid. Muat ulang data.',
      );
    }
  }

  static int _pageNumber(Object? value, int fallback) {
    if (value == null) return fallback;
    if (value is! num ||
        !value.isFinite ||
        value < 1 ||
        value != value.round()) {
      throw const WorkOrderApiException(
        0,
        'Informasi halaman tugas tidak valid. Coba lagi.',
      );
    }
    return value.toInt();
  }
}

class WorkOrderApi {
  Uri listUri(Uri base, {int page = 1, int perPage = 20}) => base.resolve(
    '/api/technician/work-orders?page=${page < 1 ? 1 : page}&per_page=${perPage.clamp(1, 50)}',
  );

  Future<Map<String, dynamic>> list(
    Uri base,
    String token, {
    int page = 1,
    int perPage = 20,
  }) => _request(
    base,
    token,
    'GET',
    listUri(base, page: page, perPage: perPage).toString(),
  );

  Future<Map<String, dynamic>> detail(Uri base, String token, int id) =>
      _request(base, token, 'GET', '/api/technician/work-orders/$id');

  Future<Map<String, dynamic>> accept(Uri base, String token, int id) =>
      _request(
        base,
        token,
        'POST',
        '/api/technician/work-orders/$id/accept',
        {},
      );

  Future<Map<String, dynamic>> transition(
    Uri base,
    String token,
    int id,
    String nextStatus, {
    String? notes,
  }) => _request(
    base,
    token,
    'POST',
    '/api/technician/work-orders/$id/transition',
    {'next_status': nextStatus, if (notes != null) 'notes': notes},
  );

  Future<void> logout(Uri base, String token) async {
    await _request(base, token, 'POST', '/api/technician-gps/logout', {});
  }

  Future<Map<String, dynamic>> _request(
    Uri base,
    String token,
    String method,
    String path, [
    Map<String, dynamic>? payload,
  ]) async {
    if (base.scheme != 'https' ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      throw const WorkOrderApiException(
        0,
        'Alamat server harus menggunakan HTTPS yang valid.',
      );
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.openUrl(
        method,
        path.startsWith('https://') ? Uri.parse(path) : base.resolve(path),
      );
      request.followRedirects = false;
      request.headers.set('Accept', 'application/json');
      request.headers.set('Authorization', 'Bearer $token');
      if (payload != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(payload));
      }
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
        throw WorkOrderApiException(
          response.statusCode,
          WorkOrderApiException.messageFor(response.statusCode, body: decoded),
        );
      }
      if (decoded == null) {
        throw const WorkOrderApiException(
          0,
          'Respons server tidak valid. Coba lagi.',
        );
      }
      return decoded;
    } on WorkOrderApiException {
      rethrow;
    } on TimeoutException {
      throw const WorkOrderApiException(
        0,
        'Koneksi ke server melewati batas waktu. Coba lagi.',
      );
    } on SocketException {
      throw const WorkOrderApiException(
        0,
        'Server tidak dapat dijangkau. Periksa koneksi internet.',
      );
    } on HttpException {
      throw const WorkOrderApiException(
        0,
        'Koneksi ke server gagal. Periksa jaringan lalu coba lagi.',
      );
    } finally {
      client.close(force: true);
    }
  }
}
