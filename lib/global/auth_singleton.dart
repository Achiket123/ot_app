import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:ot_app/global/user_model.dart';

enum AuthStatus { loggedIn, loggedOut }

typedef AuthListener = void Function(AuthStatus status);

class AuthSingleton {
  static const String _accessTokenKey = 'access_token';
  static const String _refreshTokenKey = 'refresh_token';
  static const String _userKey = 'user_json';

  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  AuthStatus _authStatus;
  String authToken;
  String refreshToken;
  UserModel? currentUser;
  final Set<AuthListener> _listeners = {};

  AuthSingleton._({
    required AuthStatus status,
    required this.authToken,
    required this.refreshToken,
    this.currentUser,
  }) : _authStatus = status;

  static final AuthSingleton _instance = AuthSingleton._(
    status: AuthStatus.loggedOut,
    authToken: "",
    refreshToken: "",
  );

  factory AuthSingleton() => _instance;

  AuthStatus get authStatus => _authStatus;
  UserModel? get user => currentUser;

  void addListener(AuthListener listener) {
    _listeners.add(listener);
  }

  void removeListener(AuthListener listener) {
    _listeners.remove(listener);
  }

  void _notifyListeners() {
    for (final listener in List<AuthListener>.of(_listeners)) {
      listener(_authStatus);
    }
  }

  Future<void> setSession({
    required String accessToken,
    required String refreshToken,
    UserModel? user,
  }) async {
    authToken = accessToken;
    this.refreshToken = refreshToken;
    if (user != null) {
      currentUser = user;
    }

    await _storage.write(key: _accessTokenKey, value: accessToken);
    await _storage.write(key: _refreshTokenKey, value: refreshToken);
    if (currentUser != null) {
      await _storage.write(
        key: _userKey,
        value: jsonEncode(currentUser!.toMap()),
      );
    }

    _authStatus = AuthStatus.loggedIn;
    _notifyListeners();
  }

  Future<bool> loadSession() async {
    try {
      final storedAccess = await _storage.read(key: _accessTokenKey);
      final storedRefresh = await _storage.read(key: _refreshTokenKey);
      final storedUserJson = await _storage.read(key: _userKey);

      if (storedAccess == null ||
          storedAccess.isEmpty ||
          storedRefresh == null ||
          storedRefresh.isEmpty) {
        return false;
      }

      UserModel? parsedUser;
      if (storedUserJson != null && storedUserJson.isNotEmpty) {
        final decoded = jsonDecode(storedUserJson);
        if (decoded is Map<String, dynamic>) {
          parsedUser = UserModel.fromMap(decoded);
        }
      }

      if (parsedUser == null) {
        return false;
      }

      authToken = storedAccess;
      refreshToken = storedRefresh;
      currentUser = parsedUser;
      _authStatus = AuthStatus.loggedIn;
      _notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> clearSession() async {
    authToken = "";
    refreshToken = "";
    currentUser = null;

    await _storage.delete(key: _accessTokenKey);
    await _storage.delete(key: _refreshTokenKey);
    await _storage.delete(key: _userKey);

    if (_authStatus != AuthStatus.loggedOut) {
      _authStatus = AuthStatus.loggedOut;
      _notifyListeners();
    }
  }

  void login() {
    if (_authStatus == AuthStatus.loggedIn) return;

    _authStatus = AuthStatus.loggedIn;
    _notifyListeners();
  }

  Future<void> logout() async {
    await clearSession();
  }
}
