import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Error returned by the RentGo API, with the server's message.
class ApiException implements Exception {
  ApiException(this.status, this.message);
  final int status;
  final String message;
  @override
  String toString() => message;
}

/// Thin client for the FastAPI backend. The server is authoritative for
/// permissions, availability, prices and booking status.
class Api {
  /// Override with `--dart-define=API_URL=http://192.168.1.10:8000` for a real device.
  static const baseUrl = String.fromEnvironment('API_URL', defaultValue: 'http://10.0.2.2:8000');
  static const _tokenKey = 'rentgo.token';

  final _client = http.Client();
  String? _token;

  /// The signed-in account (`/api/me`), or null when signed out.
  final ValueNotifier<Map<String, dynamic>?> me = ValueNotifier(null);

  String get myId => me.value?['id'] as String? ?? '';
  List<String> get roles => List<String>.from(me.value?['roles'] as List? ?? const []);
  bool get isOwner => roles.contains('owner');
  bool get isAdmin => roles.contains('admin');

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_token != null) 'Authorization': 'Bearer $_token',
      };

  Future<void> restore() async {
    final prefs = await SharedPreferences.getInstance();
    _token = prefs.getString(_tokenKey);
    if (_token == null) return;
    try {
      me.value = Map<String, dynamic>.from(await get('me'));
    } on ApiException {
      await _clear();
    } catch (_) {
      // Server unreachable: keep the token and let the user retry from the sign-in screen.
      me.value = null;
    }
  }

  Future<void> login(String phone, String password) async {
    final out = await post('auth/login', {'phone': phone, 'password': password});
    _token = out['access_token'] as String;
    (await SharedPreferences.getInstance()).setString(_tokenKey, _token!);
    me.value = Map<String, dynamic>.from(await get('me'));
  }

  Future<void> register(Map<String, dynamic> body) => post('auth/register', body);

  Future<void> refreshMe() async => me.value = Map<String, dynamic>.from(await get('me'));

  Future<void> logout() async {
    try {
      await post('auth/logout');
    } catch (_) {}
    await _clear();
  }

  Future<void> _clear() async {
    _token = null;
    me.value = null;
    (await SharedPreferences.getInstance()).remove(_tokenKey);
  }

  Uri _uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$baseUrl/api/$path').replace(queryParameters: query == null || query.isEmpty ? null : query);

  Future<dynamic> get(String path, [Map<String, String>? query]) => _send('GET', path, query: query);
  Future<dynamic> post(String path, [Map<String, dynamic>? body]) => _send('POST', path, body: body);
  Future<dynamic> put(String path, [Map<String, dynamic>? body]) => _send('PUT', path, body: body);
  Future<dynamic> patch(String path, [Map<String, dynamic>? body]) => _send('PATCH', path, body: body);
  Future<dynamic> delete(String path) => _send('DELETE', path);

  Future<dynamic> _send(String method, String path, {Map<String, dynamic>? body, Map<String, String>? query}) async {
    final request = http.Request(method, _uri(path, query))..headers.addAll(_headers);
    if (body != null) request.body = jsonEncode(body);
    final http.Response response;
    try {
      response = await http.Response.fromStream(await _client.send(request).timeout(const Duration(seconds: 20)));
    } catch (_) {
      throw ApiException(0, 'Cannot reach the RentGo server. Check your connection.');
    }
    return _decode(response);
  }

  dynamic _decode(http.Response response) {
    final text = utf8.decode(response.bodyBytes);
    final data = text.isEmpty ? null : jsonDecode(text);
    if (response.statusCode >= 200 && response.statusCode < 300) return data;
    if (response.statusCode == 401 && _token != null) _clear();
    final detail = data is Map ? data['detail'] : null;
    throw ApiException(response.statusCode, detail is String ? detail : 'Request failed (${response.statusCode})');
  }

  /// Uploads a private booking document (JPG, PNG or PDF up to 10 MB).
  Future<void> upload(String booking, {required String kind, required Uint8List bytes, required String filename, String reason = ''}) async {
    // The server checks the real file signature, so take the type from the bytes, not the file name
    // (the photo picker may re-encode a PNG as JPEG and keep the old name).
    bool startsWith(List<int> sig) => bytes.length >= sig.length && Iterable.generate(sig.length).every((i) => bytes[i] == sig[i]);
    final type = startsWith('%PDF-'.codeUnits)
        ? MediaType('application', 'pdf')
        : startsWith(const [0x89, 0x50, 0x4E, 0x47])
            ? MediaType('image', 'png')
            : MediaType('image', 'jpeg');
    final request = http.MultipartRequest('POST', _uri('bookings/$booking/documents', {'kind': kind, 'reason': reason}))
      ..headers['Authorization'] = 'Bearer $_token'
      ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename, contentType: type));
    final http.Response response;
    try {
      response = await http.Response.fromStream(await _client.send(request).timeout(const Duration(seconds: 60)));
    } catch (_) {
      throw ApiException(0, 'Upload failed. Check your connection.');
    }
    _decode(response);
  }

  Future<Uint8List> download(String booking, String document) async {
    final response = await _client.get(_uri('bookings/$booking/documents/$document'), headers: _headers);
    if (response.statusCode != 200) throw ApiException(response.statusCode, 'You cannot open this document');
    return response.bodyBytes;
  }

  /// Uploads a JPEG or PNG that is displayed on a vehicle catalogue listing.
  Future<Map<String, dynamic>> uploadVehiclePhoto(String vehicle, {required Uint8List bytes, required String filename}) async {
    bool startsWith(List<int> sig) => bytes.length >= sig.length && Iterable.generate(sig.length).every((i) => bytes[i] == sig[i]);
    final type = startsWith(const [0x89, 0x50, 0x4E, 0x47]) ? MediaType('image', 'png') : MediaType('image', 'jpeg');
    final request = http.MultipartRequest('POST', _uri('vehicles/$vehicle/photos'))
      ..headers['Authorization'] = 'Bearer $_token'
      ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename, contentType: type));
    final http.Response response;
    try {
      response = await http.Response.fromStream(await _client.send(request).timeout(const Duration(seconds: 60)));
    } catch (_) {
      throw ApiException(0, 'Photo upload failed. Check your connection.');
    }
    return Map<String, dynamic>.from(_decode(response) as Map);
  }

  Future<Uint8List> downloadVehiclePhoto(String vehicle, int photo) async {
    final response = await _client.get(_uri('vehicles/$vehicle/photos/$photo'), headers: _headers).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) throw ApiException(response.statusCode, 'You cannot open this vehicle photo');
    return response.bodyBytes;
  }
}

final api = Api();
