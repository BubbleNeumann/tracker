import 'package:web/web.dart' as web;

const _key = 'tracker_http_tokens';

// HTTP has no Web Crypto, but ordinary persistent browser storage still works.
String? readBrowserTokens() => web.window.localStorage.getItem(_key);
void writeBrowserTokens(String value) =>
    web.window.localStorage.setItem(_key, value);
void clearBrowserTokens() => web.window.localStorage.removeItem(_key);
