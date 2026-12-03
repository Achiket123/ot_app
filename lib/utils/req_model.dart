import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:ot_app/global/auth_singleton.dart';
import 'package:ot_app/global/user_model.dart';
import 'package:ot_app/utils/res_model.dart';

typedef FromMap<T> = T Function(Map<String, dynamic> map);

class ApiException implements Exception {
  final int statusCode;
  final String message;

  ApiException(this.statusCode, this.message);

  @override
  String toString() => message;
}

class RequestModel {
  static const String baseUrl = 'http://localhost:8080';
  static const String wsBaseUrl = 'ws://localhost:8080';

  static Future<(Exception?, ResponseModel<Map<String, dynamic>>?)>?
      _refreshInFlight;

  http.Client? client;
  final String url;
  final Map<String, dynamic> body;
  Map<String, String>? headers = {"Content-Type": "application/json"};
  final String method;

  RequestModel({
    this.method = 'GET',
    this.url = '',
    this.body = const {},
    this.headers,
  });

  Future<(Exception?, ResponseModel<Map<String, dynamic>>?)>
      _sendRefreshRequest(http.Client httpClient) {
    final existing = _refreshInFlight;
    if (existing != null) {
      return existing;
    }

    final future = _performRefresh(httpClient);
    _refreshInFlight = future;
    future.whenComplete(() {
      if (identical(_refreshInFlight, future)) {
        _refreshInFlight = null;
      }
    });
    return future;
  }

  Future<(Exception?, ResponseModel<Map<String, dynamic>>?)> _performRefresh(
    http.Client httpClient,
  ) async {
    final storedRefreshToken = AuthSingleton().refreshToken;
    if (storedRefreshToken.isEmpty) {
      await AuthSingleton().clearSession();
      return (ApiException(401, 'Session expired. Please login again.'), null);
    }

    final (err, res) = await _executeRequest<Map<String, dynamic>>(
      url: '$baseUrl/auth/refresh',
      method: 'POST',
      fromMap: (map) => map,
      body: {'refresh_token': storedRefreshToken},
      client: httpClient,
      includeAuthHeader: false,
    );

    if (err != null || res?.body == null) {
      await AuthSingleton().clearSession();
      return (
        err ?? ApiException(401, 'Session expired. Please login again.'),
        null,
      );
    }

    final payload = res!.body!;
    final newAccess = payload['access_token'] as String? ?? '';
    final newRefresh = payload['refresh_token'] as String? ?? '';
    if (newAccess.isEmpty || newRefresh.isEmpty) {
      await AuthSingleton().clearSession();
      return (
        ApiException(401, 'Invalid refresh response from server.'),
        null,
      );
    }

    final userMap = payload['user'];
    final updatedUser = userMap is Map<String, dynamic>
        ? UserModel.fromMap(userMap)
        : null;

    await AuthSingleton().setSession(
      accessToken: newAccess,
      refreshToken: newRefresh,
      user: updatedUser,
    );

    return (null, res);
  }

  /// Refreshes the access token if it is missing or expired (within 30 seconds).
  Future<bool> ensureFreshAccessToken(http.Client httpClient) async {
    final token = AuthSingleton().authToken;
    if (token.isEmpty) return false;
    if (!_isJwtExpiringSoon(token)) return true;

    final (err, _) = await _sendRefreshRequest(httpClient);
    return err == null;
  }

  bool _isJwtExpiringSoon(String jwt) {
    try {
      final parts = jwt.split('.');
      if (parts.length != 3) return true;
      final normalized = base64Url.normalize(parts[1]);
      final payload =
          jsonDecode(utf8.decode(base64Url.decode(normalized)))
              as Map<String, dynamic>;
      final exp = (payload['exp'] as num?)?.toInt();
      if (exp == null) return false;
      final expiresAt = DateTime.fromMillisecondsSinceEpoch(exp * 1000);
      return DateTime.now().isAfter(
        expiresAt.subtract(const Duration(seconds: 30)),
      );
    } catch (_) {
      return false;
    }
  }

  Future<(Exception?, ResponseModel<T>?)> sendRequest<T>({
    required String url,
    required String method,
    required FromMap<T> fromMap,
    Map<String, String>? headers,
    dynamic body,
    required http.Client client,
    bool requiresAuth = true,
  }) async {
    final (err, res) = await _executeRequest<T>(
      url: url,
      method: method,
      fromMap: fromMap,
      headers: headers,
      body: body,
      client: client,
      includeAuthHeader: requiresAuth,
    );

    if (requiresAuth && err is ApiException && err.statusCode == 401) {
      final (refreshErr, _) = await _sendRefreshRequest(client);
      if (refreshErr != null) {
        return (refreshErr, null);
      }

      return _executeRequest<T>(
        url: url,
        method: method,
        fromMap: fromMap,
        headers: headers,
        body: body,
        client: client,
        includeAuthHeader: true,
      );
    }

    return (err, res);
  }

  Future<(Exception?, ResponseModel<T>?)> _executeRequest<T>({
    required String url,
    required String method,
    required FromMap<T> fromMap,
    Map<String, String>? headers,
    dynamic body,
    required http.Client client,
    required bool includeAuthHeader,
  }) async {
    try {
      final uri = Uri.parse(url);
      final accessToken = AuthSingleton().authToken;

      final requestHeaders = <String, String>{
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (includeAuthHeader && accessToken.isNotEmpty)
          'Authorization': 'Bearer $accessToken',
        ...?headers,
      };

      late http.Response response;

      switch (method.toUpperCase()) {
        case 'GET':
          response = await client.get(uri, headers: requestHeaders);
          break;

        case 'POST':
          response = await client.post(
            uri,
            headers: requestHeaders,
            body: body == null ? null : jsonEncode(body),
          );
          break;

        case 'PUT':
          response = await client.put(
            uri,
            headers: requestHeaders,
            body: body == null ? null : jsonEncode(body),
          );
          break;

        case 'DELETE':
          response = await client.delete(uri, headers: requestHeaders);
          break;

        default:
          return (Exception('No Such Method Exception: $method'), null);
      }

      final statusCode = response.statusCode;

      if (response.body.isEmpty) {
        if (statusCode >= 200 && statusCode < 300) {
          return (null, ResponseModel<T>(StatusCode: statusCode, body: null));
        }

        return (
          ApiException(
            statusCode,
            'Request failed with status code $statusCode',
          ),
          null,
        );
      }

      final decoded = jsonDecode(response.body);

      if (statusCode < 200 || statusCode >= 300) {
        String message = 'Request failed with status code $statusCode';
        if (decoded is Map<String, dynamic>) {
          final serverError = decoded['error'] ?? decoded['Error'];
          if (serverError != null && serverError.toString().isNotEmpty) {
            message = serverError.toString();
          }
        }
        return (ApiException(statusCode, message), null);
      }

      if (decoded is! Map<String, dynamic>) {
        return (
          const FormatException('Expected a JSON object in the response'),
          null,
        );
      }

      final parsedBody = fromMap(decoded);

      return (null, ResponseModel<T>(StatusCode: statusCode, body: parsedBody));
    } on SocketException catch (e) {
      return (e, null);
    } on Exception catch (e) {
      return (e, null);
    } catch (e) {
      return (Exception(e.toString()), null);
    }
  }
}
