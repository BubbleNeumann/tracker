import 'dart:js_interop';
import 'package:web/web.dart' as web;

bool get supportsSecureStorage => web.window.isSecureContext;

// Browser tabs share credentials. Only one may rotate them at a time.
Future<T> withSessionLock<T>(
  Future<T> Function() action, {
  bool shared = true,
}) async {
  // Memory-only sessions need no cross-tab lock; Web Locks need a secure context.
  if (!shared || !web.window.isSecureContext) return action();
  late T result;
  Object? error;
  StackTrace? trace;
  await web.window.navigator.locks
      .request(
        'tracker-session',
        ((JSAny? lock) {
          return (() async {
            try {
              result = await action();
            } catch (e, s) {
              error = e;
              trace = s;
            }
            return null;
          })().toJS;
        }).toJS,
      )
      .toDart;
  if (error != null) Error.throwWithStackTrace(error!, trace!);
  return result;
}
