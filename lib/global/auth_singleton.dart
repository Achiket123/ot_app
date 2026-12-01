enum AuthStatus { loggedIn, loggedOut }

typedef AuthListener = void Function(AuthStatus status);

class AuthSingleton {
  AuthStatus _authStatus;

  final Set<AuthListener> _listeners = {};

  AuthSingleton._({required AuthStatus status}) : _authStatus = status;

  static final AuthSingleton _instance = AuthSingleton._(
    status: AuthStatus.loggedOut,
  );

  factory AuthSingleton() => _instance;

  AuthStatus get authStatus => _authStatus;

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

  void login() {
    if (_authStatus == AuthStatus.loggedIn) return;

    _authStatus = AuthStatus.loggedIn;
    _notifyListeners();
  }

  void logout() {
    if (_authStatus == AuthStatus.loggedOut) return;

    _authStatus = AuthStatus.loggedOut;
    _notifyListeners();
  }
}
