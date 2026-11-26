import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:saffar_app/core/palette.dart';
import 'package:saffar_app/core/service_locator.dart';
import 'package:saffar_app/features/location/data/repositories/location_repo.dart';
import 'package:saffar_app/features/ride/data/repositories/ride_repo.dart';
import 'package:saffar_app/features/user/home/domain/usecases/get_current_lat_lon_and_address_usecase.dart';
import 'package:saffar_app/features/user/profile/data/repositories/user_repo.dart';

class PlaceItem {
  final String id;
  final String place;
  final String street;
  final String type;
  final String distanceKm;
  final int durationMins;
  final double? lat;
  final double? lon;

  const PlaceItem({
    required this.id,
    required this.place,
    required this.street,
    this.type = 'popular',
    this.distanceKm = '5.0 km',
    this.durationMins = 15,
    this.lat,
    this.lon,
  });

  factory PlaceItem.fromMap(Map<String, dynamic> map, {double? userLat, double? userLon}) {
    final lat = (map['lat'] as num?)?.toDouble();
    final lon = (map['lon'] as num?)?.toDouble();

    String distStr = map['distance_km']?.toString() ?? '3.5 km';
    int durMins = int.tryParse(map['duration_mins']?.toString() ?? '12') ?? 12;

    if (userLat != null && userLon != null && lat != null && lon != null) {
      final directDistKm = const Distance().as(
        LengthUnit.Kilometer,
        LatLng(userLat, userLon),
        LatLng(lat, lon),
      );
      final roadKm = directDistKm * 1.25;
      distStr = roadKm < 1.0 ? '${(roadKm * 1000).round()} m' : '${roadKm.toStringAsFixed(1)} km';
      durMins = math.max(3, (roadKm * 2.5).round());
    }

    return PlaceItem(
      id: map['id']?.toString() ?? '',
      place: map['place']?.toString() ?? 'Selected Location',
      street: map['street']?.toString() ?? '',
      type: map['type']?.toString() ?? 'popular',
      distanceKm: distStr,
      durationMins: durMins,
      lat: lat,
      lon: lon,
    );
  }
}

typedef OnLocationSelectedCallback = void Function(
  String pickup,
  String destination,
  String distance,
  String duration, {
  double? pickupLat,
  double? pickupLon,
  double? destLat,
  double? destLon,
});

class ChooseLocationModal extends StatefulWidget {
  final String initialPickup;
  final String? initialDestination;
  final double? pickupLat;
  final double? pickupLon;
  final bool focusDestination;
  final OnLocationSelectedCallback onLocationSelected;

  const ChooseLocationModal({
    Key? key,
    this.initialPickup = '',
    this.initialDestination,
    this.pickupLat,
    this.pickupLon,
    this.focusDestination = true,
    required this.onLocationSelected,
  }) : super(key: key);

  static void show(
    BuildContext context, {
    String initialPickup = '',
    String? initialDestination,
    double? pickupLat,
    double? pickupLon,
    bool focusDestination = true,
    required OnLocationSelectedCallback onLocationSelected,
  }) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ChooseLocationModal(
        initialPickup: initialPickup,
        initialDestination: initialDestination,
        pickupLat: pickupLat,
        pickupLon: pickupLon,
        focusDestination: focusDestination,
        onLocationSelected: onLocationSelected,
      ),
    );
  }

  @override
  State<ChooseLocationModal> createState() => _ChooseLocationModalState();
}

class _ChooseLocationModalState extends State<ChooseLocationModal> {
  late final TextEditingController _pickupController;
  late final TextEditingController _destController;
  late final FocusNode _destFocusNode;
  late final FocusNode _pickupFocusNode;

  double? _selectedPickupLat;
  double? _selectedPickupLon;
  double? _selectedDestLat;
  double? _selectedDestLon;

  final RideRepo _rideRepo = sl<RideRepo>();
  Timer? _debounceTimer;

  bool _isLoading = false;
  bool _isFetchingLiveLocation = false;
  bool _isEditingPickup = false;
  List<PlaceItem> _placesList = [];

  Map<String, dynamic>? _savedPlacesData;
  List<Map<String, dynamic>> _savedPlacesList = [];

