import 'package:latlong2/latlong.dart';
import 'package:saffar_app/core/models/driver.dart';
import 'package:saffar_app/core/utils/model_helper.dart';

import 'address.dart';
import 'package:saffar_app/core/models/user.dart';

/// Ride from a taxi from source to destination.
class Ride {
  const Ride({
    required this.id,
    required this.user,
    required this.driver,
    required this.sourceAddress,
    required this.destinationAddress,
    required this.startTime,
    this.endTime,
    required this.cancelled,
    required this.price,
    this.discountPrice,
    this.otp = '',
    this.vehicleType = '',
    this.paymentMethod = '',
    this.co2Saved = 0.0,
    this.rating = 0.0,
    this.status = 'created',
    this.durationMinutes = 0,
    this.actualDistanceKm = 0.0,
    this.tripStartedAt,
    this.completedAt,
  });

  final String id;
  final User user;
  final Driver driver;
  final Address sourceAddress;
  final Address destinationAddress;
  final DateTime startTime;
  final DateTime? endTime;
  final bool cancelled;
  final double price;
  final double? discountPrice;
  final String otp;
  final String vehicleType;
  final String paymentMethod;
  final double co2Saved;
  final double rating;
  final String status;
  final int durationMinutes;
  final double actualDistanceKm;
  final DateTime? tripStartedAt;
  final DateTime? completedAt;

  factory Ride.fromMap(Map<dynamic, dynamic> map) {
    ModelHelper.throwExceptionIfRequiredFieldsNotPresentInMap(
      'Ride',
      map,
      [
        'id',
      ],
    );

    final DateTime startTime = map['start_time'] != null
        ? (DateTime.tryParse(map['start_time'].toString()) ?? DateTime.now())
        : DateTime.now();

    final User parsedUser = (map['user'] != null && map['user'] is Map)
        ? User.fromMap(map['user'] as Map)
        : const User(id: 'user_unknown', name: 'User', phone: '');

    final Driver parsedDriver = (map['driver'] != null && map['driver'] is Map)
        ? Driver.fromMap(map['driver'] as Map)
        : const Driver(
            id: 'driver_unassigned',
            name: 'Driver Unassigned',
            phone: '',
            vehicleName: 'Saffar Vehicle',
            vehicleNumber: 'Pending',
            active: false,
            isOnline: false,
            verificationStatus: 'none',
            subscriptionStatus: 'none',
          );

    Address parsedSource;
    if (map['source_address'] != null &&
        map['source_address'] is Map &&
        map['source_address']['id'] != null &&
        map['source_address']['lat'] != null &&
        map['source_address']['lon'] != null) {
      try {
        parsedSource = Address.fromMap(map['source_address'] as Map);
      } catch (_) {
        parsedSource = Address(
          id: map['source_address']?['id']?.toString() ?? 'src_default',
          street: map['source_address']?['street']?.toString() ?? 'Pickup Location',
          latLng: const LatLng(16.7050, 74.2433),
        );
      }
    } else {
      parsedSource = Address(
        id: map['source_address']?['id']?.toString() ?? 'src_default',
        street: map['source_address']?['street']?.toString() ?? 'Pickup Location',
        latLng: const LatLng(16.7050, 74.2433),
      );
    }

    Address parsedDest;
    if (map['destination_address'] != null &&
        map['destination_address'] is Map &&
        map['destination_address']['id'] != null &&
        map['destination_address']['lat'] != null &&
        map['destination_address']['lon'] != null) {
      try {
        parsedDest = Address.fromMap(map['destination_address'] as Map);
      } catch (_) {
        parsedDest = Address(
          id: map['destination_address']?['id']?.toString() ?? 'dst_default',
          street: map['destination_address']?['street']?.toString() ?? 'Destination Location',
          latLng: const LatLng(16.7050, 74.2433),
        );
      }
    } else {
      parsedDest = Address(
        id: map['destination_address']?['id']?.toString() ?? 'dst_default',
        street: map['destination_address']?['street']?.toString() ?? 'Destination Location',
        latLng: const LatLng(16.7050, 74.2433),
      );
    }

    return Ride(
      id: map['id'].toString(),
      user: parsedUser,
      driver: parsedDriver,
      sourceAddress: parsedSource,
      destinationAddress: parsedDest,
      startTime: startTime,
      endTime: map['end_time'] != null
          ? DateTime.tryParse(map['end_time'].toString())
          : null,
      cancelled: map['cancelled'] == true || map['cancelled']?.toString() == 'true',
      price: map['price'] != null
          ? (double.tryParse(map['price'].toString()) ?? 0.0)
          : 0.0,
      discountPrice: map['discount_price'] != null
          ? double.tryParse(map['discount_price'].toString())
          : null,
      otp: map['otp']?.toString() ?? '',
      vehicleType: map['vehicle_type']?.toString() ??
          map['driver']?['vehicle_name']?.toString() ?? '',
      paymentMethod: map['payment_method']?.toString() ?? '',
      co2Saved: map['co2_saved'] != null
          ? double.tryParse(map['co2_saved'].toString()) ?? 0.0
          : 0.0,
      rating: map['driver']?['rating'] != null
          ? double.tryParse(map['driver']['rating'].toString()) ?? 5.0
          : 5.0,
      status: map['status'] != null
          ? map['status'].toString()
          : (map['cancelled'] == true ? 'cancelled' : 'completed'),
      durationMinutes: map['duration_minutes'] != null
          ? int.tryParse(map['duration_minutes'].toString()) ?? 0
          : 0,
      actualDistanceKm: map['actual_distance_km'] != null
          ? double.tryParse(map['actual_distance_km'].toString()) ?? 0.0
          : (map['distance_km'] != null
              ? double.tryParse(map['distance_km'].toString()) ?? 0.0
              : 0.0),
      tripStartedAt: map['trip_started_at'] != null
          ? DateTime.tryParse(map['trip_started_at'].toString())
          : null,
      completedAt: map['completed_at'] != null
          ? DateTime.tryParse(map['completed_at'].toString())
          : (map['end_time'] != null
              ? DateTime.tryParse(map['end_time'].toString())
              : null),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'status': status,
      'user_id': user.id,
      'driver_id': driver.id,
      'source_address': sourceAddress.toMap(),
      'destination_address': destinationAddress.toMap(),
      'start_time': startTime.toIso8601String(),
      'end_time': endTime?.toIso8601String(),
      'cancelled': cancelled,
      'price': price,
      'discount_price': discountPrice,
      'otp': otp,
      'vehicle_type': vehicleType,
      'payment_method': paymentMethod,
      'co2_saved': co2Saved,
      'duration_minutes': durationMinutes,
      'actual_distance_km': actualDistanceKm,
      'trip_started_at': tripStartedAt?.toIso8601String(),
      'completed_at': completedAt?.toIso8601String(),
    };
  }
}
