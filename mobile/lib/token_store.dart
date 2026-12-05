import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'models.dart';
import 'browser_token_storage.dart'
    if (dart.library.js_interop) 'browser_token_storage_web.dart';
import 'session_lock.dart' if (dart.library.js_interop) 'session_lock_web.dart';

class TokenStore {
  TokenStore([FlutterSecureStorage? storage, bool? allowMemoryFallback])
    : _storage = storage ?? const FlutterSecureStorage(),
      _allowMemoryFallback = allowMemoryFallback ?? kIsWeb;
  final FlutterSecureStorage _storage;
  final bool _allowMemoryFallback;
  bool _memoryOnly = false;
  final bool _useBrowserStorage = !supportsSecureStorage;
  AuthTokens? _memoryTokens;
  bool get isPersistent => !_memoryOnly;
  static const _key = 'tracker_tokens';

  Future<AuthTokens?> read() async {
    if (_memoryOnly) return _memoryTokens;
    String? value;
    try {
      value = _useBrowserStorage
          ? readBrowserTokens()
          : await _storage.read(key: _key);
    } catch (_) {
      if (!_allowMemoryFallback) rethrow;
      _memoryOnly = true;
      return _memoryTokens;
    }
    if (value == null) return null;
    try {
      return AuthTokens.fromJson(jsonDecode(value) as Map<String, dynamic>);
    } on FormatException {
      await clear();
      return null;
    } on TypeError {
      await clear();
      return null;
    }
  }

  // One write keeps access and refresh credentials consistent across tabs.
  Future<void> write(AuthTokens tokens) async {
    if (!_memoryOnly) {
      try {
        final value = jsonEncode({
          'access_token': tokens.accessToken,
          'refresh_token': tokens.refreshToken,
          'access_expires_at': tokens.accessExpiresAt,
        });
        if (_useBrowserStorage) {
          writeBrowserTokens(value);
        } else {
          await _storage.write(key: _key, value: value);
        }
      } catch (_) {
        if (!_allowMemoryFallback) rethrow;
        _memoryOnly = true;
      }
    }
    // Only browsers that actually block storage need a temporary session.
    _memoryTokens = tokens;
  }

  Future<void> clear() async {
    _memoryTokens = null;
    try {
      if (_useBrowserStorage) {
        clearBrowserTokens();
      } else {
        await _storage.delete(key: _key);
      }
    } catch (_) {
      if (!_allowMemoryFallback) rethrow;
      _memoryOnly = true;
    }
  }
}
