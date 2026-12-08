import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The single [FlutterSecureStorage] configuration the whole app must use.
///
/// **Never construct `FlutterSecureStorage()` directly.** Two instances with
/// different options are not merely redundant on Android — they actively
/// destroy each other's data:
///
///   * The plugin keeps **one** native instance and re-runs
///     `ensureInitialized()` on *every* call, using whatever options that
///     particular call carried.
///   * Both option sets address the same `FlutterSecureStorage` shared-prefs
///     file and the same key prefix.
///   * A call made with `encryptedSharedPreferences: true` therefore runs
///     `checkAndMigrateToEncrypted()`, which moves **every** key in the plain
///     file into EncryptedSharedPreferences and *removes it from the plain
///     file*.
///   * A later call made with the default (`false`) reads the plain file,
///     finds nothing, and returns null.
///
/// That is exactly how the access token disappeared between launches: the
/// session was written by an instance using the defaults, then migrated out
/// from under it by [DeviceService] / [ContentCompletionService], which both
/// asked for encrypted prefs. The next cold start read null, `isLoggedIn`
/// came back false, and the splash screen sent a perfectly valid session to
/// the login page.
///
/// `first_unlock` on iOS matters for the same "token reads as missing"
/// reason: the default (`unlocked`) makes keychain items unreadable when the
/// app is cold-started before the first unlock after boot — e.g. launched by
/// a push notification.
const FlutterSecureStorage secureStorage = SafeSecureStorage(
  aOptions: AndroidOptions(
    encryptedSharedPreferences: true,
    resetOnError: false,
  ),
  iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
);

/// [FlutterSecureStorage] whose writes and deletes never throw.
///
/// On some devices (seen on Android 8/9 OEM builds) the Android Keystore is
/// broken: EncryptedSharedPreferences cannot create its master key, and
/// because `resetOnError` is false that failure is swallowed at init. Every
/// later write then fails natively with
/// `NullPointerException: ... byte[] h1.m.r(byte[]) on a null object
/// reference`, which surfaced as a fatal PlatformException from FCM token
/// refresh and the OTP login flow.
///
/// Nothing the app persists is worth crashing for: callers keep their own
/// in-memory copy, so a failed write only costs persistence across a cold
/// start. Reads are deliberately **not** wrapped — [SessionService] retries
/// on a thrown read, and every other caller already guards its reads.
class SafeSecureStorage extends FlutterSecureStorage {
  const SafeSecureStorage({super.iOptions, super.aOptions});

  @override
  Future<void> write({
    required String key,
    required String? value,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    try {
      await super.write(
        key: key,
        value: value,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
    } catch (e) {
      debugPrint('SecureStorage: write failed for "$key" — $e');
    }
  }

  @override
  Future<void> delete({
    required String key,
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    try {
      await super.delete(
        key: key,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
    } catch (e) {
      debugPrint('SecureStorage: delete failed for "$key" — $e');
    }
  }

  @override
  Future<void> deleteAll({
    IOSOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    MacOsOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    try {
      await super.deleteAll(
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
    } catch (e) {
      debugPrint('SecureStorage: deleteAll failed — $e');
    }
  }
}
