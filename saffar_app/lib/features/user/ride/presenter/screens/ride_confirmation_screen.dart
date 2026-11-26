import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:saffar_app/core/config/map_config.dart';
import 'package:saffar_app/core/palette.dart';
import 'package:saffar_app/core/service_locator.dart';
import 'package:saffar_app/core/services/map_service.dart';
import 'package:saffar_app/core/widgets/map_marker_widgets.dart';
import 'package:saffar_app/features/ride/data/repositories/ride_repo.dart';
import 'package:saffar_app/features/driver/data/repositories/driver_repo.dart';
import 'package:saffar_app/features/user/ride/services/customer_socket_service.dart';
import 'package:saffar_app/features/location/data/repositories/location_repo.dart';
import 'package:saffar_app/features/search_places_and_get_route/data/repositories/map_route_repo.dart';
import 'package:saffar_app/features/ride/presenter/screens/active_trip_screen.dart';
import 'package:saffar_app/features/user/presenter/cubits/user_cubit.dart';
import 'package:saffar_app/features/user/ride/presenter/widgets/searching_driver_sheet.dart';
import 'package:saffar_app/features/user/ride/presenter/screens/searching_for_driver_screen.dart';

class RideOptionItem {
  const RideOptionItem({
    required this.id,
    required this.name,
    this.badge,
    this.badgeBg,
    this.badgeTextColor,
    required this.capacity,
    required this.etaText,
    required this.featureText,
    required this.price,
    this.originalPrice,
    this.bottomTag,
    this.bottomTagColor,
    required this.icon,
    this.iconColor,
    this.iconBg,
  });

  final String id;
  final String name;
  final String? badge;
  final Color? badgeBg;
  final Color? badgeTextColor;
  final int capacity;
  final String etaText;
  final String featureText;
  final int price;
  final int? originalPrice;
  final String? bottomTag;
  final Color? bottomTagColor;
  final IconData icon;
  final Color? iconColor;
  final Color? iconBg;
}

class RideConfirmationScreen extends StatefulWidget {
  const RideConfirmationScreen({
    Key? key,
    this.pickupText = '',
    this.destinationText = '',
    this.distanceText = '',
    this.durationText = '',
    this.pickupLat,
    this.pickupLon,
    this.destLat,
    this.destLon,
  }) : super(key: key);

  static const String routeName = '/ride_confirmation';

  final String pickupText;
  final String destinationText;
  final String distanceText;
  final String durationText;
  final double? pickupLat;
  final double? pickupLon;
  final double? destLat;
  final double? destLon;

  @override
  State<RideConfirmationScreen> createState() => _RideConfirmationScreenState();
}

class _RideConfirmationScreenState extends State<RideConfirmationScreen> {
  late final MapController _mapController;

  late LatLng _pickupLocation;
  late LatLng _destinationLocation;

  List<LatLng> _routePoints = [];
  String _selectedOptionId = 'auto';
  String _selectedPayment = 'Cash';
  final String _appliedCoupon = 'SAVE30 applied';

  List<RideOptionItem> _options = [];
  double? _calculatedRouteKm;

  double get _parsedDistanceKm {
    if (_calculatedRouteKm != null && _calculatedRouteKm! > 0) {
      return _calculatedRouteKm!;
    }
    final raw = widget.distanceText.replaceAll(RegExp(r'[^0-9.]'), '');
    final parsed = double.tryParse(raw);
    if (parsed != null && parsed > 0) return parsed;
    final distKm = const Distance().as(
      LengthUnit.Kilometer,
      _pickupLocation,
      _destinationLocation,
    );
    return distKm > 0 ? (distKm * 1.25) : 4.5;
  }

  String get _displayDistanceText {
    if (_calculatedRouteKm != null && _calculatedRouteKm! > 0) {
      return '${_calculatedRouteKm!.toStringAsFixed(1)} km';
    }
    if (widget.distanceText.isNotEmpty) return widget.distanceText;
    return '${_parsedDistanceKm.toStringAsFixed(1)} km';
  }

