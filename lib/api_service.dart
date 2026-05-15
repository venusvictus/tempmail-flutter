import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;

const String apiBaseUrl = 'https://tempmail-backend.onrender.com';

class ApiService {
  final Map<String, String> _headers = {'Content-Type': 'application/json'};
  String? _token;

  Future<Map<String, dynamic>> _request(String method, String path,
      {Map<String, dynamic>? body}) async {
    final uri = Uri.parse('$apiBaseUrl$path');
    final headers = {..._headers};
    if (_token != null) headers['x-session-token'] = _token!;

    http.Response response;
    if (method == 'GET') {
      response = await http.get(uri, headers: headers);
    } else {
      response = await http.post(uri, headers: headers, body: body != null ? jsonEncode(body) : null);
    }

    if (response.statusCode == 200 || response.statusCode == 201) {
      return jsonDecode(response.body);
    } else {
      throw Exception('HTTP ${response.statusCode}: ${response.body}');
    }
  }

  Future<Map<String, dynamic>> getStatus() => _request('GET', '/api/status');

  Future<Map<String, dynamic>> createNewAddress() async {
    final result = await _request('POST', '/api/new');
    if (result['token'] != null) _token = result['token'];
    return result;
  }

  Future<List<Map<String, dynamic>>> getInbox() async {
    final data = await _request('GET', '/api/inbox');
    return List<Map<String, dynamic>>.from(data['messages'] ?? []);
  }

  Future<Map<String, dynamic>> getMessageDetail(String msgId) =>
      _request('GET', '/api/message/$msgId');

  Future<void> deleteMessage(String msgId) =>
      _request('POST', '/api/delete/$msgId');

  Future<void> deleteAllMessages() =>
      _request('POST', '/api/delete_all');

  // SSE not supported in this backend; auto‑refresh handles it.
  Stream<Map<String, dynamic>> connectToInboxStream(String token) =>
      const Stream.empty();

  void disconnectSSE() {}
  void dispose() {}
}