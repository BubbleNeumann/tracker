abstract class OfflineStorage {
  Future<String?> read();
  Future<void> write(String value);
}