  int getVehicleDurationMinutes(String optionId, double distanceKm) {
    final isHighway = distanceKm >= 15.0;
    double speedKmh;
    switch (optionId.toLowerCase()) {
      case 'bike':
        speedKmh = isHighway ? 50.0 : 32.0;
        break;
      case 'auto':
        speedKmh = isHighway ? 38.0 : 22.0;
        break;
      case 'mini':
      case 'car':
        speedKmh = isHighway ? 65.0 : 26.0;
        break;
      case 'sedan':
        speedKmh = isHighway ? 72.0 : 28.0;
        break;
      default:
        speedKmh = isHighway ? 50.0 : 24.0;
    }
    final hours = distanceKm / speedKmh;
    return math.max(3, (hours * 60).round());
  }

  String _formatDuration(int mins) {
    if (mins < 60) {
      return '$mins mins';
    }
    final hrs = mins ~/ 60;
    final remMins = mins % 60;
    if (remMins == 0) {
      return '$hrs hr';
    }
    return '${hrs}h ${remMins}m';
  }

  String _formatDropTime(int durationMins) {
    final dropTime = DateTime.now().add(Duration(minutes: durationMins));
    final hour = dropTime.hour > 12 ? dropTime.hour - 12 : (dropTime.hour == 0 ? 12 : dropTime.hour);
    final minute = dropTime.minute.toString().padLeft(2, '0');
    final period = dropTime.hour >= 12 ? 'PM' : 'AM';
    return 'Drop $hour:$minute $period';
  }

  String get _displayDurationText {
    final mins = getVehicleDurationMinutes(_selectedOptionId, _parsedDistanceKm);
    return _formatDuration(mins);
  }

  LatLng get _initialMapCenter {
    if (_routePoints.isNotEmpty) {
      return LatLngBounds.fromPoints(_routePoints).center;
    }
    return LatLng(
      (_pickupLocation.latitude + _destinationLocation.latitude) / 2,
      (_pickupLocation.longitude + _destinationLocation.longitude) / 2,
    );
  }

  void _fitRouteBounds() {
    if (!mounted) return;
    final pts = _routePoints.isNotEmpty
        ? _routePoints
        : [_pickupLocation, _destinationLocation];
    if (pts.isEmpty) return;

    void attemptFit() {
      if (!mounted) return;
      try {
        MapService.instance.fitCameraToBounds(
          _mapController,
          pts,
          padding: const EdgeInsets.only(top: 80, bottom: 20, left: 50, right: 50),
        );
      } catch (e) {
        debugPrint('[RideConfirmation] fitCameraToBounds error: $e');
      }
    }

    attemptFit();
    Future.delayed(const Duration(milliseconds: 200), attemptFit);
    Future.delayed(const Duration(milliseconds: 500), attemptFit);
  }

  @override
  void initState() {
    super.initState();
    _mapController = MapController();

    _pickupLocation = (widget.pickupLat != null && widget.pickupLon != null)
        ? LatLng(widget.pickupLat!, widget.pickupLon!)
        : MapConfig.defaultCenter;

    _destinationLocation = (widget.destLat != null && widget.destLon != null)
        ? LatLng(widget.destLat!, widget.destLon!)
        : MapConfig.defaultCenter;

    _initializeLocationsAndLoadRoute();

    _buildOptionsFromFares(null);
    _fetchLiveFares();
    CustomerSocketService.instance.fareUpdatedNotifier.addListener(_onFareConfigUpdated);
  }

  @override
  void dispose() {
    CustomerSocketService.instance.fareUpdatedNotifier.removeListener(_onFareConfigUpdated);
    _mapController.dispose();
    super.dispose();
  }

  void _onFareConfigUpdated() {
    _fetchLiveFares();
  }

