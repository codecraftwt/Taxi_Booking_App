import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:location/location.dart';
import 'package:saffar_app/core/service_locator.dart';
import 'package:saffar_app/features/driver/data/repositories/driver_repo.dart';
import 'package:saffar_app/features/driver/services/driver_socket_service.dart';

class DriverLocationService {
  DriverLocationService._();
  static final DriverLocationService instance = DriverLocationService._();

  final Location _location = Location();
  final DriverRepo _driverRepo = sl<DriverRepo>();

  StreamSubscription<LocationData>? _subscription;
  Timer? _heartbeatTimer;
  String? _authToken;
  bool _isTracking = false;
  bool _isActiveTrip = false;
  bool _isSyncingLocation = false;
  String? _activeRideId;

  final ValueNotifier<LocationData?> currentLocationNotifier = ValueNotifier<LocationData?>(null);
  final ValueNotifier<bool> isTrackingNotifier = ValueNotifier<bool>(false);

  bool get isTracking => _isTracking;
  LocationData? get currentLocation => currentLocationNotifier.value;

  /// Seed initial location from known driver profile coordinates
  void seedInitialLocation(double lat, double lng) {
    if (currentLocationNotifier.value == null) {
      currentLocationNotifier.value = LocationData.fromMap({
        'latitude': lat,
        'longitude': lng,
        'accuracy': 5.0,
        'speed': 0.0,
        'heading': 0.0,
      });
    }
  }

  /// Check whether GPS service and permission are granted
  Future<bool> ensureLocationPermissionAndService() async {
    if (kIsWeb) {
      try {
        PermissionStatus permissionGranted = await _location.hasPermission();
        if (permissionGranted == PermissionStatus.denied) {
          permissionGranted = await _location.requestPermission();
        }
        return permissionGranted == PermissionStatus.granted ||
            permissionGranted == PermissionStatus.grantedLimited;
      } catch (e) {
        debugPrint('[Web Location Permission] $e');
        return true;
      }
    }

    // 1. Check if GPS service is turned on
    bool serviceEnabled = await _location.serviceEnabled();
    if (!serviceEnabled) {
      serviceEnabled = await _location.requestService();
      if (!serviceEnabled) {
        return false;
      }
    }

    // 2. Check permission status
    PermissionStatus permissionGranted = await _location.hasPermission();
    if (permissionGranted == PermissionStatus.denied) {
      permissionGranted = await _location.requestPermission();
      if (permissionGranted != PermissionStatus.granted &&
          permissionGranted != PermissionStatus.grantedLimited) {
        return false;
      }
    }

    if (permissionGranted == PermissionStatus.deniedForever) {
      return false;
    }

    return true;
  }

  /// Get single current location fix with defensive timeout
  Future<LocationData?> getCurrentLocation() async {
    try {
      final hasAccess = await ensureLocationPermissionAndService();
      if (!hasAccess) return currentLocationNotifier.value;
      final loc = await _location.getLocation().timeout(
        const Duration(seconds: 4),
        onTimeout: () => currentLocationNotifier.value ?? LocationData.fromMap({
          'latitude': 16.7028,
          'longitude': 74.2517,
        }),
      );
      if (loc != null) {
        currentLocationNotifier.value = loc;
      }
      return loc ?? currentLocationNotifier.value;
    } catch (e) {
      debugPrint('Error getting current location: $e');
      return currentLocationNotifier.value;
    }
  }

