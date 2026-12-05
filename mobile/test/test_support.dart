import 'package:tracker_mobile/models.dart';
import 'package:tracker_mobile/token_store.dart';

class MemoryTokens extends TokenStore {
  AuthTokens? value;
  @override
  Future<AuthTokens?> read() async => value;
  @override
  Future<void> write(AuthTokens tokens) async {
    value = tokens;
  }

  @override
  Future<void> clear() async {
    value = null;
  }
}
