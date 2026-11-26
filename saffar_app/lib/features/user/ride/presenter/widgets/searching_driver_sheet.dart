import 'dart:async';
import 'package:flutter/material.dart';
import 'package:saffar_app/core/palette.dart';
import 'package:saffar_app/core/service_locator.dart';
import 'package:saffar_app/features/user/ride/data/repositories/ride_repo.dart';
import 'package:saffar_app/features/user/ride/services/customer_socket_service.dart';

class SearchingDriverSheet extends StatefulWidget {
  const SearchingDriverSheet({
    Key? key,
    required this.rideId,
    required this.otp,
    required this.vehicleType,
    required this.fare,
    required this.pickupAddress,
    required this.onDriverAccepted,
    required this.onNoDriversFound,
    required this.onCancelled,
  }) : super(key: key);

  final String rideId;
  final String otp;
  final String vehicleType;
  final double fare;
  final String pickupAddress;
  final Function(Map<String, dynamic> driverData) onDriverAccepted;
  final Function(String message) onNoDriversFound;
  final VoidCallback onCancelled;

  static Future<void> show({
    required BuildContext context,
    required String rideId,
    required String otp,
    required String vehicleType,
    required double fare,
    required String pickupAddress,
    required Function(Map<String, dynamic> driverData) onDriverAccepted,
    required Function(String message) onNoDriversFound,
    required VoidCallback onCancelled,
  }) async {
    await showModalBottomSheet(
      context: context,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => SearchingDriverSheet(
        rideId: rideId,
        otp: otp,
        vehicleType: vehicleType,
        fare: fare,
        pickupAddress: pickupAddress,
        onDriverAccepted: onDriverAccepted,
        onNoDriversFound: onNoDriversFound,
        onCancelled: onCancelled,
      ),
    );
  }

  @override
  State<SearchingDriverSheet> createState() => _SearchingDriverSheetState();
}

class _SearchingDriverSheetState extends State<SearchingDriverSheet> with SingleTickerProviderStateMixin {
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  final RideRepo _rideRepo = sl<RideRepo>();
  Timer? _pollTimer;
  bool _isDisposed = false;
  bool _isActionTaken = false;
  String _statusText = 'Finding nearby drivers within 3 km...';
  int _secondsElapsed = 0;
  Timer? _elapsedTimer;

  @override
  void initState() {
    super.initState();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 0.92, end: 1.15).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    // Join ride room on socket
    CustomerSocketService.instance.joinRide(widget.rideId);

    // Listen to real-time events
    CustomerSocketService.instance.driverDetailsNotifier.addListener(_onDriverAssigned);
    CustomerSocketService.instance.searchProgressNotifier.addListener(_onSearchProgress);
    CustomerSocketService.instance.noDriversNotifier.addListener(_onNoDrivers);

