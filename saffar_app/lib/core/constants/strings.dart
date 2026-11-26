import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

class Strings {
  static const MethodChannel _deviceChannel =
      MethodChannel('com.example.saffar_app/device');

  static bool? _isEmulatorCached;
  static String? _resolvedBaseUrl;

  /// Helper to safely access dotenv without throwing NotInitializedError
  static String? _getEnv(String key) {
    if (dotenv.isInitialized) {
      return dotenv.env[key];
    }
    return null;
  }

  /// Default port for local backend
  static const String defaultPort = '5000';

  /// Host machine's Wi-Fi / Local Area Network IP for real physical devices
  static String get lanIp => _getEnv('LAN_IP') ?? '10.0.3.168';

  /// Checks whether running on an Android emulator via native Build properties
  static Future<bool> isAndroidEmulator() async {
    if (kIsWeb) return false;
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    if (_isEmulatorCached != null) return _isEmulatorCached!;

    try {
      final bool? isEmu =
          await _deviceChannel.invokeMethod<bool>('isEmulator');
      _isEmulatorCached = isEmu ?? false;
    } catch (e) {
      // Heuristic fallback if method channel fails
      _isEmulatorCached = false;
    }
    return _isEmulatorCached!;
  }

  /// Manually override the base API URL at runtime (e.g. after health probe or retry)
  static void setBaseApiUrl(String url) {
    _resolvedBaseUrl = url;
    debugPrint('[NetworkConfig] Active baseApiUrl updated to: $_resolvedBaseUrl');
  }

  /// Returns candidate base API URLs for Android failover
  static List<String> getCandidateUrls(String rawUrl) {
    final cleanUrl = rawUrl.replaceAll('0.0.0.0', 'localhost');
    final uri = Uri.tryParse(cleanUrl);
    final port =
        uri != null && uri.hasPort ? uri.port.toString() : defaultPort;
    final scheme = uri?.scheme.isNotEmpty == true ? uri!.scheme : 'http';

    if (_isEmulatorCached == true) {
      // In Android emulator, 10.0.2.2 is host loopback; LAN IP is secondary
      return [
        '$scheme://10.0.2.2:$port/api',
        if (lanIp.isNotEmpty) '$scheme://$lanIp:$port/api',
      ];
    }

    return [
      if (lanIp.isNotEmpty) '$scheme://$lanIp:$port/api',
      '$scheme://10.0.2.2:$port/api',
      '$scheme://127.0.0.1:$port/api',
      '$scheme://localhost:$port/api',
    ];
  }

  /// Primary base API URL
  static String get baseApiUrl {
    if (_resolvedBaseUrl != null && _resolvedBaseUrl!.isNotEmpty) {
      return _resolvedBaseUrl!;
    }

    final rawEnv =
        _getEnv('BASE_API_URL') ?? 'http://localhost:$defaultPort/api';
    // Normalize 0.0.0.0 to localhost so Android emulator / device mapping works seamlessly
    final rawUrl = rawEnv.replaceAll('0.0.0.0', 'localhost');

    // If an explicit remote IP/domain is set (not localhost or 127.0.0.1), use it directly
    if (!rawUrl.contains('localhost') && !rawUrl.contains('127.0.0.1')) {
      return rawUrl;
    }

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      // If cached as emulator, or if USE_EMULATOR=true
      if (_isEmulatorCached == true ||
          _getEnv('USE_EMULATOR')?.toLowerCase() == 'true') {
        return rawUrl
            .replaceAll('localhost', '10.0.2.2')
            .replaceAll('127.0.0.1', '10.0.2.2');
      }

      // If USE_USB_REVERSE is true and confirmed NOT on emulator, use localhost/127.0.0.1
      if (_isEmulatorCached == false) {
        final useUsbReverse =
            _getEnv('USE_USB_REVERSE')?.toLowerCase() == 'true';
        if (useUsbReverse) {
          return rawUrl;
        }
        // On real physical device over Wi-Fi, use computer's LAN IP
        return rawUrl
            .replaceAll('localhost', lanIp)
            .replaceAll('127.0.0.1', lanIp);
      }

      // Default safe Android fallback before async probe completes: 10.0.2.2 for emulator
      return rawUrl
          .replaceAll('localhost', '10.0.2.2')
          .replaceAll('127.0.0.1', '10.0.2.2');
    }

    return rawUrl;
  }

  /// Initializes and auto-detects the best reachable API URL for the current environment.
  static Future<void> initializeNetworkConfig() async {
    final rawUrl =
        _getEnv('BASE_API_URL') ?? 'http://localhost:$defaultPort/api';

    // If already a remote URL, nothing to resolve
    if (!rawUrl.contains('localhost') && !rawUrl.contains('127.0.0.1')) {
      _resolvedBaseUrl = rawUrl;
      debugPrint(
          '[NetworkConfig] Using configured explicit BASE_API_URL: $_resolvedBaseUrl');
      return;
    }

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final isEmu = await isAndroidEmulator();
      debugPrint('[NetworkConfig] Android environment detected. isEmulator: $isEmu');

      if (isEmu) {
        _resolvedBaseUrl = rawUrl
            .replaceAll('localhost', '10.0.2.2')
            .replaceAll('127.0.0.1', '10.0.2.2');
        debugPrint(
            '[NetworkConfig] Android Emulator detected -> using $_resolvedBaseUrl');
      } else {
        // Real physical device: check whether USB reverse (127.0.0.1) or Wi-Fi (LAN IP) is active
        final candidateHosts = [
          if (_getEnv('USE_USB_REVERSE')?.toLowerCase() == 'true')
            'http://127.0.0.1:$defaultPort',
          'http://$lanIp:$defaultPort',
          'http://127.0.0.1:$defaultPort',
        ];

        String? workingHost;
        for (final candidate in candidateHosts) {
          try {
            final client = HttpClient()
              ..connectionTimeout = const Duration(milliseconds: 700);
            final request = await client.getUrl(Uri.parse(candidate));
            final response = await request.close();
            if (response.statusCode >= 200 && response.statusCode < 500) {
              workingHost = candidate;
              break;
            }
          } catch (_) {
            // Try next candidate
          }
        }

        if (workingHost != null) {
          _resolvedBaseUrl = '$workingHost/api';
          debugPrint(
              '[NetworkConfig] Real device reachable host found: $_resolvedBaseUrl');
        } else {
          // Default for real device: use LAN IP
          _resolvedBaseUrl = rawUrl
              .replaceAll('localhost', lanIp)
              .replaceAll('127.0.0.1', lanIp);
          debugPrint(
              '[NetworkConfig] Real device fallback to LAN IP: $_resolvedBaseUrl');
        }
      }
    } else {
      _resolvedBaseUrl = rawUrl;
    }
  }

  static String get socketUrl => baseApiUrl.replaceAll('/api', '');

  static String get mapApiKey =>
      _getEnv('TOMTOM_MAP_API') ?? 'dummy_tomtom_api_key';
  static String get googleMapsApiKey =>
      _getEnv('GOOGLE_MAPS_API_KEY') ?? _getEnv('MAPS_API_KEY') ?? '';
  static String get razorpayKeyId =>
      _getEnv('RAZORPAY_KEY_ID') ?? 'dummy_razorpay_key_id';
  static String get razorpayKeySecret =>
      _getEnv('RAZORPAY_KEY_SECRET') ?? 'dummy_razorpay_key_secret';
  static const String saffarCaption = 'Ride with ease and comfort.';
}
