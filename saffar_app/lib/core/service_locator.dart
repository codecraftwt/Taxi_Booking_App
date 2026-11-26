import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:saffar_app/core/constants/strings.dart';
// Driver Repositories
import 'package:saffar_app/features/driver/data/repositories/driver_repo.dart';

// User / Customer Repositories
import 'package:saffar_app/features/user/ride/data/repositories/ride_repo.dart';
import 'package:saffar_app/features/user/profile/data/repositories/user_repo.dart';
import 'package:saffar_app/features/user/search_places_and_get_route/data/repositories/map_route_repo.dart';
import 'package:saffar_app/features/user/search_places_and_get_route/data/repositories/search_places_repo.dart';

// Shared Repositories & Services
import 'package:saffar_app/features/location/data/repositories/location_repo.dart';
import 'package:saffar_app/features/payment/data/repositories/razorpay_repo.dart';
import 'package:saffar_app/features/authentication/data/repositories/auth_repo.dart';
import 'package:saffar_app/core/services/validator_service.dart';
import 'package:uuid/uuid.dart';

final GetIt sl = GetIt.instance;

Future<void> setUpServices() async {
  // ---------- External Services ----------
  final Dio dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      sendTimeout: const Duration(seconds: 10),
      headers: {
        'Accept': 'application/json',
      },
    ),
  );

  // Auto-failover interceptor across candidate addresses (emulator 10.0.2.2 vs LAN IP vs USB localhost)
  dio.interceptors.add(
    InterceptorsWrapper(
      onError: (DioException error, ErrorInterceptorHandler handler) async {
        if (error.type == DioExceptionType.connectionTimeout ||
            error.type == DioExceptionType.connectionError) {
          final requestOptions = error.requestOptions;
          final retried = requestOptions.extra['retry_attempted'] == true;

          if (!retried &&
              !kIsWeb &&
              defaultTargetPlatform == TargetPlatform.android) {
            final currentUrl = requestOptions.path;
            final currentBase = Strings.baseApiUrl;
            final candidates = Strings.getCandidateUrls(currentUrl);

            for (final candidate in candidates) {
              if (candidate != currentBase &&
                  !currentUrl.startsWith(candidate)) {
                try {
                  final newPath =
                      currentUrl.replaceFirst(currentBase, candidate);
                  if (newPath == currentUrl) continue;

                  debugPrint(
                      '[DioFailover] Retrying $currentUrl with candidate $newPath');

                  final newOptions = Options(
                    method: requestOptions.method,
                    headers: requestOptions.headers,
                    responseType: requestOptions.responseType,
                    contentType: requestOptions.contentType,
                    extra: {...requestOptions.extra, 'retry_attempted': true},
                  );

                  final response = await dio.request(
                    newPath,
                    data: requestOptions.data,
                    queryParameters: requestOptions.queryParameters,
                    options: newOptions,
                  );

                  Strings.setBaseApiUrl(candidate);
                  return handler.resolve(response);
                } catch (_) {
                  // Try next candidate
                }
              }
            }
          }
        }
        return handler.next(error);
      },
    ),
  );

  sl.registerSingleton<Dio>(dio);
  sl.registerSingleton<HiveInterface>(Hive);
  sl.registerSingleton<Uuid>(const Uuid());
  sl.registerSingleton<Razorpay>(Razorpay());

  // ---------- Internal Services ----------
  sl.registerSingleton<ValidatorService>(ValidatorService());

  // ---------- Repos ----------
  sl.registerSingleton<UserRepo>(UserRepo());
  sl.registerSingleton<DriverRepo>(DriverRepo());
  sl.registerSingleton<AuthRepo>(AuthRepo());
  sl.registerSingleton<RideRepo>(RideRepo());
  sl.registerSingleton<SearchPlacesRepo>(SearchPlacesRepo());
  sl.registerSingleton<MapRouteRepo>(MapRouteRepo());
  sl.registerSingleton<LocationRepo>(LocationRepo());
  sl.registerSingleton<RazorpayRepo>(RazorpayRepo());
}
