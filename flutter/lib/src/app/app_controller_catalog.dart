part of 'app_controller.dart';

/// Convenience CRUD wrappers for catalog entities on [AppController].
extension AppControllerCatalogExtension on AppController {
  Future<bool> saveConnection(ConnectionData data) =>
      _op(bridge.saveConnection(data), refreshCatalog);
  Future<bool> importSshConfig() =>
      _op(bridge.importSshConfig(), refreshCatalog);
  Future<bool> setConnectionPassword(String id, String password) =>
      _op(bridge.setConnectionPassword(id, password), refreshCatalog);
  Future<bool> deleteConnection(String id) =>
      _op(bridge.deleteConnection(id), refreshCatalog);
  Future<bool> toggleFavorite(String id) =>
      _op(bridge.toggleConnectionFavorite(id), refreshCatalog);
  Future<bool> saveProfile(ProfileData data) =>
      _op(bridge.saveProfile(data), refreshCatalog);
  Future<bool> deleteProfile(String id) =>
      _op(bridge.deleteProfile(id), refreshCatalog);
  Future<bool> setDefaultProfile(String id) =>
      _op(bridge.setDefaultProfile(id), refreshCatalog);
  Future<ImportedThemeData?> readTerminalTheme(String path) async {
    try {
      final data = await bridge.readTerminalTheme(path);
      if (data.error != null) {
        _fail(data.error!);
        return null;
      }
      return data;
    } catch (e) {
      _fail('$e');
      return null;
    }
  }

  Future<String?> importTerminalFont(String path) async {
    final result = await bridge.importTerminalFont(path);
    if (!result.ok) {
      _fail(result.message ?? 'operation failed');
      return null;
    }
    return result.id;
  }

  Future<bool> saveUser(UserData data) =>
      _op(bridge.saveUser(data), refreshCatalog);
  Future<bool> setUserPassword(String id, String password) =>
      _op(bridge.setUserPassword(id, password), refreshCatalog);
  Future<bool> deleteUser(String id) =>
      _op(bridge.deleteUser(id), refreshCatalog);
  Future<bool> generateSshKey({
    required String name,
    required String algorithm,
    String? passphrase,
    bool savePassphrase = false,
  }) => _op(
    bridge.generateSshKey(
      name: name,
      algorithm: algorithm,
      passphrase: passphrase,
      savePassphrase: savePassphrase,
    ),
    refreshCatalog,
  );
  Future<bool> importSshKey({
    required String name,
    required String path,
    String? passphrase,
    bool savePassphrase = false,
  }) => _op(
    bridge.importSshKey(
      name: name,
      path: path,
      passphrase: passphrase,
      savePassphrase: savePassphrase,
    ),
    refreshCatalog,
  );
  Future<bool> unlockSshKey(
    String id,
    String passphrase, {
    required bool save,
  }) => _op(bridge.unlockSshKey(id, passphrase, save: save), refreshCatalog);
  Future<bool> clearSshKeyPassphrase(String id) =>
      _op(bridge.clearSshKeyPassphrase(id), refreshCatalog);
  Future<List<SystemSshKeyData>> listSystemSshKeys() =>
      bridge.listSystemSshKeys();
  Future<bool> renameSshKey(String id, String name) =>
      _op(bridge.renameSshKey(id, name), refreshCatalog);
  Future<bool> deleteSshKey(String id) =>
      _op(bridge.deleteSshKey(id), refreshCatalog);
  Future<OpResult> exportSshKey(
    String id,
    String path, {
    bool overwrite = false,
  }) => bridge.exportSshKey(id: id, path: path, overwrite: overwrite);
  Future<OpResult> exportSshKeyToSystem(
    String id,
    String filename, {
    bool overwrite = false,
  }) => bridge.exportSshKeyToSystem(
    id: id,
    filename: filename,
    overwrite: overwrite,
  );
  Future<bool> enableDatabaseEncryption(String password) =>
      _op(bridge.enableDatabaseEncryption(password), refreshCatalog);
  Future<bool> changeDatabasePassword(
    String currentPassword,
    String newPassword,
  ) => _op(
    bridge.changeDatabasePassword(
      currentPassword: currentPassword,
      newPassword: newPassword,
    ),
    refreshCatalog,
  );
  Future<bool> disableDatabaseEncryption(String password) =>
      _op(bridge.disableDatabaseEncryption(password), refreshCatalog);
  Future<bool> saveCommand(CommandData data) =>
      _op(bridge.saveCommand(data), refreshCatalog);
  Future<bool> deleteCommand(String id) =>
      _op(bridge.deleteCommand(id), refreshCatalog);

  Future<bool> _op(
    Future<OpResult> future,
    Future<void> Function() after,
  ) async {
    final res = await future;
    if (!res.ok) {
      _fail(res.message ?? 'operation failed');
      return false;
    }
    await after();
    return true;
  }
}
