import 'package:flutter/foundation.dart';

class AppConfig {
  const AppConfig._();

  /// `10.0.2.2` reaches the development machine from the Android emulator.
  /// Pass a HTTPS URL with --dart-define=API_BASE_URL=... for real devices
  /// and production builds.
  static const apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: '',
  );

  static Uri endpoint(String path) {
    final url = apiBaseUrl.isNotEmpty
        ? apiBaseUrl
        : kIsWeb
        ? Uri.base.origin
        : 'http://10.0.2.2:8000';
    final base = url.endsWith('/') ? url : '$url/';
    return Uri.parse(base).resolve(path);
  }
}