  /// Start continuous background location updates when driver goes online
  Future<bool> startLocationTracking({
    required String token,
    bool isActiveTrip = false,
  }) async {
    _authToken = token;
    _isActiveTrip = isActiveTrip;

    final hasAccess = await ensureLocationPermissionAndService();
    if (!hasAccess) return false;

    // Configure battery-efficient parameters
    await _configureLocationSettings(isActiveTrip);

    // Request system background location execution and set persistent notification
    try {
      if (!kIsWeb) {
        await _location.changeNotificationOptions(
          channelName: 'Saffar Driver Live Location',
          title: 'Saffar Driver is Online',
          description: 'Tracking live GPS location for incoming passenger bookings',
          iconName: 'mipmap/ic_launcher',
        );
        await _location.enableBackgroundMode(enable: true);
      }
    } catch (e) {
      debugPrint('Background mode notification error (silent fallback): $e');
    }

    // Cancel any previous stream
    await stopLocationTracking();

    _isTracking = true;
    isTrackingNotifier.value = true;

    // Grab immediate fix asynchronously without blocking stream registration
    getCurrentLocation().then((initialFix) {
      final fixToSend = initialFix ?? currentLocationNotifier.value;
      if (fixToSend != null && fixToSend.latitude != null && fixToSend.longitude != null) {
        _sendLocationToServer(fixToSend);
      }
    }).catchError((e) {
      debugPrint('[Initial GPS fix err] $e');
      if (currentLocationNotifier.value != null) {
        _sendLocationToServer(currentLocationNotifier.value!);
      }
    });

    DateTime lastSentTime = DateTime.now();

    _subscription = _location.onLocationChanged.listen(
      (LocationData loc) {
        currentLocationNotifier.value = loc;

        // Throttle updates: minimum 4s during active trip, 8s during idle online
        final minIntervalSecs = _isActiveTrip ? 4 : 8;
        if (DateTime.now().difference(lastSentTime).inSeconds >= minIntervalSecs) {
          lastSentTime = DateTime.now();
          _sendLocationToServer(loc);
        }
      },
      onError: (err) {
        debugPrint('Location stream error: $err');
      },
    );

    // Periodic telemetry heartbeat (every 15s) ensuring stationary drivers remain fresh in Redis GEO and DB
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (!_isTracking) return;
      try {
        var fix = currentLocationNotifier.value;
        if (fix == null || fix.latitude == null || fix.longitude == null) {
          fix = await getCurrentLocation();
        }
        if (fix != null && fix.latitude != null && fix.longitude != null) {
          await _sendLocationToServer(fix);
        }
      } catch (e) {
        debugPrint('[Driver Heartbeat] $e');
      }
    });

    return true;
  }

  /// Update tracking interval mode (e.g. switch to active trip mode)
  Future<void> setActiveTripMode(bool isActiveTrip, [String? rideId]) async {
    _isActiveTrip = isActiveTrip;
    _activeRideId = rideId;
    if (_isTracking) {
      await _configureLocationSettings(isActiveTrip);
    }
  }

  Future<void> _configureLocationSettings(bool isActiveTrip) async {
    try {
      await _location.changeSettings(
        accuracy: isActiveTrip ? LocationAccuracy.high : LocationAccuracy.balanced,
        interval: isActiveTrip ? 4000 : 8000,
        distanceFilter: isActiveTrip ? 5 : 10,
      );
    } catch (e) {
      debugPrint('Error configuring location settings: $e');
    }
  }

  Future<void> _sendLocationToServer(LocationData loc) async {
    if (loc.latitude == null || loc.longitude == null) return;

    // 1. Instant zero-overhead telemetry broadcast over WebSocket
    try {
      if (DriverSocketService.instance.isConnected) {
        DriverSocketService.instance.updateLocation(
          latitude: loc.latitude!,
          longitude: loc.longitude!,
          heading: loc.heading,
          speed: loc.speed,
          rideId: _activeRideId,
        );
      }
    } catch (sockErr) {
      debugPrint('[Socket Location Telemetry Error] $sockErr');
    }

    // 2. Authoritative database & Redis persistence over HTTP
    if (_authToken != null && !_isSyncingLocation) {
      _isSyncingLocation = true;
      try {
        await _driverRepo.updateDriverLocation(
          token: _authToken!,
          latitude: loc.latitude!,
          longitude: loc.longitude!,
          heading: loc.heading,
          speed: loc.speed,
          timestamp: DateTime.now(),
        );
      } catch (e) {
        debugPrint('Silent location sync error: $e');
      } finally {
        _isSyncingLocation = false;
      }
    }
  }

  /// Stop location updates when going offline or logging out
  Future<void> stopLocationTracking() async {
    _isTracking = false;
    _isSyncingLocation = false;
    _activeRideId = null;
    isTrackingNotifier.value = false;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    await _subscription?.cancel();
    _subscription = null;
  }
}

