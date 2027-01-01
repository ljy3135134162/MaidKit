import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Local ad-hoc macOS builds cannot use the data protection Keychain.
/// Official builds retain the plugin's default backend.
const maidKitSecureStorage = FlutterSecureStorage(
  mOptions: MacOsOptions(
    usesDataProtectionKeychain: !bool.fromEnvironment(
      'MAIDKIT_LOCAL_ADHOC_BUILD',
    ),
  ),
);

/// The legacy macOS Keychain reports an entitlement error when deleting a
/// missing key. Preserve the normal delete behavior for official builds.
Future<void> deleteMaidKitSecureStorageKeyIfPresent(
  FlutterSecureStorage storage,
  String key,
) async {
  if (const bool.fromEnvironment('MAIDKIT_LOCAL_ADHOC_BUILD') &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.macOS &&
      !await storage.containsKey(key: key)) {
    return;
  }
  await storage.delete(key: key);
}
