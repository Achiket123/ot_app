import 'package:http/http.dart' as http;
import 'package:ot_app/global/auth_singleton.dart';
import 'package:ot_app/global/user_model.dart';
import 'package:ot_app/utils/req_model.dart';

class AuthSession {
  final String accessToken;
  final String refreshToken;
  final UserModel user;

  AuthSession({
    required this.accessToken,
    required this.refreshToken,
    required this.user,
  });

  factory AuthSession.fromMap(Map<String, dynamic> map) {
    final userMap = map['user'];
    if (userMap is! Map<String, dynamic>) {
      throw const FormatException('Missing user object in auth response');
    }
    return AuthSession(
      accessToken: map['access_token'] as String? ?? '',
      refreshToken: map['refresh_token'] as String? ?? '',
      user: UserModel.fromMap(userMap),
    );
  }
}

class AuthRepo {
  final RequestModel _requestModel = RequestModel();
  final http.Client _client;
  final bool _ownsClient;

  AuthRepo({http.Client? client})
      : _client = client ?? http.Client(),
        _ownsClient = client == null;

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }

  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    final (err, res) = await _requestModel.sendRequest<AuthSession>(
      url: '${RequestModel.baseUrl}/auth/login',
      method: 'POST',
      fromMap: AuthSession.fromMap,
      body: {'email': email.trim(), 'password': password},
      client: _client,
      requiresAuth: false,
    );

    if (err != null) {
      throw err;
    }

    final session = res?.body;
    if (session == null ||
        session.accessToken.isEmpty ||
        session.refreshToken.isEmpty) {
      throw Exception('Invalid login response from server');
    }

    await AuthSingleton().setSession(
      accessToken: session.accessToken,
      refreshToken: session.refreshToken,
      user: session.user,
    );
    return session;
  }

  Future<AuthSession> register({
    required String name,
    required String email,
    required String password,
  }) async {
    final (err, res) = await _requestModel.sendRequest<AuthSession>(
      url: '${RequestModel.baseUrl}/auth/register',
      method: 'POST',
      fromMap: AuthSession.fromMap,
      body: {
        'name': name.trim(),
        'email': email.trim(),
        'password': password,
      },
      client: _client,
      requiresAuth: false,
    );

    if (err != null) {
      throw err;
    }

    final session = res?.body;
    if (session == null ||
        session.accessToken.isEmpty ||
        session.refreshToken.isEmpty) {
      throw Exception('Invalid registration response from server');
    }

    await AuthSingleton().setSession(
      accessToken: session.accessToken,
      refreshToken: session.refreshToken,
      user: session.user,
    );
    return session;
  }

  Future<void> logout() async {
    final refreshToken = AuthSingleton().refreshToken;
    try {
      if (refreshToken.isNotEmpty) {
        await _requestModel.sendRequest<Map<String, dynamic>>(
          url: '${RequestModel.baseUrl}/auth/logout',
          method: 'POST',
          fromMap: (map) => map,
          body: {'refresh_token': refreshToken},
          client: _client,
          requiresAuth: false,
        );
      }
    } finally {
      await AuthSingleton().clearSession();
    }
  }
}
