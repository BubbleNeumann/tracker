// Keep compatibility with Flutter SDKs before the Material package split.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'app_session.dart';
import 'tracker_page.dart';
import 'widgets.dart';
import 'token_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final session = AppSession(TokenStore());
  session.restore();
  runApp(TrackerApp(session));
}

class TrackerApp extends StatelessWidget {
  const TrackerApp(this.session, {super.key});
  final AppSession session;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Tracker',
    debugShowCheckedModeBanner: false,
    scrollBehavior: const MaterialScrollBehavior().copyWith(scrollbars: false),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: _InterfaceTextScaler(MediaQuery.textScalerOf(context)),
      ),
      child: child!,
    ),
    theme: ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      fontFamily: 'Tracker Sans',
      textTheme: const TextTheme(
        bodyMedium: TextStyle(
          fontSize: 14,
          color: Color(0xffeeeeee),
          letterSpacing: 0,
        ),
        bodyLarge: TextStyle(
          fontSize: 16,
          color: Color(0xffeeeeee),
          letterSpacing: 0,
        ),
        labelLarge: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          letterSpacing: 0,
        ),
      ),
      scaffoldBackgroundColor: const Color(0xff121212),
      colorScheme: const ColorScheme.dark(
        primary: green,
        onPrimary: Color(0xff0a1a02),
        surface: Color(0xff262626),
        error: red,
      ),
      inputDecorationTheme: const InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: Color(0xff161616),
        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        hintStyle: TextStyle(color: Color(0xff999999), fontSize: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(6)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(6)),
          borderSide: BorderSide(color: Color(0xff444444)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(86, 43),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
      ),
    ),
    onGenerateRoute: (settings) => MaterialPageRoute<void>(
      settings: settings,
      builder: (_) => SessionGate(session: session),
    ),
  );
}

/// A modest app-wide increase, preserving the user's accessibility scaling.
class _InterfaceTextScaler extends TextScaler {
  const _InterfaceTextScaler(this.systemScaler);
  final TextScaler systemScaler;

  @override
  double scale(double fontSize) => systemScaler.scale(fontSize) * 1.1;

  @override
  double get textScaleFactor => scale(14) / 14;
}

class SessionGate extends StatelessWidget {
  const SessionGate({required this.session, super.key});
  final AppSession session;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: session,
    builder: (_, _) {
      if (session.starting) return const _LoadingScreen();
      if (session.error != null) {
        return Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(session.error!),
                TextButton(
                  onPressed: session.restore,
                  child: const Text('Try again'),
                ),
              ],
            ),
          ),
        );
      }
      return session.signedIn
          ? TrackerPage(key: const ValueKey('tracker'), session: session)
          : LoginPage(key: const ValueKey('login'), session: session);
    },
  );
}

class LoginPage extends StatefulWidget {
  const LoginPage({required this.session, super.key});
  final AppSession session;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.session.signIn(_username.text, _password.text);
    if (mounted) {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Tracker',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 24),
                TextField(
                  controller: _username,
                  enabled: !_busy,
                  decoration: const InputDecoration(labelText: 'Username'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _password,
                  enabled: !_busy,
                  obscureText: true,
                  onSubmitted: (_) => _submit(),
                  decoration: const InputDecoration(labelText: 'Password'),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _busy ? null : _submit,
                  child: _busy
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(),
                        )
                      : const Text('Log in'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: CircularProgressIndicator()));
}
