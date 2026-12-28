import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

enum DeviceAuthResult { success, failed, unavailable }

abstract class DeviceAuthenticator {
  Future<DeviceAuthResult> authenticate(
    String reason, {
    bool biometricOnly = false,
  });
}

class PlatformDeviceAuthenticator implements DeviceAuthenticator {
  final LocalAuthentication _auth = LocalAuthentication();

  @override
  Future<DeviceAuthResult> authenticate(
    String reason, {
    bool biometricOnly = false,
  }) async {
    try {
      if (!await _auth.isDeviceSupported()) {
        return DeviceAuthResult.unavailable;
      }
      final ok = await _auth.authenticate(
        localizedReason: reason,
        biometricOnly: biometricOnly,
      );
      return ok ? DeviceAuthResult.success : DeviceAuthResult.failed;
    } catch (_) {
      return DeviceAuthResult.failed;
    }
  }
}

final deviceAuthenticatorProvider = Provider<DeviceAuthenticator>(
  (ref) => PlatformDeviceAuthenticator(),
);