  @override
  void initState() {
    super.initState();
    _pickupController = TextEditingController(text: widget.initialPickup);
    _destController = TextEditingController(text: widget.initialDestination ?? '');
    _destFocusNode = FocusNode();
    _pickupFocusNode = FocusNode();
    _isEditingPickup = widget.initialPickup.trim().isEmpty || !widget.focusDestination;

    _selectedPickupLat = widget.pickupLat;
    _selectedPickupLon = widget.pickupLon;

    _pickupFocusNode.addListener(() {
      if (_pickupFocusNode.hasFocus) {
        setState(() => _isEditingPickup = true);
        final text = _pickupController.text.trim();
        if (text.isNotEmpty && text != 'Current Location') {
          _onSearchChanged(text);
        } else {
          _onSearchChanged('');
        }
      }
    });

    _destFocusNode.addListener(() {
      if (_destFocusNode.hasFocus) {
        setState(() => _isEditingPickup = false);
        _onSearchChanged(_destController.text.trim());
      }
    });

    // Auto-focus appropriate field after build
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pickupController.text.trim().isEmpty) {
        _pickupFocusNode.requestFocus();
      } else if (widget.focusDestination) {
        _destFocusNode.requestFocus();
      } else {
        _pickupFocusNode.requestFocus();
      }
    });

    _loadInitialSavedAndRecentPlaces();
  }

  Future<void> _setLiveLocationAsPickup() async {
    if (_isFetchingLiveLocation) return;
    setState(() => _isFetchingLiveLocation = true);

    try {
      // 1. Obtain GPS coordinates
      final LatLng? gpsPos = await sl<LocationRepo>().getCurrentLatLng();
      if (gpsPos != null) {
        _selectedPickupLat = gpsPos.latitude;
        _selectedPickupLon = gpsPos.longitude;
        debugPrint('[LIVE_LOCATION] Emulator/Device GPS coordinates: ${gpsPos.latitude}, ${gpsPos.longitude}');
      }

      // 2. Resolve friendly address
      String friendlyName = 'Current Location';
      try {
        final address = await GetCurrentLatLngAndAddressUsecase().call(gpsPos);
        if (address != null) {
          _selectedPickupLat = address.latLng.latitude;
          _selectedPickupLon = address.latLng.longitude;
          final parts = [address.street, address.place]
              .where((s) => s != null && s.isNotEmpty)
              .toList();
          if (parts.isNotEmpty) {
            friendlyName = parts.join(', ');
          }
        }
      } catch (err) {
        debugPrint('[ChooseLocationModal] Reverse geocode error: $err');
      }

      if (mounted) {
        setState(() {
          _pickupController.text = friendlyName;
          _isFetchingLiveLocation = false;
        });

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.my_location_rounded, color: Colors.white, size: 16),
                const SizedBox(width: 8),
                Expanded(child: Text('Pickup set to: $friendlyName')),
              ],
            ),
            duration: const Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );

        if (_destController.text.trim().isEmpty) {
          _destFocusNode.requestFocus();
          _onSearchChanged('');
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isFetchingLiveLocation = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not fetch live location: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _pickupController.dispose();
    _destController.dispose();
    _destFocusNode.dispose();
    _pickupFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadInitialSavedAndRecentPlaces() async {
    setState(() => _isLoading = true);
    try {
      final saved = await _rideRepo.getSavedAndRecentPlaces();
      final places = await _rideRepo.searchPlaces(
        '',
        latitude: widget.pickupLat,
        longitude: widget.pickupLon,
      );

      final rawList = saved['saved_places'] as List<dynamic>? ?? [];
      final parsedSaved = rawList.map((e) => Map<String, dynamic>.from(e as Map)).toList();

      if (mounted) {
        setState(() {
          _savedPlacesData = saved;
          _savedPlacesList = parsedSaved;
          _placesList = places.map((m) => PlaceItem.fromMap(m, userLat: widget.pickupLat, userLon: widget.pickupLon)).toList();
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _onSearchChanged(String query) {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 250), () async {
      if (!mounted) return;
      setState(() => _isLoading = true);
      try {
        final results = await _rideRepo.searchPlaces(
          query.trim(),
          latitude: _selectedPickupLat ?? widget.pickupLat ?? 16.7050,
          longitude: _selectedPickupLon ?? widget.pickupLon ?? 74.2433,
        );
        if (mounted) {
          setState(() {
            _placesList = results.map((m) => PlaceItem.fromMap(m, userLat: _selectedPickupLat ?? widget.pickupLat ?? 16.7050, userLon: _selectedPickupLon ?? widget.pickupLon ?? 74.2433)).toList();
            _isLoading = false;
          });
        }
      } catch (_) {
        if (mounted) setState(() => _isLoading = false);
      }
    });
  }

  void _swapPickupAndDestination() {
    final tempText = _pickupController.text;
    final tempLat = _selectedPickupLat;
    final tempLon = _selectedPickupLon;
    setState(() {
      _pickupController.text = _destController.text;
      _destController.text = tempText;
      _selectedPickupLat = _selectedDestLat;
      _selectedPickupLon = _selectedDestLon;
      _selectedDestLat = tempLat;
      _selectedDestLon = tempLon;
    });
  }

  void _selectSuggestion(PlaceItem selected) {
    final placeName = selected.place.isNotEmpty
        ? (selected.street.isNotEmpty ? '${selected.place}, ${selected.street}' : selected.place)
        : selected.street;

    if (_isEditingPickup) {
      setState(() {
        _pickupController.text = placeName;
        _selectedPickupLat = selected.lat;
        _selectedPickupLon = selected.lon;
      });
      if (_destController.text.trim().isEmpty) {
        _destFocusNode.requestFocus();
        _onSearchChanged('');
      } else {
        _confirmSelection();
      }
    } else {
      setState(() {
        _destController.text = placeName;
        _selectedDestLat = selected.lat;
        _selectedDestLon = selected.lon;
      });
      if (_pickupController.text.trim().isEmpty) {
        _pickupFocusNode.requestFocus();
        _onSearchChanged('');
      } else {
        _confirmSelection();
      }
    }
  }

  Future<void> _confirmSelection() async {
    final pickup = _pickupController.text.trim();
    final destination = _destController.text.trim();

    if (pickup.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a pickup location or tap "Live" location.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      _pickupFocusNode.requestFocus();
      return;
    }

    if (destination.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select or enter a destination location.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      _destFocusNode.requestFocus();
      return;
    }

    double? destLat = _selectedDestLat;
    double? destLon = _selectedDestLon;
    if (destLat == null || destLon == null) {
      setState(() => _isLoading = true);
      try {
        final matches = await _rideRepo.searchPlaces(
          destination,
          latitude: _selectedPickupLat ?? widget.pickupLat ?? 16.7050,
          longitude: _selectedPickupLon ?? widget.pickupLon ?? 74.2433,
        );
        if (matches.isNotEmpty) {
          final first = matches.first;
          destLat = (first['lat'] as num?)?.toDouble();
          destLon = (first['lon'] as num?)?.toDouble();
        }
      } catch (_) {}
      if (mounted) setState(() => _isLoading = false);
    }

    double? pickupLat = _selectedPickupLat ?? widget.pickupLat;
    double? pickupLon = _selectedPickupLon ?? widget.pickupLon;
    if ((pickupLat == null || pickupLon == null) && pickup != 'Current Location') {
      try {
        final matches = await _rideRepo.searchPlaces(pickup);
        if (matches.isNotEmpty) {
          final first = matches.first;
          pickupLat = (first['lat'] as num?)?.toDouble();
          pickupLon = (first['lon'] as num?)?.toDouble();
        }
      } catch (_) {}
    }

    String distStr = '4.5 km';
    String durStr = '15 mins';
    if (pickupLat != null && pickupLon != null && destLat != null && destLon != null) {
      final directKm = const Distance().as(
        LengthUnit.Kilometer,
        LatLng(pickupLat, pickupLon),
        LatLng(destLat, destLon),
      );
      final roadKm = directKm * 1.25;
      distStr = roadKm < 1.0 ? '${(roadKm * 1000).round()} m' : '${roadKm.toStringAsFixed(1)} km';
      final mins = math.max(3, (roadKm * 2.5).round());
      durStr = '$mins mins';
    }

    if (!mounted) return;
    Navigator.pop(context);

    widget.onLocationSelected(
      pickup,
      destination,
      distStr,
      durStr,
      pickupLat: pickupLat,
      pickupLon: pickupLon,
      destLat: destLat,
      destLon: destLon,
    );
  }

  IconData _getIconForType(String type) {
    switch (type.toLowerCase()) {
      case 'home':
        return Icons.home_rounded;
      case 'work':
        return Icons.business_center_rounded;
      case 'airport':
        return Icons.flight_takeoff_rounded;
      case 'metro':
      case 'train':
      case 'station':
      case 'railway':
        return Icons.train_rounded;
      case 'bus':
      case 'bus_station':
      case 'bus_stop':
        return Icons.directions_bus_rounded;
      case 'mall':
      case 'market':
      case 'supermarket':
        return Icons.shopping_bag_rounded;
      case 'hospital':
      case 'clinic':
        return Icons.local_hospital_rounded;
      case 'school':
      case 'college':
      case 'university':
        return Icons.school_rounded;
      case 'hotel':
      case 'lodge':
        return Icons.hotel_rounded;
      case 'park':
      case 'garden':
      case 'lake':
        return Icons.park_rounded;
      case 'recent':
        return Icons.history_rounded;
      default:
        return Icons.location_on_rounded;
    }
  }

  Color _getIconBgColor(String type) {
    switch (type.toLowerCase()) {
      case 'home':
        return const Color(0xFFE0F2FE);
      case 'work':
        return const Color(0xFFFEF3C7);
      case 'airport':
        return const Color(0xFFEEF2FF);
      case 'metro':
      case 'train':
      case 'station':
      case 'railway':
        return const Color(0xFFECFDF5);
      case 'bus':
      case 'bus_station':
      case 'bus_stop':
        return const Color(0xFFEFF6FF);
      case 'mall':
      case 'market':
      case 'supermarket':
        return const Color(0xFFFCE7F3);
      case 'hospital':
      case 'clinic':
        return const Color(0xFFFEE2E2);
      case 'school':
      case 'college':
        return const Color(0xFFFEF9C3);
      case 'hotel':
        return const Color(0xFFE0E7FF);
      case 'park':
      case 'garden':
      case 'lake':
        return const Color(0xFFDCFCE7);
      case 'recent':
        return const Color(0xFFF1F5F9);
      default:
        return const Color(0xFFFFEDD5);
    }
  }

  Color _getIconColor(String type) {
    switch (type.toLowerCase()) {
      case 'home':
        return const Color(0xFF0284C7);
      case 'work':
        return const Color(0xFFD97706);
      case 'airport':
        return const Color(0xFF4F46E5);
      case 'metro':
      case 'train':
      case 'station':
      case 'railway':
        return const Color(0xFF059669);
      case 'bus':
      case 'bus_station':
      case 'bus_stop':
        return const Color(0xFF2563EB);
      case 'mall':
      case 'market':
      case 'supermarket':
        return const Color(0xFFDB2777);
      case 'hospital':
      case 'clinic':
        return const Color(0xFFDC2626);
      case 'school':
      case 'college':
        return const Color(0xFFCA8A04);
      case 'hotel':
        return const Color(0xFF4338CA);
      case 'park':
      case 'garden':
      case 'lake':
        return const Color(0xFF16A34A);
      case 'recent':
        return const Color(0xFF64748B);
      default:
        return Palette.primary;
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        top: 14,
        left: 16,
        right: 16,
        bottom: bottomInset > 0 ? bottomInset + 10 : 20,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Drag Handle
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFCBD5E1),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Header: Title & Close Button
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Plan Your Journey',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Palette.neutral,
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Choose pickup and destination locations',
                    style: TextStyle(
                      fontSize: 12,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                splashRadius: 20,
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Dual Location Input Box
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              children: [
                // Pickup Location Field
                Row(
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: const BoxDecoration(
                        color: Color(0xFF10B981),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _pickupController,
                        focusNode: _pickupFocusNode,
                        textInputAction: TextInputAction.next,
                        onSubmitted: (_) {
                          if (_destController.text.trim().isEmpty) {
                            _destFocusNode.requestFocus();
                          } else {
                            _confirmSelection();
                          }
                        },
                        onChanged: (val) {
                          _isEditingPickup = true;
                          _onSearchChanged(val);
                        },
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Palette.neutral,
                        ),
                        decoration: const InputDecoration(
                          hintText: 'Enter pickup point or tap Live...',
                          isDense: true,
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                    if (_pickupController.text.isNotEmpty)
                      GestureDetector(
                        onTap: () {
                          setState(() {
                            _pickupController.clear();
                            _selectedPickupLat = null;
                            _selectedPickupLon = null;
                          });
                          _onSearchChanged('');
                        },
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 4),
                          child: Icon(Icons.clear_rounded, size: 16, color: Color(0xFF94A3B8)),
                        ),
                      ),
                    const SizedBox(width: 4),
                    // Live Location Pill Button
                    InkWell(
                      onTap: _isFetchingLiveLocation ? null : _setLiveLocationAsPickup,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFECFDF5),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFA7F3D0)),
                        ),
                        child: _isFetchingLiveLocation
                            ? const SizedBox(
                                width: 12,
                                height: 12,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Color(0xFF059669),
                                ),
                              )
                            : const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.my_location_rounded,
                                    size: 13,
                                    color: Color(0xFF059669),
                                  ),
                                  SizedBox(width: 3),
                                  Text(
                                    'Live',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF059669),
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ],
                ),

                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Divider(height: 1, color: Color(0xFFE2E8F0)),
                ),

                // Destination Location Field + Swap Button
                Row(
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: Palette.primary,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _destController,
                        focusNode: _destFocusNode,
                        textInputAction: TextInputAction.go,
                        onSubmitted: (_) => _confirmSelection(),
                        onChanged: (val) {
                          _isEditingPickup = false;
                          _onSearchChanged(val);
                        },
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: Palette.neutral,
                        ),
                        decoration: const InputDecoration(
                          hintText: 'Where would you like to go?',
                          hintStyle: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.normal,
                            color: Color(0xFF94A3B8),
                          ),
                          isDense: true,
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                    if (_destController.text.isNotEmpty)
                      GestureDetector(
                        onTap: () {
                          setState(() {
                            _destController.clear();
                            _onSearchChanged('');
                          });
                        },
                        child: const Padding(
                          padding: EdgeInsets.only(right: 6),
                          child: Icon(Icons.clear_rounded, size: 16, color: Color(0xFF94A3B8)),
                        ),
                      ),
                    GestureDetector(
                      onTap: _swapPickupAndDestination,
                      child: Container(
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: const Icon(
                          Icons.swap_vert_rounded,
                          size: 16,
                          color: Palette.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Quick Category & Saved Places Chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                // Small + Button to Add Location
                _buildAddPlaceChip(
                  onTap: () => _showAddOrEditSavedPlaceDialog(),
                ),
                const SizedBox(width: 8),

                // Live Location Quick Chip
                _buildQuickCategoryChip(
                  icon: Icons.my_location_rounded,
                  label: 'Live Location',
                  color: const Color(0xFF059669),
                  bgColor: const Color(0xFFECFDF5),
                  onTap: _setLiveLocationAsPickup,
                ),
                const SizedBox(width: 8),

                // Dynamically Rendered User Saved Places
                ..._savedPlacesList.map((place) {
                  final type = (place['type'] ?? 'other').toString().toLowerCase();
                  IconData icon = Icons.bookmark_rounded;
                  Color color = const Color(0xFF0284C7);
                  Color bgColor = const Color(0xFFE0F2FE);

                  if (type == 'home') {
                    icon = Icons.home_rounded;
                    color = const Color(0xFF0284C7);
                    bgColor = const Color(0xFFE0F2FE);
                  } else if (type == 'work' || type == 'office') {
                    icon = Icons.business_center_rounded;
                    color = const Color(0xFFD97706);
                    bgColor = const Color(0xFFFEF3C7);
                  } else {
                    icon = Icons.location_on_rounded;
                    color = const Color(0xFF7C3AED);
                    bgColor = const Color(0xFFF3E8FF);
                  }

                  return Padding(
                    padding: const EdgeInsets.only(right: 8.0),
                    child: _buildSavedPlaceChip(
                      place: place,
                      icon: icon,
                      color: color,
                      bgColor: bgColor,
                    ),
                  );
                }),

                // Standard Category Chips
                _buildQuickCategoryChip(
                  icon: Icons.flight_takeoff_rounded,
                  label: 'Airport',
                  color: const Color(0xFF4F46E5),
                  bgColor: const Color(0xFFEEF2FF),
                  onTap: () {
                    _destController.text = 'Airport';
                    _onSearchChanged('Airport');
                  },
                ),
                const SizedBox(width: 8),
                _buildQuickCategoryChip(
                  icon: Icons.train_rounded,
                  label: 'Metro',
                  color: const Color(0xFF059669),
                  bgColor: const Color(0xFFECFDF5),
                  onTap: () {
                    _destController.text = 'Metro';
                    _onSearchChanged('Metro');
                  },
                ),
                const SizedBox(width: 8),
                _buildQuickCategoryChip(
                  icon: Icons.history_rounded,
                  label: 'Recent',
                  color: const Color(0xFF64748B),
                  bgColor: const Color(0xFFF1F5F9),
                  onTap: () {
                    final recentList = _savedPlacesData?['recent'] as List<dynamic>?;
                    if (recentList != null && recentList.isNotEmpty) {
                      final r = recentList.first as Map<String, dynamic>;
                      _selectSuggestion(PlaceItem.fromMap(r, userLat: widget.pickupLat, userLon: widget.pickupLon));
                    } else {
                      _destController.clear();
                      FocusScope.of(context).requestFocus(_destFocusNode);
                    }
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Section Header: Available Destinations
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                (_isEditingPickup ? _pickupController.text.trim() : _destController.text.trim()).isEmpty
                    ? 'SUGGESTED & RECENT PLACES'
                    : 'SEARCH RESULTS',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF64748B),
                  letterSpacing: 0.5,
                ),
              ),
              if (_isLoading)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Palette.primary,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),

          // Scrollable List of Destinations
          Expanded(
            child: ListView.separated(
              physics: const BouncingScrollPhysics(),
              itemCount: _placesList.isEmpty && !_isLoading
                  ? 2
                  : _placesList.length + 1,
              separatorBuilder: (_, __) => const Divider(
                height: 1,
                color: Color(0xFFF1F5F9),
              ),
              itemBuilder: (ctx, index) {
                if (index == 0) {
                  return _buildLiveLocationTile();
                }
                if (_placesList.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.search_off_rounded, size: 40, color: Colors.grey.shade400),
                          const SizedBox(height: 8),
                          Text(
                            'No matching places found for "${_isEditingPickup ? _pickupController.text : _destController.text}"',
                            style: const TextStyle(color: Color(0xFF64748B), fontSize: 13),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Try searching for bus stand, station, airport, or landmark.',
                            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                final place = _placesList[index - 1];
                final icon = _getIconForType(place.type);
                final iconBg = _getIconBgColor(place.type);
                final iconColor = _getIconColor(place.type);

                return InkWell(
                  onTap: () => _selectSuggestion(place),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: iconBg,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(icon, color: iconColor, size: 20),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                place.place,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: Palette.neutral,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                place.street,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF64748B),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                place.distanceKm,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: Palette.neutral,
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${place.durationMins} mins',
                              style: const TextStyle(
                                fontSize: 10,
                                color: Color(0xFF94A3B8),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: Color(0xFF94A3B8),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          if (_destController.text.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: _confirmSelection,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Palette.primary,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text(
                  'Confirm & View Rides',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildQuickCategoryChip({
    required IconData icon,
    required String label,
    required Color color,
    required Color bgColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.2)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLiveLocationTile() {
    return InkWell(
      onTap: _isFetchingLiveLocation ? null : _setLiveLocationAsPickup,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: const Color(0xFFECFDF5),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFA7F3D0)),
              ),
              child: _isFetchingLiveLocation
                  ? const Center(
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFF059669),
                        ),
                      ),
                    )
                  : const Icon(
                      Icons.my_location_rounded,
                      size: 20,
                      color: Color(0xFF059669),
                    ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Use Current Location',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF059669),
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Tap to set pickup directly from live GPS',
                    style: TextStyle(
                      fontSize: 12,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: Color(0xFFCBD5E1),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAddPlaceChip({required VoidCallback onTap}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: Palette.primary.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Palette.primary.withValues(alpha: 0.35)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add_rounded, size: 15, color: Palette.primary),
            SizedBox(width: 4),
            Text(
              'Add',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: Palette.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSavedPlaceChip({
    required Map<String, dynamic> place,
    required IconData icon,
    required Color color,
    required Color bgColor,
  }) {
    final title = (place['place'] ?? place['title'] ?? 'Saved').toString();
    return InkWell(
      onTap: () => _selectSavedPlace(place),
      onLongPress: () => _showSavedPlaceOptions(place),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.only(left: 10, right: 6, top: 5, bottom: 5),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.25)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 5),
            Text(
              title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
            const SizedBox(width: 4),
            GestureDetector(
              onTap: () => _showSavedPlaceOptions(place),
              behavior: HitTestBehavior.opaque,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.more_vert_rounded, size: 13, color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _selectSavedPlace(Map<String, dynamic> place) {
    final street = (place['street'] ?? place['address'] ?? '').toString();
    final title = (place['place'] ?? place['title'] ?? 'Saved Place').toString();
    final placeName = street.isNotEmpty ? '$title, $street' : title;
    final lat = (place['lat'] as num?)?.toDouble();
    final lon = (place['lon'] as num?)?.toDouble();

    if (_isEditingPickup) {
      setState(() {
        _pickupController.text = placeName;
        _selectedPickupLat = lat;
        _selectedPickupLon = lon;
      });
      if (_destController.text.trim().isEmpty) {
        _destFocusNode.requestFocus();
      } else {
        _confirmSelection();
      }
    } else {
      setState(() {
        _destController.text = placeName;
        _selectedDestLat = lat;
        _selectedDestLon = lon;
      });
      if (_pickupController.text.trim().isEmpty) {
        _pickupFocusNode.requestFocus();
      } else {
        _confirmSelection();
      }
    }
  }

  void _showSavedPlaceOptions(Map<String, dynamic> place) {
    final title = (place['place'] ?? place['title'] ?? 'Saved Place').toString();
    final address = (place['street'] ?? place['address'] ?? '').toString();

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Palette.primary.withValues(alpha: 0.1),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.place_rounded, color: Palette.primary),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                          if (address.isNotEmpty)
                            Text(
                              address,
                              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.navigation_rounded, color: Palette.primary),
                  title: const Text('Set as Destination', style: TextStyle(fontWeight: FontWeight.w600)),
                  contentPadding: EdgeInsets.zero,
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    _selectSavedPlace(place);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.edit_rounded, color: Color(0xFF0284C7)),
                  title: const Text('Edit Location', style: TextStyle(fontWeight: FontWeight.w600)),
                  contentPadding: EdgeInsets.zero,
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    _showAddOrEditSavedPlaceDialog(existingPlace: place);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.delete_outline_rounded, color: Colors.red),
                  title: const Text('Delete Saved Place', style: TextStyle(color: Colors.red, fontWeight: FontWeight.w600)),
                  contentPadding: EdgeInsets.zero,
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    _confirmDeleteSavedPlace(place);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _confirmDeleteSavedPlace(Map<String, dynamic> place) {
    final title = (place['place'] ?? place['title'] ?? 'this location').toString();
    final placeId = place['id']?.toString() ?? '';

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Text('Delete Saved Place?'),
          content: Text('Are you sure you want to remove "$title" from your saved places?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.of(dialogCtx).pop();
                try {
                  final userRepo = sl<UserRepo>();
                  final token = _rideRepo.effectiveToken ?? '';
                  await userRepo.deleteSavedPlace(token, placeId);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Removed "$title"')),
                    );
                  }
                  _loadInitialSavedAndRecentPlaces();
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Failed to delete: ${e.toString()}')),
                    );
                  }
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
  }

  void _showAddOrEditSavedPlaceDialog({Map<String, dynamic>? existingPlace}) {
    final isEditing = existingPlace != null;
    final titleController = TextEditingController(
      text: isEditing
          ? (existingPlace['place'] ?? existingPlace['title'] ?? '').toString()
          : '',
    );
    final addressController = TextEditingController(
      text: isEditing
          ? (existingPlace['street'] ?? existingPlace['address'] ?? '').toString()
          : (_destController.text.isNotEmpty
              ? _destController.text
              : (_pickupController.text.isNotEmpty ? _pickupController.text : '')),
    );
    String selectedType = isEditing
        ? (existingPlace['type']?.toString().toLowerCase() ?? 'other')
        : 'home';
    bool isSaving = false;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
              contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              actionsPadding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Palette.primary.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      isEditing ? Icons.edit_location_alt_rounded : Icons.add_location_alt_rounded,
                      color: Palette.primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      isEditing ? 'Edit Saved Place' : 'Save New Location',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 10),
                    const Text(
                      'Select Category',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        ChoiceChip(
                          label: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.home_rounded, size: 14),
                              SizedBox(width: 4),
                              Text('Home'),
                            ],
                          ),
                          selected: selectedType == 'home',
                          onSelected: (val) {
                            if (val) {
                              setDialogState(() {
                                selectedType = 'home';
                                if (titleController.text.isEmpty || titleController.text == 'Office') {
                                  titleController.text = 'Home';
                                }
                              });
                            }
                          },
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.business_center_rounded, size: 14),
                              SizedBox(width: 4),
                              Text('Office'),
                            ],
                          ),
                          selected: selectedType == 'work' || selectedType == 'office',
                          onSelected: (val) {
                            if (val) {
                              setDialogState(() {
                                selectedType = 'work';
                                if (titleController.text.isEmpty || titleController.text == 'Home') {
                                  titleController.text = 'Office';
                                }
                              });
                            }
                          },
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.bookmark_rounded, size: 14),
                              SizedBox(width: 4),
                              Text('Other'),
                            ],
                          ),
                          selected: selectedType != 'home' && selectedType != 'work' && selectedType != 'office',
                          onSelected: (val) {
                            if (val) {
                              setDialogState(() {
                                selectedType = 'other';
                              });
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: titleController,
                      decoration: InputDecoration(
                        labelText: 'Place Name / Label',
                        hintText: 'e.g. Home, Office, Gym, Parents',
                        prefixIcon: const Icon(Icons.label_outline_rounded, size: 20),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: addressController,
                      maxLines: 2,
                      decoration: InputDecoration(
                        labelText: 'Address',
                        hintText: 'Enter street, building or area address',
                        prefixIcon: const Icon(Icons.location_on_outlined, size: 20),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                if (isEditing)
                  TextButton.icon(
                    onPressed: isSaving
                        ? null
                        : () {
                            Navigator.of(dialogCtx).pop();
                            _confirmDeleteSavedPlace(existingPlace);
                          },
                    icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                    label: const Text('Delete', style: TextStyle(color: Colors.red)),
                  ),
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          final title = titleController.text.trim();
                          final address = addressController.text.trim();
                          if (title.isEmpty || address.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Please enter place name and address')),
                            );
                            return;
                          }

                          setDialogState(() => isSaving = true);
                          try {
                            final userRepo = sl<UserRepo>();
                            final token = _rideRepo.effectiveToken ?? '';
                            if (isEditing) {
                              final placeId = existingPlace['id'].toString();
                              await userRepo.updateSavedPlace(
                                token,
                                id: placeId,
                                title: title,
                                address: address,
                                type: selectedType,
                              );
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Place updated successfully!')),
                                );
                              }
                            } else {
                              await userRepo.addSavedPlace(
                                token,
                                title: title,
                                address: address,
                                type: selectedType,
                                lat: widget.pickupLat,
                                lon: widget.pickupLon,
                              );
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(content: Text('Place saved successfully!')),
                                );
                              }
                            }
                            Navigator.of(dialogCtx).pop();
                            _loadInitialSavedAndRecentPlaces();
                          } catch (e) {
                            setDialogState(() => isSaving = false);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Failed: ${e.toString()}')),
                              );
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Palette.primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: isSaving
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Text(isEditing ? 'Update' : 'Save Place'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