  Future<void> _fetchLiveFares() async {
    try {
      final fares = await sl<DriverRepo>().getVehicleFares();
      if (fares.isNotEmpty && mounted) {
        setState(() {
          _buildOptionsFromFares(fares);
        });
      }
    } catch (_) {}
  }

  void _buildOptionsFromFares(List<Map<String, dynamic>>? fares) {
    Map<String, dynamic>? findFare(String cat) {
      if (fares == null) return null;
      try {
        return fares.firstWhere(
          (f) => f['category']?.toString().toLowerCase() == cat.toLowerCase(),
          orElse: () => {},
        );
      } catch (_) {
        return null;
      }
    }

    int calcPrice(Map<String, dynamic>? f, double defaultBase, double defaultPerKm, double defaultMin, int durationMins) {
      final base = (f?['base_fare'] as num?)?.toDouble() ?? defaultBase;
      final perKm = (f?['per_km'] as num?)?.toDouble() ?? defaultPerKm;
      final perMin = (f?['per_minute'] as num?)?.toDouble() ?? 1.5;
      final minFare = (f?['minimum_fare'] as num?)?.toDouble() ?? defaultMin;
      final total = base + (_parsedDistanceKm * perKm) + (durationMins * perMin);
      return math.max(minFare.round(), total.round());
    }

    final bikeMins = getVehicleDurationMinutes('bike', _parsedDistanceKm);
    final autoMins = getVehicleDurationMinutes('auto', _parsedDistanceKm);
    final carMins = getVehicleDurationMinutes('mini', _parsedDistanceKm);
    final sedanMins = getVehicleDurationMinutes('sedan', _parsedDistanceKm);

    final bikeFare = findFare('Bike');
    final autoFare = findFare('Auto');
    final carFare = findFare('Car');
    final sedanFare = findFare('Prime Sedan') ?? findFare('Sedan');

    final bikeP = calcPrice(bikeFare, 20.0, 8.0, 30.0, bikeMins);
    final autoP = calcPrice(autoFare, 30.0, 12.0, 40.0, autoMins);
    final carP = calcPrice(carFare, 50.0, 15.0, 70.0, carMins);
    final sedanP = calcPrice(sedanFare, 70.0, 18.0, 90.0, sedanMins);

    _options = [
      RideOptionItem(
        id: 'bike',
        name: 'Saffar Bike',
        badge: 'FASTEST',
        badgeBg: const Color(0xFFE0F2FE),
        badgeTextColor: const Color(0xFF0369A1),
        capacity: 1,
        etaText: '2 min away',
        featureText: _formatDropTime(bikeMins),
        price: bikeP,
        originalPrice: bikeP > 30 ? bikeP + 15 : null,
        icon: Icons.two_wheeler_rounded,
        iconBg: const Color(0xFFEFF6FF),
        iconColor: const Color(0xFF1E3A8A),
      ),
      RideOptionItem(
        id: 'auto',
        name: 'Saffar Auto',
        badge: 'POPULAR',
        badgeBg: const Color(0xFFFFEDD5),
        badgeTextColor: const Color(0xFFC2410C),
        capacity: 3,
        etaText: '3 min away',
        featureText: _formatDropTime(autoMins),
        price: autoP,
        bottomTag: 'Eco Save',
        bottomTagColor: const Color(0xFF10B981),
        icon: Icons.electric_rickshaw_rounded,
        iconBg: const Color(0xFFFFEFE7),
        iconColor: const Color(0xFFFF6B00),
      ),
      RideOptionItem(
        id: 'mini',
        name: 'Mini Cab',
        capacity: 4,
        etaText: '4 min away',
        featureText: _formatDropTime(carMins),
        price: carP,
        bottomTag: 'Standard',
        bottomTagColor: const Color(0xFF64748B),
        icon: Icons.directions_car_filled_rounded,
        iconBg: const Color(0xFFF1F5F9),
        iconColor: const Color(0xFF173B67),
      ),
      RideOptionItem(
        id: 'sedan',
        name: 'Prime Sedan',
        capacity: 4,
        etaText: '6 min away',
        featureText: _formatDropTime(sedanMins),
        price: sedanP,
        icon: Icons.local_taxi_rounded,
        iconBg: const Color(0xFFF1F5F9),
        iconColor: const Color(0xFF173B67),
      ),
    ];
  }

