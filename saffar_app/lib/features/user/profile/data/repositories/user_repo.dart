import 'package:dio/dio.dart';
import 'package:hive_flutter/adapters.dart';
import 'package:saffar_app/core/constants/strings.dart';
import 'package:saffar_app/core/errors/custom_exception.dart';
import 'package:saffar_app/core/service_locator.dart';
import 'package:saffar_app/features/user/data/models/user.dart';

class UserRepo {
  final HiveInterface _hive = sl<HiveInterface>();
  final Dio _dio = sl<Dio>();
  Box? _userBox;

  /// Initialize User Repo.
  Future<void> initUserRepo() async {
    try {
      if (!_hive.isBoxOpen('user_box')) {
        _userBox = await _hive.openBox('user_box');
      } else {
        _userBox = _hive.box('user_box');
      }
    } catch (e) {
      throw CustomException(
        message: e.toString(),
      );
    }
  }

  /// Writes user map info to local storage
  Future<void> putUserMapInLocalStorage(Map<dynamic, dynamic> userMap) async {
    if (_userBox == null) await initUserRepo();

    try {
      await _userBox!.put('current_user', userMap);
    } catch (e) {
      throw const CustomException(
        message: 'Failed to store user info in local storage.',
      );
    }
  }

  /// Writes token to local storage
  Future<void> putTokenInLocalStorage(String token) async {
    if (_userBox == null) await initUserRepo();

    try {
      await _userBox!.put('token', token);
    } catch (e) {
      throw const CustomException(
        message: 'Failed to store token in local storage.',
      );
    }
  }

  /// Reads user map info from local storage
  Map<dynamic, dynamic> getUserMapFromLocalStorage() {
    if (_userBox == null) {
      throw const CustomException(message: 'User box is null.');
    }

    try {
      final data = _userBox!.get('current_user');
      if (data == null) {
        throw const CustomException(message: 'No user in local storage.');
      }
      return data;
    } catch (e) {
      throw const CustomException(
        message: 'Failed to get user info from local storage.',
      );
    }
  }

  /// Reads token from local storage
  String getTokenFromLocalStorage() {
    if (_userBox == null) {
      throw const CustomException(message: 'User box is null.');
    }

    try {
      final data = _userBox!.get('token');
      if (data == null) {
        throw const CustomException(message: 'No token in local storage.');
      }
      return data;
    } catch (e) {
      throw const CustomException(
        message: 'Failed to get token from local storage.',
      );
    }
  }

  /// Deletes token from local storage
  Future<bool> deleteTokenFromLocalStorage() async {
    if (_userBox == null) await initUserRepo();

    try {
      await _userBox!.delete('token');
      return true;
    } catch (e) {
      return false;
    }
  }

  /// Deletes user from local storage
  Future<bool> deleteUserFromLocalStorage() async {
    if (_userBox == null) await initUserRepo();

    try {
      await _userBox!.delete('current_user');
      return true;
    } catch (e) {
      return false;
    }
  }

  // ─── Remote API ──────────────────────────────────────────────

  /// Fetch user profile from backend
  Future<User> fetchUserProfile(String token, String userId) async {
    try {
      final response = await _dio.get(
        '${Strings.baseApiUrl}/user',
        queryParameters: {'id': userId},
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );

      final data = response.data as Map<String, dynamic>;
      final userMap = data['user'] as Map<String, dynamic>;
      return User.fromMap(userMap);
    } on DioException catch (e) {
      throw CustomException(
        message: e.response?.data?['error']?['message']?.toString() ??
            'Failed to fetch user profile',
      );
    }
  }

  /// Update user profile on backend
  Future<User> updateUserProfile(
    String token,
    Map<String, dynamic> fields,
  ) async {
    try {
      final response = await _dio.patch(
        '${Strings.baseApiUrl}/user',
        data: fields,
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );

      final data = response.data as Map<String, dynamic>;
      final userMap = data['user'] as Map<String, dynamic>;
      final user = User.fromMap(userMap);

      // Cache locally
      await putUserMapInLocalStorage(user.toMap());

      return user;
    } on DioException catch (e) {
      throw CustomException(
        message: e.response?.data?['error']?['message']?.toString() ??
            'Failed to update profile',
      );
    }
  }

  /// Submits support ticket or emergency report to backend
  Future<Map<String, dynamic>> submitSupportTicket(
    String token, {
    required String category,
    required String message,
    String? rideId,
  }) async {
    try {
      final response = await _dio.post(
        '${Strings.baseApiUrl}/user/support_ticket',
        data: {
          'category': category,
          'message': message,
          'ride_id': rideId,
        },
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw CustomException(
        message: e.response?.data?['error']?['message']?.toString() ??
            'Failed to submit support request',
      );
    }
  }

  /// Add money to user wallet via backend
  Future<User> addMoneyToWallet(String token, double amount) async {
    try {
      final response = await _dio.post(
        '${Strings.baseApiUrl}/user/wallet/add',
        data: {'amount': amount},
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );

      final data = response.data as Map<String, dynamic>;
      final userMap = data['user'] as Map<String, dynamic>;
      final user = User.fromMap(userMap);

      // Cache locally
      await putUserMapInLocalStorage(user.toMap());

      return user;
    } on DioException catch (e) {
      throw CustomException(
        message: e.response?.data?['error']?['message']?.toString() ??
            'Failed to add money to wallet',
      );
    }
  }

  /// Fetch user saved places from backend
  Future<List<Map<String, dynamic>>> fetchSavedPlaces(String token) async {
    try {
      final response = await _dio.get(
        '${Strings.baseApiUrl}/user/saved_places',
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );

      final data = response.data as Map<String, dynamic>;
      final list = data['saved_places'] as List<dynamic>? ?? [];
      return list.map((item) => Map<String, dynamic>.from(item as Map)).toList();
    } on DioException catch (e) {
      throw CustomException(
        message: e.response?.data?['error']?['message']?.toString() ??
            'Failed to fetch saved places',
      );
    }
  }

  /// Add a saved place on backend
  Future<Map<String, dynamic>> addSavedPlace(
    String token, {
    required String title,
    required String address,
    String type = 'other',
    double? lat,
    double? lon,
  }) async {
    try {
      final response = await _dio.post(
        '${Strings.baseApiUrl}/user/saved_places',
        data: {
          'title': title,
          'address': address,
          'type': type,
          if (lat != null) 'lat': lat,
          if (lon != null) 'lon': lon,
        },
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );

      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw CustomException(
        message: e.response?.data?['error']?['message']?.toString() ??
            'Failed to save place',
      );
    }
  }

  /// Update an existing saved place on backend
  Future<Map<String, dynamic>> updateSavedPlace(
    String token, {
    required String id,
    String? title,
    String? address,
    String? type,
    double? lat,
    double? lon,
  }) async {
    try {
      final response = await _dio.put(
        '${Strings.baseApiUrl}/user/saved_places/$id',
        data: {
          if (title != null) 'title': title,
          if (address != null) 'address': address,
          if (type != null) 'type': type,
          if (lat != null) 'lat': lat,
          if (lon != null) 'lon': lon,
        },
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );

      return response.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw CustomException(
        message: e.response?.data?['error']?['message']?.toString() ??
            'Failed to update saved place',
      );
    }
  }

  /// Delete a saved place by id on backend
  Future<void> deleteSavedPlace(String token, String id) async {
    try {
      await _dio.delete(
        '${Strings.baseApiUrl}/user/saved_places/$id',
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
    } on DioException catch (e) {
      throw CustomException(
        message: e.response?.data?['error']?['message']?.toString() ??
            'Failed to delete saved place',
      );
    }
  }
}
