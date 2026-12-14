import 'dart:async';
import 'dart:convert';
import 'dart:io';

typedef TechnicianGpsStatusLoader =
    Future<Map<String, dynamic>> Function(Uri baseUrl, String token);

class TechnicianGpsApiException implements Exception {
  const TechnicianGpsApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => message;
}

class TechnicianGpsApi {
  TechnicianGpsApi({TechnicianGpsStatusLoader? loadStatus})
    : _loadStatus = loadStatus ?? _loadStatusFromNetwork;

  final TechnicianGpsStatusLoader _loadStatus;

  Future<Map<String, dynamic>> status(Uri baseUrl, String token) async {
    if (baseUrl.scheme != 'https' ||
        baseUrl.host.isEmpty ||
        baseUrl.userInfo.isNotEmpty ||
        baseUrl.hasQuery ||
        baseUrl.hasFragment) {
      throw const TechnicianGpsApiException(
        0,
        'Alamat HTTPS billing tidak valid.',
      );
    }
    return _loadStatus(baseUrl, token);
  }

  static Future<Map<String, dynamic>> _loadStatusFromNetwork(
    Uri baseUrl,
    String token,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(
        baseUrl.resolve('/api/technician-gps/status'),
      );
      request.followRedirects = false;
      request.headers.set('Accept', 'application/json');
      request.headers.set('Authorization', 'Bearer $token');
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final body = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 20));

      if (response.statusCode < 200 || response.statusCode >= 300) {
        final message = switch (response.statusCode) {
          401 => 'Sesi login berakhir. Silakan masuk kembali.',
          403 => 'Izin berbagi GPS akun ini sudah tidak tersedia.',
          >= 500 => 'Server billing sedang bermasalah. Coba lagi nanti.',
          _ => 'Permintaan status GPS gagal. Coba lagi.',
        };
        throw TechnicianGpsApiException(response.statusCode, message);
      }

      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const TechnicianGpsApiException(
          0,
          'Respons status GPS tidak valid.',
        );
      }
      return decoded;
    } on TechnicianGpsApiException {
      rethrow;
    } on TimeoutException {
      throw const TechnicianGpsApiException(
        0,
        'Koneksi melewati batas waktu. Coba lagi.',
      );
    } on SocketException {
      throw const TechnicianGpsApiException(
        0,
        'Server tidak dapat dijangkau. Periksa koneksi internet.',
      );
    } on HttpException {
      throw const TechnicianGpsApiException(
        0,
        'Koneksi server gagal. Coba lagi.',
      );
    } on FormatException {
      throw const TechnicianGpsApiException(
        0,
        'Respons status GPS tidak valid.',
      );
    } finally {
      client.close(force: true);
    }
  }
}
