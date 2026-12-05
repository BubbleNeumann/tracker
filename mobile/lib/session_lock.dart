bool get supportsSecureStorage => true;

Future<T> withSessionLock<T>(
  Future<T> Function() action, {
  bool shared = true,
}) => action();
