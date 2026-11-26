import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:saffar_app/core/constants/strings.dart';
import 'package:saffar_app/core/errors/custom_exception.dart';
import 'package:saffar_app/core/service_locator.dart';
import 'package:saffar_app/features/user/data/repositories/user_repo.dart';

class RazorpayRepo {
  final Dio _dio = sl<Dio>();
  final Razorpay _razorpay = sl<Razorpay>();

  Map<String, dynamic> _authHeaders([String? token]) {
    String? t = token;
    if (t == null || t.isEmpty) {
      try {
        final userRepo = sl<UserRepo>();
        t = userRepo.getTokenFromLocalStorage();
      } catch (_) {}
    }
    final headers = <String, dynamic>{};
    if (t != null && t.isNotEmpty) {
      headers['authorization'] = 'Bearer $t';
    }
    return headers;
  }

  /// Creates a Razorpay order securely via Saffar Backend
  Future<Map<String, dynamic>> createRidePaymentOrder({
    required String rideId,
    double? amount,
    String? token,
    String method = 'UPI',
  }) async {
    try {
      final response = await _dio.post(
        '${Strings.baseApiUrl}/payment/create-order',
        data: {
          'ride_id': rideId,
          if (amount != null && amount > 0) 'amount': amount,
          'method': method,
        },
        options: Options(headers: _authHeaders(token)),
      );

      if (response.statusCode == 200 && response.data != null) {
        return Map<String, dynamic>.from(response.data as Map);
      }
      throw CustomException(message: 'Failed to create payment order');
    } on DioException catch (e) {
      throw CustomException(
        code: e.response?.data?['error']?['code']?.toString(),
        message: e.response?.data?['error']?['message']?.toString() ??
            'Unable to initialize payment order.',
      );
    } catch (e) {
      throw CustomException(message: e.toString());
    }
  }

  /// Verifies a Razorpay payment signature via Saffar Backend
  Future<Map<String, dynamic>> verifyRidePayment({
    required String rideId,
    required String orderId,
    required String paymentId,
    required String signature,
    String? token,
    String method = 'UPI',
  }) async {
    try {
      final response = await _dio.post(
        '${Strings.baseApiUrl}/payment/verify-payment',
        data: {
          'ride_id': rideId,
          'order_id': orderId,
          'payment_id': paymentId,
          'signature': signature,
          'method': method,
        },
        options: Options(headers: _authHeaders(token)),
      );

      if (response.statusCode == 200 && response.data != null) {
        return Map<String, dynamic>.from(response.data as Map);
      }
      throw CustomException(message: 'Failed to verify payment');
    } on DioException catch (e) {
      throw CustomException(
        code: e.response?.data?['error']?['code']?.toString(),
        message: e.response?.data?['error']?['message']?.toString() ??
            'Payment verification failed.',
      );
    } catch (e) {
      throw CustomException(message: e.toString());
    }
  }

  /// Opens Razorpay Checkout sheet
  void openCheckout({
    required String keyId,
    required dynamic amountMinor,
    required String orderId,
    String description = 'Ride Fare Payment',
    String? customerName,
    String? customerPhone,
    String? customerEmail,
  }) {
    final int amount = (amountMinor is num)
        ? amountMinor.toInt()
        : (int.tryParse(amountMinor?.toString() ?? '0') ?? 0);

    final Map<String, dynamic> options = {
      'key': keyId.isNotEmpty ? keyId : Strings.razorpayKeyId,
      'amount': amount,
      'name': 'Saffar Ride',
      'order_id': orderId,
      'description': description,
      'timeout': 180,
      'prefill': {
        'contact': customerPhone ?? '',
        'email': customerEmail ?? 'passenger@saffar.in',
        'name': customerName ?? 'Passenger',
      },
      'theme': {
        'color': '#F2994A',
      },
    };

    _razorpay.open(options);
  }

  /// Compatibility method for existing legacy callers
  Future<void> payViaRazorpay(
    double amount,
    String phone,
  ) async {
    try {
      final double finalAmount =
          double.parse(amount.toStringAsFixed(2)) * 100.0;

      final Map<String, dynamic> options = {
        'key': Strings.razorpayKeyId,
        'amount': finalAmount.toInt(),
        'name': 'Saffar',
        'timeout': 60,
        'prefill': {'contact': phone, 'email': 'passenger@saffar.in'},
        'theme': {
          'color': '#F2994A',
        },
      };

      _razorpay.open(options);
    } catch (e) {
      throw CustomException(message: e.toString());
    }
  }
}
