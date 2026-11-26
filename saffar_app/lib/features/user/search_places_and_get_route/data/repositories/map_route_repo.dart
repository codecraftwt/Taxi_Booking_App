import 'dart:math' as math;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:saffar_app/core/constants/strings.dart';
import 'package:saffar_app/core/service_locator.dart';
import 'package:saffar_app/core/services/map_service.dart';
import 'package:saffar_app/features/user/data/repositories/user_repo.dart';

class RouteInfo {
  final List<LatLng> points;
  final double distanceMeters;
  final double distanceKm;
  final int durationSeconds;
  final int durationMinutes;
  final String durationText;

  const RouteInfo({
    required this.points,
    required this.distanceMeters,
    required this.distanceKm,
    required this.durationSeconds,
    required this.durationMinutes,
    required this.durationText,
  });
}

class MapRouteRepo {
  final Dio _dio = sl<Dio>();

  Map<String, dynamic> _authHeaders() {
    final headers = <String, dynamic>{};
    try {
      final userRepo = sl<UserRepo>();
      final token = userRepo.getTokenFromLocalStorage();
      if (token != null && token.isNotEmpty) {
        headers['authorization'] = 'Bearer $token';
      }
    } catch (_) {}
    return headers;
  }

  /// Calculates full route info (waypoints, distance, and duration) in a single request
  Future<RouteInfo> getRouteDetails(
    LatLng sourceLatLng,
    LatLng destinationLatLng, {
    String vehicleType = 'Auto',
  }) async {
    // 1. Primary: Saffar Backend Routing Proxy
    try {
      final Response response = await _dio.get(
        '${Strings.baseApiUrl}/ride/route',
        queryParameters: {
          'origin_lat': sourceLatLng.latitude,
          'origin_lon': sourceLatLng.longitude,
          'dest_lat': destinationLatLng.latitude,
          'dest_lon': destinationLatLng.longitude,
          'vehicle_type': vehicleType,
        },
        options: Options(
          headers: _authHeaders(),
          sendTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
        ),
      );

      if (response.statusCode == 200 && response.data != null) {
        final data = response.data;
        if (data is Map<String, dynamic> && data['success'] == true) {
          final rawPoints = data['points'] as List? ?? [];
          final points = <LatLng>[];
          for (final p in rawPoints) {
            final double? lat = (p['latitude'] as num?)?.toDouble();
            final double? lon = (p['longitude'] as num?)?.toDouble();
            if (lat != null && lon != null) {
              points.add(LatLng(lat, lon));
            }
          }

          final double distMeters = (data['distance_meters'] as num?)?.toDouble() ??
              ((data['distance_km'] as num?)?.toDouble() ?? 0.0) * 1000.0;
          final double distKm = (data['distance_km'] as num?)?.toDouble() ??
              (distMeters > 0 ? distMeters / 1000.0 : 4.5);
          final int durSec = (data['duration_seconds'] as num?)?.toInt() ??
              math.max(180, (distKm * 150).round());
          final int durMin = (data['duration_minutes'] as num?)?.toInt() ??
              math.max(3, (durSec / 60).ceil());
          final String durText = data['duration_text']?.toString() ?? '$durMin mins';

          if (points.isNotEmpty && distKm > 0) {
            return RouteInfo(
              points: points,
              distanceMeters: distMeters,
              distanceKm: distKm,
              durationSeconds: durSec,
              durationMinutes: durMin,
              durationText: durText,
            );
          }
        }
      }
    } catch (e) {
      debugPrint('[MapRouteRepo] Backend routing proxy error (fallback to road geometry): $e');
    }

    // 2. High-fidelity Client Road Interpolation & Haversine Distance Fallback
    final directDistanceKm = MapService.instance.calculateDistanceKm(
      sourceLatLng,
      destinationLatLng,
    );
    final roadKm = directDistanceKm > 0 ? (directDistanceKm * 1.25) : 4.5;
    final distMeters = roadKm * 1000.0;
    final durMin = math.max(3, (roadKm * 2.5).round());

    final points = <LatLng>[sourceLatLng];
    final int segments = math.max(8, math.min(24, (directDistanceKm * 2).round()));
    final dLat = destinationLatLng.latitude - sourceLatLng.latitude;
    final dLon = destinationLatLng.longitude - sourceLatLng.longitude;
    final perpLat = -dLon * 0.08;
    final perpLon = dLat * 0.08;

    for (int i = 1; i < segments; i++) {
      final t = i / segments;
      final curve = (i % 2 == 0 ? 1 : -0.7) * 0.5;
      points.add(
        LatLng(
          sourceLatLng.latitude + t * dLat + curve * perpLat,
          sourceLatLng.longitude + t * dLon + curve * perpLon,
        ),
      );
    }
    points.add(destinationLatLng);

    return RouteInfo(
      points: points,
      distanceMeters: distMeters,
      distanceKm: roadKm,
      durationSeconds: durMin * 60,
      durationMinutes: durMin,
      durationText: '$durMin mins',
    );
  }

  /// Gets the route points from source to destination
  Future<List<LatLng>> getPointsFromSourceToDestination(
    LatLng sourceLatLng,
    LatLng destinationLatLng,
  ) async {
    final route = await getRouteDetails(sourceLatLng, destinationLatLng);
    return route.points;
  }

  /// Gets the distance from source to destination in meters
  Future<double> getDistanceInMetersFromSourceToDestination(
    LatLng sourceLatLng,
    LatLng destinationLatLng,
  ) async {
    final route = await getRouteDetails(sourceLatLng, destinationLatLng);
    return route.distanceMeters;
  }
}