    // Track elapsed time
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() {
        _secondsElapsed++;
      });
    });

    // Start polling fallback every 2.5 seconds
    _pollTimer = Timer.periodic(const Duration(milliseconds: 2500), (_) {
      _pollRideStatus();
    });
  }

  @override
  void dispose() {
    _isDisposed = true;
    _pulseController.dispose();
    _pollTimer?.cancel();
    _elapsedTimer?.cancel();
    CustomerSocketService.instance.driverDetailsNotifier.removeListener(_onDriverAssigned);
    CustomerSocketService.instance.searchProgressNotifier.removeListener(_onSearchProgress);
    CustomerSocketService.instance.noDriversNotifier.removeListener(_onNoDrivers);
    super.dispose();
  }

  void _onSearchProgress() {
    final progress = CustomerSocketService.instance.searchProgressNotifier.value;
    if (progress != null && mounted) {
      setState(() {
        _statusText = progress['message']?.toString() ?? 'Expanding search radius...';
      });
    }
  }

  void _onDriverAssigned() {
    final driver = CustomerSocketService.instance.driverDetailsNotifier.value;
    if (driver != null && !_isActionTaken) {
      _isActionTaken = true;
      _cleanupAndClose(() {
        widget.onDriverAccepted(driver);
      });
    }
  }

  void _onNoDrivers() {
    final msg = CustomerSocketService.instance.noDriversNotifier.value ?? 'No drivers available nearby.';
    if (!_isActionTaken) {
      _isActionTaken = true;
      _cleanupAndClose(() {
        widget.onNoDriversFound(msg);
      });
    }
  }

  Future<void> _pollRideStatus() async {
    if (_isDisposed || _isActionTaken) return;
    try {
      final res = await _rideRepo.getRideStatus(widget.rideId);
      final status = (res['status']?.toString() ?? '').toLowerCase();
      final driver = res['driver'] as Map<String, dynamic>?;

      if ((status == 'accepted' || status == 'reaching_pickup' || status == 'arrived' || status == 'started') &&
          driver != null &&
          !_isActionTaken) {
        _isActionTaken = true;
        _cleanupAndClose(() {
          widget.onDriverAccepted(driver);
        });
      } else if (status == 'no_drivers_found' || status == 'expired' || status == 'no_driver_available') {
        if (!_isActionTaken) {
          _isActionTaken = true;
          _cleanupAndClose(() {
            widget.onNoDriversFound('No nearby drivers are currently available.');
          });
        }
      } else if (status == 'cancelled' && !_isActionTaken) {
        _isActionTaken = true;
        _cleanupAndClose(() {
          widget.onCancelled();
        });
      }
    } catch (_) {}
  }

  void _cleanupAndClose(VoidCallback onDone) {
    _pollTimer?.cancel();
    _elapsedTimer?.cancel();
    if (mounted) {
      Navigator.of(context).pop();
      onDone();
    }
  }

  Future<void> _cancelRide() async {
    _pollTimer?.cancel();
    _elapsedTimer?.cancel();
    try {
      await _rideRepo.cancelRide(rideId: widget.rideId, reason: 'Rider cancelled while searching');
    } catch (_) {}
    if (mounted) {
      Navigator.of(context).pop();
      widget.onCancelled();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
            color: Colors.black26,
            blurRadius: 20,
            offset: Offset(0, -4),
          ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Drag handle
          Center(
            child: Container(
              width: 44,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 22),

          // Animated Radar Pulse
          ScaleTransition(
            scale: _pulseAnimation,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: 90,
                  height: 90,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Palette.primary.withOpacity(0.12),
                  ),
                ),
                Container(
                  width: 70,
                  height: 70,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Palette.primary.withOpacity(0.25),
                  ),
                ),
                Container(
                  width: 50,
                  height: 50,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Palette.primary,
                  ),
                  child: const Icon(
                    Icons.directions_car_filled_rounded,
                    color: Colors.white,
                    size: 26,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Title
          const Text(
            'Contacting Nearby Drivers...',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: Palette.neutral,
            ),
          ),
          const SizedBox(height: 6),

          // Dynamic Status / Ring Text
          Text(
            _statusText,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: Colors.grey.shade600,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 16),

          // Ride Details Card
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.04),
                        blurRadius: 4,
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.local_taxi_rounded,
                    color: Palette.primary,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.vehicleType,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: Palette.neutral,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.pickupAddress,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  '₹${widget.fare.toStringAsFixed(0)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 16,
                    color: Palette.secondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Time elapsed indicator
          LinearProgressIndicator(
            backgroundColor: Colors.grey.shade200,
            valueColor: const AlwaysStoppedAnimation<Color>(Palette.primary),
            minHeight: 3,
          ),
          const SizedBox(height: 8),
          Text(
            'Searching... (${_secondsElapsed}s elapsed)',
            style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
          ),
          const SizedBox(height: 18),

          // Cancel button
          SizedBox(
            width: double.infinity,
            height: 48,
            child: OutlinedButton(
              onPressed: _cancelRide,
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Color(0xFFEF4444), width: 1.2),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: const Text(
                'Cancel Request',
                style: TextStyle(
                  color: Color(0xFFEF4444),
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

