import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// WebDAV 凭据存取。应用密码只进系统安全存储，不写入 sync.json。
abstract class CredentialStore {
  Future<String?> readPassword();

  Future<void> savePassword(String password);

  Future<void> clear();
}

class SecureCredentialStore implements CredentialStore {
  SecureCredentialStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const String passwordKey = 'qingxu.webdav.password';

  final FlutterSecureStorage _storage;

  @override
  Future<String?> readPassword() => _storage.read(key: passwordKey);

  @override
  Future<void> savePassword(String password) =>
      _storage.write(key: passwordKey, value: password);

  @override
  Future<void> clear() => _storage.delete(key: passwordKey);
}
