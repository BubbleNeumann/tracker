import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'models.dart';
import 'token_store.dart';

class AppSession extends ChangeNotifier {
  AppSession(TokenStore tokenStore, {ApiClient? client})
    : _tokens = tokenStore {
    api = (client ?? ApiClient(_tokens))..onUnauthorized = signOutLocal;
  }

  final TokenStore _tokens;
  late final ApiClient api;
  AuthTokens? _currentTokens;
  bool _starting = true;
  bool authenticationRequired = true;
  String? error;

  bool get starting => _starting;
  bool get signedIn => !authenticationRequired || _currentTokens != null;

  Future<void> restore() async {
    _starting = true;
    error = null;
    notifyListeners();
    try {
      authenticationRequired = await api.authenticationRequired();
      _currentTokens = authenticationRequired ? await _tokens.read() : null;
    } catch (e) {
      error = e is ApiException
          ? e.message
          : 'Could not restore your session. Please retry.';
    } finally {
      _starting = false;
      notifyListeners();
    }
  }

  Future<String?> signIn(String username, String password) async {
    late AuthTokens tokens;
    try {
      tokens = await api.login(username, password);
    } on ApiException catch (error) {
      return error.message;
    } catch (_) {
      return 'The server returned an invalid login response. Check that the frontend and server versions match.';
    }
    try {
      await _tokens.write(tokens);
    } catch (_) {
      return 'Could not save your session on this device. Please try again.';
    }
    _currentTokens = tokens;
    notifyListeners();
    return null;
  }

  Future<void> signOut() async {
    try {
      await api.logout();
    } finally {
      await signOutLocal();
    }
  }

  Future<void> signOutLocal() async {
    await _tokens.clear();
    _currentTokens = null;
    authenticationRequired = true;
    notifyListeners();
  }

  @override
  void dispose() {
    api.close();
    super.dispose();
  }
}
