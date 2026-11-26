import 'dart:async';
import 'package:flutter/material.dart';
import 'package:saffar_app/core/palette.dart';
import 'package:saffar_app/core/service_locator.dart';
import 'package:saffar_app/features/ride/data/repositories/ride_repo.dart';
import 'package:saffar_app/features/ride/presenter/screens/active_trip_screen.dart';
import 'package:saffar_app/features/user/home/presenter/screens/home.dart';
import 'package:saffar_app/features/user/ride/services/customer_socket_service.dart';

class SearchingForDriverScreen extends StatefulWidget {
  const SearchingForDriverScreen({
    Key? key,
    required this.rideId,
    required this.otp,
    required this.vehicleType,
    required this.fare,
    required this.pickupAddress,
    required this.destinationAddress,
    this.distanceText = '',
    this.durationText = '',
    this.paymentMethod = 'Paid via Cash',
  }) : super(key: key);

  static const String routeName = '/searching_for_driver';

  final String rideId;
  final String otp;
  final String vehicleType;
  final double fare;
  final String pickupAddress;
  final String destinationAddress;
  final String distanceText;
  final String durationText;
  final String paymentMethod;

  @override
  State<SearchingForDriverScreen> createState() => _SearchingForDriverScreenState();
}

class _SearchingForDriverScreenState extends State<SearchingForDriverScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  late final Animation<double> _pulseScale;
  late final Animation<double> _pulseOpacity;

  final RideRepo _rideRepo = sl<RideRepo>();
  Timer? _statusPollTimer;
  Timer? _statusMessageTimer;
  Timer? _elapsedTimer;

  int _secondsElapsed = 0;
  int _currentMessageIndex = 0;
  bool _isNavigated = false;
  String? _backendMessage;

  final List<String> _dynamicSearchingMessages = const [
    'Finding drivers near you...',
    'Contacting nearby drivers...',
    'Looking for more drivers in your area...',
    'Almost there, finding your driver...',
  ];

  @override
  void initState() {
    super.initState();

    // 1. Radar Pulse Animation
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    )..repeat();

    _pulseScale = Tween<double>(begin: 0.85, end: 1.45).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeOutQuad),
    );

    _pulseOpacity = Tween<double>(begin: 0.6, end: 0.0).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeOutQuad),
    );

    // 2. Cycle dynamic user messages every 4 seconds
    _statusMessageTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted) return;
      setState(() {
        _currentMessageIndex = (_currentMessageIndex + 1) % _dynamicSearchingMessages.length;
      });
    });

    // 3. Track elapsed searching seconds
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _secondsElapsed++;
      });
    });

    // 4. Socket.IO Listeners
    CustomerSocketService.instance.joinRide(widget.rideId);
    CustomerSocketService.instance.driverDetailsNotifier.addListener(_onDriverAcceptedEvent);
    CustomerSocketService.instance.searchProgressNotifier.addListener(_onSearchProgressEvent);
    CustomerSocketService.instance.noDriversNotifier.addListener(_onNoDriversFoundEvent);
    CustomerSocketService.instance.cancellationNotifier.addListener(_onRideCancelledEvent);

    // 5. Authoritative Backend Polling Fallback (every 2.5s)
    _statusPollTimer = Timer.periodic(const Duration(milliseconds: 2500), (_) {
      _pollAuthoritativeRideStatus();
    });
  }

  @override
  void dispose() {
    _statusPollTimer?.cancel();
    _statusMessageTimer?.cancel();
    _elapsedTimer?.cancel();
    _pulseController.dispose();

    CustomerSocketService.instance.driverDetailsNotifier.removeListener(_onDriverAcceptedEvent);
    CustomerSocketService.instance.searchProgressNotifier.removeListener(_onSearchProgressEvent);
    CustomerSocketService.instance.noDriversNotifier.removeListener(_onNoDriversFoundEvent);
    CustomerSocketService.instance.cancellationNotifier.removeListener(_onRideCancelledEvent);
    super.dispose();
  }

  void _onSearchProgressEvent() {
    final progress = CustomerSocketService.instance.searchProgressNotifier.value;
    if (progress != null && mounted) {
      final msg = progress['message']?.toString();
      if (msg != null && msg.isNotEmpty) {
        setState(() {
          _backendMessage = msg;
        });
      }
    }
  }

  void _onDriverAcceptedEvent() {
    final driver = CustomerSocketService.instance.driverDetailsNotifier.value;
    if (driver != null && !_isNavigated) {
      _navigateToDriverAssigned(driver);
    }
  }

  void _onNoDriversFoundEvent() {
    final msg = CustomerSocketService.instance.noDriversNotifier.value ??
        'No nearby drivers are currently available.';
    if (!_isNavigated) {
      _handleNoDriversAvailable(msg);
    }
  }

  void _onRideCancelledEvent() {
    if (!_isNavigated && mounted) {
      _isNavigated = true;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Your ride booking was cancelled.'),
          backgroundColor: Palette.primary,
        ),
      );
      Navigator.pushNamedAndRemoveUntil(context, HomeScreen.routeName, (route) => false);
    }
  }

  Future<void> _pollAuthoritativeRideStatus() async {
    if (_isNavigated) return;
    try {
      final res = await _rideRepo.getRideStatus(widget.rideId);
      final status = (res['status']?.toString() ?? '').toLowerCase();
      final driver = res['driver'] as Map<String, dynamic>?;

      if ((status == 'accepted' ||
              status == 'reaching_pickup' ||
              status == 'driver_arriving' ||
              status == 'arrived' ||
              status == 'in_progress' ||
              status == 'started') &&
          driver != null &&
          !_isNavigated) {
        _navigateToDriverAssigned(driver);
      } else if ((status == 'no_driver_available' ||
              status == 'no_drivers_found' ||
              status == 'expired') &&
          !_isNavigated) {
        _handleNoDriversAvailable('No nearby drivers accepted the request.');
      } else if (status == 'cancelled' && !_isNavigated) {
        _onRideCancelledEvent();
      }
    } catch (_) {}
  }

  void _navigateToDriverAssigned(Map<String, dynamic> driver) {
    if (_isNavigated) return;
    _isNavigated = true;
    _statusPollTimer?.cancel();

    Navigator.pushReplacementNamed(
      context,
      ActiveTripScreen.routeName,
      arguments: {
        'ride_id': widget.rideId,
        'otp': widget.otp,
        'driver_name': driver['name'] ?? 'Driver',
        'vehicle_name': driver['vehicle_name'] ?? driver['vehicle_model'] ?? widget.vehicleType,
        'vehicle_number': driver['vehicle_number'] ?? '',
        'driver_trips': driver['total_trips']?.toString() ?? '',
        'driver_rating': driver['rating']?.toString() ?? '5.0',
        'driver_phone': driver['phone'] ?? '',
        'driver_image_url': driver['image_url'],
        'ride_type': '${widget.vehicleType} Ride',
        'fare': '₹${widget.fare.toStringAsFixed(2)}',
        'pickup_spot': widget.pickupAddress,
      },
    );
  }

  void _handleNoDriversAvailable(String message) {
    if (_isNavigated || !mounted) return;
    _isNavigated = true;
    _statusPollTimer?.cancel();

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Row(
          children: [
            Icon(Icons.info_outline_rounded, color: Palette.primary, size: 28),
            SizedBox(width: 10),
            Text('No Drivers Available', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
          ],
        ),
        content: Text(
          '$message\n\nAll nearby drivers are currently busy or unavailable. Please try again or select another vehicle option.',
          style: const TextStyle(fontSize: 14, height: 1.45, color: Palette.neutral),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.pushNamedAndRemoveUntil(context, HomeScreen.routeName, (route) => false);
            },
            child: const Text('Back to Home', style: TextStyle(color: Colors.grey, fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.pushNamedAndRemoveUntil(context, HomeScreen.routeName, (route) => false);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Palette.primary,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('Try Another Ride', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Future<void> _showCancelConfirmation() async {
    final shouldCancel = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Cancel Ride Search?', style: TextStyle(fontWeight: FontWeight.bold)),
        content: const Text(
          'Nearby drivers are actively reviewing your request. Are you sure you want to cancel?',
          style: TextStyle(fontSize: 14, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep Searching', style: TextStyle(color: Colors.grey, fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Palette.error,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('Cancel Ride', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (shouldCancel == true && mounted) {
      _statusPollTimer?.cancel();
      _isNavigated = true;
      try {
        await _rideRepo.cancelRide(
          rideId: widget.rideId,
          reason: 'Customer cancelled while searching for driver',
        );
      } catch (_) {}

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Ride search was cancelled.'), backgroundColor: Palette.primary),
        );
        Navigator.pushNamedAndRemoveUntil(context, HomeScreen.routeName, (route) => false);
      }
    }
  }

  IconData _getVehicleIcon(String category) {
    final lower = category.toLowerCase();
    if (lower.contains('bike')) return Icons.two_wheeler_rounded;
    if (lower.contains('auto')) return Icons.electric_rickshaw_rounded;
    if (lower.contains('suv')) return Icons.directions_car_filled_rounded;
    return Icons.local_taxi_rounded;
  }

  String get _displayStatusText {
    if (_backendMessage != null && _backendMessage!.isNotEmpty) {
      return _backendMessage!;
    }
    return _dynamicSearchingMessages[_currentMessageIndex];
  }

  String get _formattedRideReference {
    if (widget.rideId.length >= 8) {
      return widget.rideId.substring(0, 8).toUpperCase();
    }
    return widget.rideId.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final vehicleIcon = _getVehicleIcon(widget.vehicleType);

    return WillPopScope(
      onWillPop: () async {
        await _showCancelConfirmation();
        return false;
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF6F8FB),
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          automaticallyImplyLeading: false,
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Palette.primary.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'SAFFAR',
                  style: TextStyle(
                    color: Palette.primary,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.2,
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '#$_formattedRideReference',
                style: const TextStyle(
                  color: Palette.secondary,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ],
          ),
          actions: [
            Container(
              margin: const EdgeInsets.only(right: 16),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 6),
                ],
              ),
              child: Row(
                children: [
                  const Icon(Icons.timer_outlined, size: 16, color: Palette.secondary),
                  const SizedBox(width: 5),
                  Text(
                    '${_secondsElapsed}s',
                    style: const TextStyle(
                      color: Palette.secondary,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              const SizedBox(height: 10),

              // ── Animated Radar Sonar Pulse Section ───────────────────
              Expanded(
                flex: 4,
                child: Center(
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // Outer Pulse Ring
                      AnimatedBuilder(
                        animation: _pulseController,
                        builder: (context, child) {
                          return Container(
                            width: 220 * _pulseScale.value,
                            height: 220 * _pulseScale.value,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Palette.primary.withOpacity(_pulseOpacity.value * 0.35),
                            ),
                          );
                        },
                      ),

                      // Mid Pulse Ring
                      AnimatedBuilder(
                        animation: _pulseController,
                        builder: (context, child) {
                          final midScale = (_pulseScale.value + 0.85) / 2.0;
                          return Container(
                            width: 170 * midScale,
                            height: 170 * midScale,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Palette.primary.withOpacity((_pulseOpacity.value + 0.3) * 0.4),
                            ),
                          );
                        },
                      ),

                      // Core Glowing Radar Circle
                      Container(
                        width: 96,
                        height: 96,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: const LinearGradient(
                            colors: [Color(0xFFFF8A3D), Palette.primary],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Palette.primary.withOpacity(0.4),
                              blurRadius: 24,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Center(
                          child: Icon(
                            vehicleIcon,
                            color: Colors.white,
                            size: 46,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // ── Dynamic Status Indicator & Messages ─────────────────
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  children: [
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 350),
                      child: Text(
                        _displayStatusText,
                        key: ValueKey<String>(_displayStatusText),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: Palette.secondary,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Dispatching offer to closest eligible ${widget.vehicleType} drivers within 8 km',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade600,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 20),

              // ── Trip Details Card ──────────────────────────────────
              Expanded(
                flex: 5,
                child: Container(
                  margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.06),
                        blurRadius: 18,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    children: [
                      // Header: Vehicle Badge & Estimated Fare
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: Palette.primary.withOpacity(0.12),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(vehicleIcon, color: Palette.primary, size: 22),
                              ),
                              const SizedBox(width: 12),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.vehicleType,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                      color: Palette.secondary,
                                    ),
                                  ),
                                  Text(
                                    widget.paymentMethod,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey.shade600,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                '₹${widget.fare.toStringAsFixed(2)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 20,
                                  color: Palette.primary,
                                ),
                              ),
                              const Text(
                                'Estimated Fare',
                                style: TextStyle(fontSize: 11, color: Colors.grey),
                              ),
                            ],
                          ),
                        ],
                      ),

                      const SizedBox(height: 16),
                      const Divider(height: 1),
                      const SizedBox(height: 16),

                      // Location Details
                      Expanded(
                        child: SingleChildScrollView(
                          child: Column(
                            children: [
                              // Pickup Location
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    margin: const EdgeInsets.only(top: 2),
                                    width: 12,
                                    height: 12,
                                    decoration: const BoxDecoration(
                                      color: Color(0xFF10B981),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'PICKUP LOCATION',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.grey,
                                            letterSpacing: 0.8,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          widget.pickupAddress.isNotEmpty
                                              ? widget.pickupAddress
                                              : 'Current Location',
                                          style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: Palette.secondary,
                                          ),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),

                              // Connecting route line
                              Container(
                                margin: const EdgeInsets.only(left: 5, top: 4, bottom: 4),
                                width: 2,
                                height: 20,
                                color: Colors.grey.shade300,
                              ),

                              // Drop Location
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    margin: const EdgeInsets.only(top: 2),
                                    width: 12,
                                    height: 12,
                                    decoration: const BoxDecoration(
                                      color: Palette.primary,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'DROP LOCATION',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.grey,
                                            letterSpacing: 0.8,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          widget.destinationAddress.isNotEmpty
                                              ? widget.destinationAddress
                                              : 'Destination Point',
                                          style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: Palette.secondary,
                                          ),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),

                      // Cancel Ride Button
                      SizedBox(
                        width: double.infinity,
                        height: 52,
                        child: OutlinedButton(
                          onPressed: _showCancelConfirmation,
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(color: Colors.red.shade300, width: 1.5),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.close_rounded, color: Colors.red.shade600, size: 20),
                              const SizedBox(width: 8),
                              Text(
                                'Cancel Ride',
                                style: TextStyle(
                                  color: Colors.red.shade600,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

