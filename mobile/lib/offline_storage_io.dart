import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'offline_storage.dart';

OfflineStorage createOfflineStorage(String server) => _FileStorage(server);

class _FileStorage implements OfflineStorage {
  _FileStorage(this.server);
  final String server;
  Future<File> _file() async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    return File(
      '${directory.path}/offline-${base64Url.encode(utf8.encode(server))}.json',
    );
  }

  @override
  Future<String?> read() async {
    final file = await _file();
    return await file.exists() ? file.readAsString() : null;
  }

  @override
  Future<void> write(String value) async {
    final file = await _file();
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(value, flush: true);
    // Android rename replaces atomically: a crash leaves either complete version.
    await temporary.rename(file.path);
  }
}