  Future<void> _initializeLocationsAndLoadRoute() async {
    // 1. Acquire pickup GPS if missing
    if (widget.pickupLat == null || widget.pickupLon == null) {
      try {
        final loc = await sl<LocationRepo>().getCurrentLatLng();
        if (loc != null && mounted) {
          setState(() {
            _pickupLocation = loc;
          });
        }
      } catch (_) {}
    }

    // 2. Validate destination coordinates:
    // If destination coords were omitted, or if destination was set to the default center / pickup
    // while the destinationText is a specific destination (like Ichalkaranji, etc.), geocode destinationText!
    final bool destCoordsMissing = widget.destLat == null || widget.destLon == null;
    final bool sameCoords = (_destinationLocation.latitude - _pickupLocation.latitude).abs() < 0.001 &&
        (_destinationLocation.longitude - _pickupLocation.longitude).abs() < 0.001;
    final bool isDefaultCenter = (_destinationLocation.latitude - MapConfig.defaultCenter.latitude).abs() < 0.001 &&
        (_destinationLocation.longitude - MapConfig.defaultCenter.longitude).abs() < 0.001;

    final destText = widget.destinationText.trim();
    if (destText.isNotEmpty && (destCoordsMissing || sameCoords || (isDefaultCenter && !destText.toLowerCase().contains('station')))) {
      try {
        final matches = await sl<RideRepo>().searchPlaces(
          destText,
          latitude: _pickupLocation.latitude,
          longitude: _pickupLocation.longitude,
        );
        if (matches.isNotEmpty) {
          final first = matches.first;
          final dLat = (first['lat'] as num?)?.toDouble();
          final dLon = (first['lon'] as num?)?.toDouble();
          if (dLat != null && dLon != null && mounted) {
            setState(() {
              _destinationLocation = LatLng(dLat, dLon);
            });
          }
        }
      } catch (e) {
        debugPrint('[RideConfirmation] Geocode destination error: $e');
      }
    }

    // 3. Load full route with exact road distance and waypoints
    await _loadRoute();
  }

  Future<void> _loadRoute() async {
    try {
      final routeInfo = await sl<MapRouteRepo>().getRouteDetails(
        _pickupLocation,
        _destinationLocation,
        vehicleType: _selectedOption.name,
      );

      if (mounted) {
        setState(() {
          _routePoints = routeInfo.points;
          _calculatedRouteKm = routeInfo.distanceKm;
        });

        _buildOptionsFromFares(null);
        _fetchLiveFares();
        _fitRouteBounds();
      }
    } catch (e) {
      debugPrint('[RideConfirmation] Error loading route: $e');
    }
  }

  RideOptionItem get _selectedOption => _options.firstWhere(
        (o) => o.id == _selectedOptionId,
        orElse: () => _options[1],
      );

