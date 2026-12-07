import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'models.dart';
import 'token_store.dart';
import 'offline_client.dart';

class AppSession extends ChangeNotifier {
  AppSession(TokenStore tokenStore, {ApiClient? client})
    : _tokens = tokenStore {
    api =
        (client ??
              (!kIsWeb && defaultTargetPlatform == TargetPlatform.android
                  ? OfflineClient(_tokens)
                  : ApiClient(_tokens)))
          ..onUnauthorized = signOutLocal;
  }

  final TokenStore _tokens;
  late final ApiClient api;
  AuthTokens? _currentTokens;
  bool _starting = true;
  bool _offlineUnlocked = false;
  bool authenticationRequired = true;
  String? error;

  bool get starting => _starting;
  bool get signedIn =>
      _offlineUnlocked || !authenticationRequired || _currentTokens != null;

  Future<void> restore() async {
    _starting = true;
    error = null;
    notifyListeners();
    try {
      if (api case final OfflineClient offline) {
        await offline.load();
        if (offline.ready && offline.unlocked) {
          authenticationRequired = offline.cachedAuthenticationRequired;
          _offlineUnlocked = true;
          return;
        }
      }
      authenticationRequired = await api.authenticationRequired();
      _currentTokens = authenticationRequired ? await _tokens.read() : null;
      if (api case final OfflineClient offline) {
        if (!authenticationRequired || _currentTokens != null) {
          await offline.unlock(
            authenticationRequired ? offline.owner : '',
            authenticationRequired,
          );
          _offlineUnlocked = true;
        }
      }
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
    if (api case final OfflineClient offline) {
      if (offline.ready &&
          offline.owner.isNotEmpty &&
          offline.owner != username &&
          offline.dirty) {
        return 'Sign in as ${offline.owner} to sync this device’s changes first.';
      }
    }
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
    if (api case final OfflineClient offline) {
      try {
        await offline.unlock(username, true);
        _offlineUnlocked = true;
      } catch (e) {
        return 'Could not prepare offline data. Check that the server is updated. $e';
      }
    }
    notifyListeners();
    return null;
  }

  Future<void> signOut() async {
    if (api is OfflineClient) {
      await api.logout();
      await signOutLocal();
      return;
    }
    try {
      await api.logout();
    } finally {
      await signOutLocal();
    }
  }

  Future<void> signOutLocal() async {
    await _tokens.clear();
    _currentTokens = null;
    _offlineUnlocked = false;
    authenticationRequired = true;
    notifyListeners();
  }

  @override
  void dispose() {
    api.close();
    super.dispose();
  }
}