  void _showPaymentPicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Select Payment Method',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.payments_outlined, color: Palette.tertiary),
              title: const Text('Cash to Driver'),
              trailing: _selectedPayment == 'Cash'
                  ? const Icon(Icons.check_circle, color: Palette.primary)
                  : null,
              onTap: () {
                setState(() => _selectedPayment = 'Cash');
                Navigator.pop(ctx);
              },
            ),
            ListTile(
              leading: const Icon(Icons.qr_code_rounded, color: Palette.primary),
              title: const Text('Online / UPI / Card (Razorpay)'),
              subtitle: const Text('Pay driver securely via Razorpay', style: TextStyle(fontSize: 12)),
              trailing: _selectedPayment == 'Online (Razorpay)' || _selectedPayment == 'UPI'
                  ? const Icon(Icons.check_circle, color: Palette.primary)
                  : null,
              onTap: () {
                setState(() => _selectedPayment = 'Online (Razorpay)');
                Navigator.pop(ctx);
              },
            ),
            Builder(
              builder: (innerCtx) {
                final walletBalance =
                    context.watch<UserCubit>().state.currentUser?.walletBalance ?? 1240.0;
                return ListTile(
                  leading: const Icon(Icons.account_balance_wallet_outlined,
                      color: Palette.secondary),
                  title: Text('Saffar Wallet (₹${walletBalance.toStringAsFixed(2)})'),
                  trailing: _selectedPayment == 'Saffar Wallet'
                      ? const Icon(Icons.check_circle, color: Palette.primary)
                      : null,
                  onTap: () {
                    setState(() => _selectedPayment = 'Saffar Wallet');
                    Navigator.pop(ctx);
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  bool _isBooking = false;

  Future<void> _bookRide() async {
    final selected = _selectedOption;

    if (_selectedPayment == 'Saffar Wallet') {
      final currentWallet =
          context.read<UserCubit>().state.currentUser?.walletBalance ?? 0.0;
      if (currentWallet < selected.price) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Insufficient Wallet balance (₹${currentWallet.toStringAsFixed(0)}). Please add money or choose Cash / UPI.'),
            backgroundColor: Palette.error,
          ),
        );
        return;
      }
    }

    setState(() => _isBooking = true);

    try {
      final res = await sl<RideRepo>().bookRide(
        vehicleType: selected.name,
        price: selected.price.toDouble(),
        sourceAddress: widget.pickupText,
        destinationAddress: widget.destinationText,
        sourceLat: _pickupLocation.latitude,
        sourceLon: _pickupLocation.longitude,
        destLat: _destinationLocation.latitude,
        destLon: _destinationLocation.longitude,
        paymentMethod: 'Paid via $_selectedPayment',
      );

      if (!mounted) return;

      final rideId = res['ride_id']?.toString() ?? '';
      final otp = res['otp']?.toString() ?? '';
      final driver = res['driver'] as Map<String, dynamic>?;

      void navigateToActiveTrip(Map<String, dynamic> d) {
        Navigator.pushReplacementNamed(
          context,
          ActiveTripScreen.routeName,
          arguments: {
            'ride_id': rideId,
            'otp': otp,
            'driver_name': d['name'] ?? 'Driver',
            'vehicle_name': d['vehicle_name'] ?? d['vehicle_model'] ?? selected.name,
            'vehicle_number': d['vehicle_number'] ?? '',
            'driver_trips': d['total_trips'] ?? '',
            'driver_rating': d['rating']?.toString() ?? '5.0',
            'driver_phone': d['phone'] ?? '',
            'driver_image_url': d['image_url'],
            'ride_type': '${selected.name} Ride',
            'fare': '₹${selected.price}.00',
            'pickup_spot': widget.pickupText,
          },
        );
      }

      // If driver was immediately assigned (direct assignment)
      if (driver != null) {
        navigateToActiveTrip(driver);
        return;
      }

      // Real-time matching dispatch: navigate directly to dedicated SearchingForDriverScreen
      Navigator.pushReplacementNamed(
        context,
        SearchingForDriverScreen.routeName,
        arguments: {
          'ride_id': rideId,
          'otp': otp,
          'vehicle_type': selected.name,
          'fare': selected.price.toDouble(),
          'pickup_address': widget.pickupText,
          'destination_address': widget.destinationText,
          'distance_text': widget.distanceText,
          'duration_text': widget.durationText,
          'payment_method': _selectedPayment,
        },
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Booking error: $e'),
            backgroundColor: Palette.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isBooking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<UserCubit>().state.currentUser;
    final selectedOption = _selectedOption;

    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Column(
          children: [
            // 1. Top Bar
            _buildTopAppBar(user?.imageUrl),

            // 2. Map Section with Floating Distance Pill & Target Button
            Expanded(
              flex: 4,
              child: Stack(
                children: [
                  FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: _initialMapCenter,
                      initialZoom: 11.0,
                      onMapReady: () {
                        _fitRouteBounds();
                      },
                    ),
                    children: [
                      MapService.instance.buildTileLayer(),
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: _routePoints.isNotEmpty
                                ? _routePoints
                                : [_pickupLocation, _destinationLocation],
                            color: MapConfig.routeColor,
                            strokeWidth: 4.8,
                            borderColor: Colors.white,
                            borderStrokeWidth: 2.0,
                          ),
                        ],
                      ),
                      MarkerLayer(
                        markers: [
                          MapMarkerWidgets.buildPickupMarker(
                            _pickupLocation,
                            label: widget.pickupText.isNotEmpty ? widget.pickupText : 'Pickup Location',
                          ),
                          MapMarkerWidgets.buildDestinationMarker(
                            _destinationLocation,
                            label: widget.destinationText.isNotEmpty ? widget.destinationText : 'Destination',
                          ),
                        ],
                      ),
                    ],
                  ),

                  // Attribution overlay
                  MapService.instance.buildAttributionWidget(context),

                  // Floating Distance & Time Pill (Top Center of Map)
                  Positioned(
                    top: 12,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.25),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.navigation_rounded,
                                color: Color(0xFF10B981), size: 14),
                            const SizedBox(width: 6),
                            Text(
                              '$_displayDistanceText • $_displayDurationText',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // Re-center Target Button (Top Right of Map)
                  Positioned(
                    top: 12,
                    right: 14,
                    child: GestureDetector(
                      onTap: () {
                        _fitRouteBounds();
                      },
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.12),
                              blurRadius: 6,
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.my_location_rounded,
                          color: Palette.neutral,
                          size: 20,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // 3. Bottom Sheet: Route Pill, Available Rides, Payment, and CTA Button
            Expanded(
              flex: 6,
              child: Container(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black12,
                      blurRadius: 16,
                      offset: Offset(0, -4),
                    ),
                  ],
                ),
                child: ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  children: [
                    // Drag Handle
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Route Summary Pill: Pickup -> Destination
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.circle, color: Color(0xFF10B981), size: 8),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              widget.pickupText,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: Palette.neutral,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 6),
                            child: Icon(Icons.arrow_forward_rounded,
                                size: 14, color: Color(0xFF64748B)),
                          ),
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFF6B00),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              widget.destinationText,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: Palette.neutral,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          GestureDetector(
                            onTap: () => Navigator.pop(context),
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.edit_outlined,
                                size: 14,
                                color: Palette.neutral,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    // Available Rides Header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: const [
                        Text(
                          'Available Rides',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Palette.neutral,
                          ),
                        ),
                        Text(
                          '5 options nearby',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 8),

                    // Vehicle Options List
                    ..._options.map((option) {
                      final bool isSelected = option.id == _selectedOptionId;

                      return GestureDetector(
                        onTap: () {
                          setState(() {
                            _selectedOptionId = option.id;
                          });
                          _loadRoute();
                        },
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: isSelected ? const Color(0xFFFFF9F5) : Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isSelected
                                  ? const Color(0xFFFF6B00)
                                  : const Color(0xFFF1F5F9),
                              width: isSelected ? 1.8 : 1.0,
                            ),
                          ),
                          child: Row(
                            children: [
                              // Icon container with selected checkmark on top-left if selected
                              Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      color: option.iconBg ?? const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Icon(
                                      option.icon,
                                      color: option.iconColor ?? Palette.secondary,
                                      size: 24,
                                    ),
                                  ),
                                  if (isSelected)
                                    Positioned(
                                      top: -3,
                                      left: -3,
                                      child: Container(
                                        width: 14,
                                        height: 14,
                                        decoration: const BoxDecoration(
                                          color: Color(0xFFFF6B00),
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.check,
                                          color: Colors.white,
                                          size: 10,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(width: 12),
                              // Title & Subtitle
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Text(
                                          option.name,
                                          style: const TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.bold,
                                            color: Palette.neutral,
                                          ),
                                        ),
                                        if (option.badge != null) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 1.5),
                                            decoration: BoxDecoration(
                                              color: option.badgeBg,
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              option.badge!,
                                              style: TextStyle(
                                                fontSize: 9,
                                                fontWeight: FontWeight.w900,
                                                color: option.badgeTextColor,
                                                letterSpacing: 0.3,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Row(
                                      children: [
                                        const Icon(Icons.person_outline,
                                            size: 13, color: Color(0xFF64748B)),
                                        const SizedBox(width: 2),
                                        Text(
                                          '${option.capacity} • ${option.featureText} • ${option.etaText}',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: Color(0xFF64748B),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              // Price Column
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        '₹${option.price}',
                                        style: TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w900,
                                          color: isSelected
                                              ? const Color(0xFF9A3412)
                                              : Palette.neutral,
                                        ),
                                      ),
                                      if (option.originalPrice != null) ...[
                                        const SizedBox(width: 4),
                                        Text(
                                          '₹${option.originalPrice}',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: Color(0xFF94A3B8),
                                            decoration: TextDecoration.lineThrough,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  if (option.bottomTag != null) ...[
                                    Text(
                                      option.bottomTag!,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: option.bottomTagColor,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),

                    const SizedBox(height: 6),

                    // Payment & Coupon Row
                    Row(
                      children: [
                        // Cash Dropdown
                        Expanded(
                          child: InkWell(
                            onTap: _showPaymentPicker,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 10),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.payments_outlined,
                                      size: 16, color: Color(0xFF10B981)),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      _selectedPayment,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                        color: Palette.neutral,
                                      ),
                                    ),
                                  ),
                                  const Icon(Icons.keyboard_arrow_down,
                                      size: 16, color: Colors.grey),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        // SAVE30 Applied Green Pill
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFE8F8F0),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.local_offer_outlined,
                                  size: 14, color: Color(0xFF047857)),
                              const SizedBox(width: 6),
                              Text(
                                _appliedCoupon,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF047857),
                                ),
                              ),
                              const SizedBox(width: 5),
                              const Icon(Icons.check_circle_outline,
                                  size: 14, color: Color(0xFF047857)),
                            ],
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 12),

                    // Big Orange Action Button (CTA)
                    SizedBox(
                      height: 52,
                      child: ElevatedButton(
                        onPressed: _isBooking ? null : _bookRide,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFFF6B00),
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        child: _isBooking
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
                              )
                            : Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    'Book ${selectedOption.name} • ₹${selectedOption.price}',
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  const Icon(Icons.arrow_forward_rounded, size: 20),
                                ],
                              ),
                      ),
                    ),

                    const SizedBox(height: 10),

                    // Trust Badges Footer
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: const [
                        Icon(Icons.shield_outlined,
                            size: 14, color: Color(0xFF10B981)),
                        SizedBox(width: 4),
                        Text(
                          'Sanitized vehicles • Verified Drivers • Live GPS',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopAppBar(String? userImageUrl) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: Colors.white,
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.arrow_back, color: Palette.neutral),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
          const SizedBox(width: 12),
          Image.asset(
            'assets/images/saffar_logo_rounded.png',
            width: 28,
            height: 28,
            errorBuilder: (_, __, ___) => Container(
              width: 28,
              height: 28,
              decoration: const BoxDecoration(
                color: Palette.primary,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.navigation, color: Colors.white, size: 16),
            ),
          ),
          const SizedBox(width: 8),
          const Text(
            'Ride Confirm...',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: Palette.neutral,
            ),
          ),
          const Spacer(),
          CircleAvatar(
            radius: 17,
            backgroundImage: NetworkImage(
              userImageUrl ??
                  'https://images.unsplash.com/photo-1535713875002-d1d0cf377fde?w=150',
            ),
          ),
        ],
      ),
    );
  }
}

