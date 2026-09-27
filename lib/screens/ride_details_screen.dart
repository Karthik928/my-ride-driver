import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:geolocator/geolocator.dart';
import 'package:my_ride_driver/constants/app_colors.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api_exception.dart';
import '../models/ride_stops.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../utils/app_formatters.dart';
import '../utils/map_utils.dart';
import '../widgets/cancel_ride_sheet.dart';
import '../widgets/ride_stop_widgets.dart';
import '../widgets/sos_sheet.dart';
import 'bottom_nav_screen.dart';
import 'navigation_screen.dart';

/// Which leg of the pre-trip flow the driver is on.
///
/// Both phases share one screen — and crucially one [GoogleMap], one GPS
/// stream and one route cache — because a driver at the pickup point should
/// not wait for a whole screen to reload just to type a 4-digit OTP.
enum RidePhase {
  /// Ride is ACCEPTED: driving to the pickup point.
  toPickup,

  /// Driver has ARRIVED at pickup: verifying the rider's OTP.
  atPickup,
}

class RideDetailsScreen extends StatefulWidget {
  final Map<String, dynamic>? ride;

  /// Where to resume. Callers restoring an active ride pass
  /// [RidePhase.atPickup] for a ride whose status is already ARRIVED.
  final RidePhase initialPhase;

  const RideDetailsScreen({
    super.key,
    this.ride,
    this.initialPhase = RidePhase.toPickup,
  });

  @override
  State<RideDetailsScreen> createState() => _RideDetailsScreenState();
}

class _RideDetailsScreenState extends State<RideDetailsScreen> {
  // ── Layout ───────────────────────────────────────────────
  /// Height of the floating top bar (back, ETA, SOS) below the status bar.
  static const double _topBarHeight = 68;

  /// Corner radius of the bottom sheet. The map runs this far under the sheet
  /// so the rounded corners sit over the map rather than over a blank strip.
  static const double _sheetRadius = 28;

  // ── Map ──────────────────────────────────────────────────
  final Completer<GoogleMapController> _mapController = Completer();

  /// Map layers live in notifiers rather than in [State] so that the driver
  /// marker animation (which ticks ~13x/sec) repaints only the [GoogleMap]
  /// instead of rebuilding the whole screen including the bottom sheet.
  final ValueNotifier<Set<Marker>> _markers = ValueNotifier({});
  final ValueNotifier<Set<Polyline>> _polylines = ValueNotifier({});
  bool _mapReady = false;

  // ── Phase ────────────────────────────────────────────────
  late RidePhase _phase;

  // ── Locations ────────────────────────────────────────────
  /// The raw GPS fix. What the driver sees is [_animatedDriverPos], which is
  /// snapped to the road — routing still works off the unsnapped position.
  LatLng? _driverPos;
  LatLng? _pickupPos;
  LatLng? _dropPos;
  String _pickupAddress = 'Resolving address...';
  String _dropAddress = 'Resolving address...';
  MarkerAnimator? _markerAnimator;
  LatLng? _animatedDriverPos;
  double _driverBearing = 0;

  /// Keeps the marker on the road and facing the way the route runs.
  final DriverTracker _tracker = DriverTracker();

  /// The ride's pickups and drop in visiting order. Only consulted for a ride
  /// that collects from more than one place — a single-pickup ride reads
  /// `pickup` and `drop` exactly as it always has.
  late final RideStops _stops;

  bool get _multiPickup => _stops.hasMultiplePickups;

  /// Every pickup after the first, which this screen only ever previews: the
  /// driver collects them after the trip has started.
  List<RideStop> get _laterPickups =>
      _multiPickup ? _stops.pickups.sublist(1) : const [];

  /// Where the on-screen route leads: the pickup point while driving to the
  /// rider, the drop point once we're at pickup showing the trip preview.
  LatLng? get _routeDestination =>
      _phase == RidePhase.toPickup ? _pickupPos : _dropPos;

  /// Stops the route passes through on the way to [_routeDestination] — the
  /// later pickups, in order, once the preview runs to the drop.
  List<LatLng> get _routeWaypoints => _phase == RidePhase.atPickup
      ? [for (final stop in _laterPickups) LatLng(stop.lat, stop.lng)]
      : const [];

  // ── OTP / start ride ─────────────────────────────────────
  final TextEditingController _otpController = TextEditingController();
  bool _isStarting = false;

  /// Set the moment the rider's OTP is accepted. The trip has started from
  /// then on and can no longer be cancelled from here.
  bool _otpVerified = false;

  // ── Cancel ───────────────────────────────────────────────
  /// Set once the server has confirmed the cancellation.
  bool _isCancelled = false;

  /// Cancelling is only offered between accepting the ride and the OTP being
  /// verified. This screen only ever covers that window — a verified OTP hands
  /// the trip to [NavigationScreen], which has no cancel — so these checks
  /// cover its edge: a ride whose own status says the trip has already
  /// started. While an OTP check is in flight the button stays but is disabled.
  bool get _canCancel =>
      !_otpVerified && !_isCancelled && canDriverCancelRide(widget.ride);

  // ── Route state ──────────────────────────────────────────
  bool _loadingRoute = true;
  String? _errorMsg;
  String _distanceText = '--';
  String _durationText = '--';
  bool _didFitCamera = false;
  List<LatLng> _currentRoutePoints = [];

  /// The route on screen is the straight-line stand-in drawn when Directions
  /// fails. It is not a road, so the marker is never snapped onto it.
  bool _routeIsFallback = false;

  // ── Live tracking ────────────────────────────────────────
  StreamSubscription<Position>? _locationSub;
  Timer? _routeRefreshTimer;
  bool _routeFetchInFlight = false;
  DateTime? _lastDeviationReroute;

  /// Bumped whenever the route target changes (i.e. on a phase switch), so a
  /// Directions response for the previous destination that lands afterwards is
  /// discarded instead of being drawn as the current route.
  int _routeGeneration = 0;
  final ApiService _apiService = ApiService();

  // ── Driver marker icon ───────────────────────────────────
  DriverIcon? _driverIcon;

  @override
  void initState() {
    super.initState();

    _phase = widget.initialPhase;
    _pickupPos = MapUtils.ridePointToLatLng(widget.ride?['pickup']);
    _dropPos = MapUtils.ridePointToLatLng(widget.ride?['drop']);
    _stops = RideStops.fromRide(widget.ride);

    _loadDriverIcon();
    _initFlow();
  }

  @override
  void dispose() {
    _otpController.dispose();
    _locationSub?.cancel();
    _routeRefreshTimer?.cancel();
    _markerAnimator?.dispose();
    _markers.dispose();
    _polylines.dispose();
    super.dispose();
  }

  // ══════════════════════════════════════════════════════════
  // DRIVER ICON LOADER
  // ══════════════════════════════════════════════════════════

  Future<void> _loadDriverIcon() async {
    final icon = await MapUtils.driverIcon();
    if (!mounted || icon == null) return;
    _driverIcon = icon;
    if (_driverPos != null) _rebuildMarkers();
  }

  // ══════════════════════════════════════════════════════════
  // DRIVER POSITION
  // ══════════════════════════════════════════════════════════

  /// Puts a raw GPS fix on the road and turns the marker to face the way the
  /// route runs there.
  ///
  /// Every position update — the first cached fix, each GPS ping, and a freshly
  /// fetched route — goes through here, so the marker is snapped and oriented
  /// by exactly one piece of logic.
  DriverFix _applyDriverFix(LatLng raw, {double? gpsHeading}) {
    final fix = _tracker.update(
      raw,
      _routeIsFallback ? const [] : _currentRoutePoints,
      gpsHeading: gpsHeading,
    );
    _animatedDriverPos ??= fix.position;
    _driverBearing = fix.bearing;

    final animator = _markerAnimator;
    if (animator == null) {
      _markerAnimator = MarkerAnimator(
        initialPosition: fix.position,
        initialBearing: fix.bearing,
        onUpdate: _onMarkerAnimationFrame,
      );
    } else {
      animator.updateTarget(fix.position, bearing: fix.bearing, via: fix.via);
    }

    _rebuildMarkers();
    return fix;
  }

  /// Called ~13x/sec while the marker glides between GPS fixes. Deliberately
  /// does the minimum: move the marker, nothing else.
  void _onMarkerAnimationFrame(LatLng pos, double bearing) {
    if (!mounted) return;
    _animatedDriverPos = pos;
    _driverBearing = bearing;
    _rebuildMarkers();
  }

  // ══════════════════════════════════════════════════════════
  // INIT FLOW
  // ══════════════════════════════════════════════════════════

  Future<void> _initFlow() async {
    if (_pickupPos == null) {
      setState(() {
        _errorMsg = 'Invalid pickup location data';
        _loadingRoute = false;
      });
      return;
    }

    // Show the pickup pin immediately so the map is never blank while the
    // GPS fix and Directions call are still in flight.
    _rebuildMarkers();

    // Address resolution is independent of the route — don't make the map
    // wait on a reverse-geocode round trip.
    unawaited(_fetchAddresses());

    await _fetchDriverLocation();
    await _fetchRealRoute();
    _startLiveTracking();
  }

  // ══════════════════════════════════════════════════════════
  // LIVE TRACKING
  // ══════════════════════════════════════════════════════════

  void _startLiveTracking() {
    _locationSub?.cancel();
    _locationSub =
        Geolocator.getPositionStream(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.bestForNavigation,
            distanceFilter: 10,
          ),
        ).listen(
          (Position pos) {
            final newPos = LatLng(pos.latitude, pos.longitude);
            _driverPos = newPos;

            // Snap onto the road, face the way it runs, and glide there. A
            // parked vehicle's reported heading is noise, so it only counts
            // once we're actually moving.
            final fix = _applyDriverFix(
              newPos,
              gpsHeading: pos.speed > 1 && pos.heading >= 0
                  ? pos.heading
                  : null,
            );

            // Route deviation check (Bug #10)
            if (_currentRoutePoints.isNotEmpty) {
              // Re-route on a real deviation, but no more than once every
              // 15s — otherwise every GPS ping while off-route fires its own
              // request. Uses the tracker's own threshold: with a larger one,
              // a fix in between was drawn off the road yet never triggered a
              // re-route.
              final last = _lastDeviationReroute;
              final cooledDown =
                  last == null ||
                  DateTime.now().difference(last) > const Duration(seconds: 15);
              if (fix.offRoute && cooledDown) {
                _lastDeviationReroute = DateTime.now();
                _fetchRealRoute();
              }
            }
          },
          // Location switched off, or permission revoked, while driving to the
          // rider. The last position stays on the map; without a handler this
          // surfaced as an unhandled async error.
          onError: (Object e) => debugPrint('Location stream error: $e'),
        );

    // Route refresh every 20s
    _routeRefreshTimer?.cancel();
    _routeRefreshTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted && _driverPos != null) {
        _fetchRealRoute();
      }
    });
  }

  // ══════════════════════════════════════════════════════════
  // LOCATION FETCH (INITIAL)
  // ══════════════════════════════════════════════════════════

  Future<void> _fetchDriverLocation() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      if (mounted) setState(() => _errorMsg = 'Please enable GPS');
      return;
    }

    await MapUtils.resolveDriverPosition(
      onFix: (pos, isFresh) {
        if (!mounted) return;
        _driverPos = pos;
        // Paints the vehicle as soon as the cached fix lands, before the route
        // request has returned.
        _applyDriverFix(pos);
      },
    );

    if (_driverPos == null && mounted) {
      final permission = await Geolocator.checkPermission();
      setState(() {
        _errorMsg = permission == LocationPermission.deniedForever
            ? 'Location permission permanently denied'
            : permission == LocationPermission.denied
            ? 'Location permission denied'
            : 'Could not get your location. Showing pickup only.';
      });
    }
  }

  // ══════════════════════════════════════════════════════════
  // PICKUP ADDRESS
  // ══════════════════════════════════════════════════════════

  Future<void> _fetchAddresses() async {
    await Future.wait([
      _resolveAddress(
        raw: widget.ride?['pickup'],
        pos: _pickupPos,
        apply: (a) => _pickupAddress = a,
      ),
      _resolveAddress(
        raw: widget.ride?['drop'],
        pos: _dropPos,
        apply: (a) => _dropAddress = a,
      ),
    ]);
    // The pins' info windows show the addresses too.
    _rebuildMarkers();
  }

  /// Prefers the address the API already sent; only reverse-geocodes as a
  /// fallback, since that's a network round trip per point.
  Future<void> _resolveAddress({
    required dynamic raw,
    required LatLng? pos,
    required void Function(String address) apply,
  }) async {
    final apiAddress = raw is Map ? raw['address']?.toString() : null;
    if (apiAddress != null && apiAddress.trim().isNotEmpty) {
      if (mounted) setState(() => apply(apiAddress));
      return;
    }
    if (pos == null) {
      // Nothing to geocode — without this the card said "Resolving…" forever.
      if (mounted) setState(() => apply('Address unavailable'));
      return;
    }
    final address = await MapUtils.reverseGeocodeLatLng(pos);
    if (mounted) setState(() => apply(address));
  }

  // ══════════════════════════════════════════════════════════
  // ROUTE FETCH
  // ══════════════════════════════════════════════════════════

  Future<void> _fetchRealRoute() async {
    final destination = _routeDestination;
    if (_driverPos == null || destination == null) {
      _showPickupOnly();
      return;
    }
    // A refresh tick, a deviation re-route and the initial load can otherwise
    // overlap and race each other's results onto the map.
    if (_routeFetchInFlight) return;
    _routeFetchInFlight = true;
    final generation = _routeGeneration;

    final waypoints = _routeWaypoints;
    final DirectionsResult? result;
    try {
      result = await MapUtils.fetchRoute(
        origin: _driverPos!,
        destination: destination,
        waypoints: waypoints,
      );
    } finally {
      _routeFetchInFlight = false;
    }

    // The phase changed while this was in flight — this route leads to the old
    // destination, and a newer fetch is already running for the new one.
    if (generation != _routeGeneration) return;

    if (result != null && mounted) {
      final points = result.points;
      final shouldFitCamera = !_didFitCamera; // Bug #6 fix: check BEFORE update
      _currentRoutePoints = points;
      _routeIsFallback = false;
      _tracker.resetProgress(); // new route — restart progress tracking
      _polylines.value = {
        Polyline(
          polylineId: const PolylineId('real_route'),
          points: points,
          color: AppColors.primary,
          width: 6,
          startCap: Cap.roundCap,
          endCap: Cap.roundCap,
          jointType: JointType.round,
        ),
      };
      setState(() {
        // Through a later pickup, the preview is the whole trip ahead, not
        // just its first leg.
        _distanceText = waypoints.isEmpty
            ? result!.distanceText
            : result!.totalDistanceText;
        _durationText = waypoints.isEmpty
            ? result.durationText
            : result.totalDurationText;
        _loadingRoute = false;
      });
      // Re-snap onto the new road before drawing the vehicle on it.
      final raw = _driverPos;
      if (raw != null) {
        _applyDriverFix(raw);
      } else {
        _rebuildMarkers();
      }
      if (shouldFitCamera) {
        _didFitCamera = true;
        _fitCameraToRoute(points);
      }
      return;
    }
    if (!mounted) return;
    // A failed refresh keeps the road route already on screen. Swapping it for
    // the straight-line stand-in also dropped the marker off the road until
    // the next refresh succeeded.
    if (_currentRoutePoints.isNotEmpty && !_routeIsFallback) return;
    _useFallbackRoute();
  }

  /// Rebuilds the marker set. Writes to a [ValueNotifier] so the animation
  /// loop repaints the map only — never the surrounding sheet.
  void _rebuildMarkers() {
    if (!mounted) return;
    final driverDisplayPos = _animatedDriverPos ?? _driverPos;
    final atPickup = _phase == RidePhase.atPickup;
    _markers.value = {
      if (_pickupPos != null)
        Marker(
          markerId: const MarkerId('pickup'),
          position: _pickupPos!,
          icon: BitmapDescriptor.defaultMarkerWithHue(
            BitmapDescriptor.hueGreen,
          ),
          // Dimmed once we're standing on it — the drop is what matters now.
          alpha: atPickup ? 0.6 : 1.0,
          infoWindow: InfoWindow(
            title: _multiPickup ? 'Pickup 1' : 'Pickup',
            snippet: _pickupAddress,
          ),
        ),
      // Shown from the start, so the driver sees the second stop before they
      // reach the first; dimmed until it is the next one after it.
      for (var i = 0; i < _laterPickups.length; i++)
        Marker(
          markerId: MarkerId('pickup_${i + 2}'),
          position: LatLng(_laterPickups[i].lat, _laterPickups[i].lng),
          icon: BitmapDescriptor.defaultMarkerWithHue(extraPickupHue),
          alpha: atPickup ? 1.0 : 0.6,
          infoWindow: InfoWindow(
            title: 'Pickup ${i + 2}',
            snippet: _laterPickups[i].displayAddress,
          ),
        ),
      if (atPickup && _dropPos != null)
        Marker(
          markerId: const MarkerId('drop'),
          position: _dropPos!,
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
          infoWindow: InfoWindow(title: 'Drop-off', snippet: _dropAddress),
        ),
      if (driverDisplayPos != null)
        Marker(
          markerId: const MarkerId('driver'),
          position: driverDisplayPos,
          icon:
              _driverIcon?.descriptor ??
              BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
          anchor: const Offset(0.5, 0.5),
          flat: true,
          // Turns the artwork to face the way the vehicle is travelling.
          rotation: _driverIcon?.rotationFor(_driverBearing) ?? 0,
          // Drawn above the pins, so parking on the pickup doesn't hide it.
          zIndexInt: 3,
          infoWindow: const InfoWindow(title: 'You'),
        ),
    };
  }

  void _useFallbackRoute() {
    final destination = _routeDestination;
    if (_driverPos != null && destination != null) {
      final points = [_driverPos!, ..._routeWaypoints, destination];
      _currentRoutePoints = points;
      _routeIsFallback = true;
      _tracker.resetProgress();
      _polylines.value = {
        Polyline(
          polylineId: const PolylineId('fallback_route'),
          points: points,
          color: AppColors.primary,
          width: 4,
          patterns: [PatternItem.dash(20), PatternItem.gap(10)],
        ),
      };
      if (_loadingRoute) setState(() => _loadingRoute = false);
      _rebuildMarkers();
      if (!_didFitCamera) {
        _didFitCamera = true;
        _fitCameraToRoute(points);
      }
    } else {
      _showPickupOnly();
    }
  }

  void _showPickupOnly() {
    if (_pickupPos == null) return;
    _rebuildMarkers();
    if (_loadingRoute && mounted) setState(() => _loadingRoute = false);
    if (!_didFitCamera) {
      _didFitCamera = true;
      _mapController.future.then(
        (c) => c.animateCamera(CameraUpdate.newLatLngZoom(_pickupPos!, 16)),
      );
    }
  }

  Future<void> _fitCameraToRoute(List<LatLng> points) async {
    if (points.isEmpty) return;
    try {
      final controller = await _mapController.future;
      // Modest padding: the map is only half the screen, and the top bar and
      // sheet overlap are already excluded by the map's own padding.
      await MapUtils.fitCameraToPoints(controller, points, padding: 48);
    } catch (e) {
      debugPrint('Camera error: $e');
    }
  }

  /// Frames the driver and the road still ahead of them.
  void _recenter() {
    final driver = _animatedDriverPos ?? _driverPos;
    final route = _currentRoutePoints;
    final ahead = route.isEmpty || _routeIsFallback
        ? route
        : route.sublist(_tracker.routeIndex.clamp(0, route.length - 1));
    final points = <LatLng>[?driver, ...ahead];
    if (points.length >= 2) {
      _fitCameraToRoute(points);
      return;
    }
    final focus = points.isNotEmpty
        ? points.first
        : (_routeDestination ?? _pickupPos);
    if (focus == null) return;
    _mapController.future.then(
      (c) => c.animateCamera(CameraUpdate.newLatLngZoom(focus, 16)),
    );
  }

  // ══════════════════════════════════════════════════════════
  // PHASE TRANSITION  (arrived at pickup → OTP)
  // ══════════════════════════════════════════════════════════

  /// Switches the screen to the OTP phase in place.
  ///
  /// The map, the GPS stream and the marker animator all keep running — only
  /// the route target and the bottom sheet change. This is what replaced
  /// pushing a second full screen, which used to re-create the platform map
  /// view and re-acquire a GPS fix from cold.
  void _enterOtpPhase() {
    if (_phase == RidePhase.atPickup) return;
    setState(() {
      _phase = RidePhase.atPickup;
      _loadingRoute = true;
      _distanceText = '--';
      _durationText = '--';
    });
    // Re-frame on the trip ahead rather than the leg just completed.
    _didFitCamera = false;
    _currentRoutePoints = [];
    _tracker.resetProgress();
    // Invalidate any pickup-bound request still in flight, and clear the guard
    // so this fetch isn't dropped by it — otherwise the spinner could hang
    // until the next 20s refresh tick.
    _routeGeneration++;
    _routeFetchInFlight = false;
    _rebuildMarkers(); // reveal the drop pin straight away
    _fetchRealRoute();
  }

  // ══════════════════════════════════════════════════════════
  // START RIDE  (OTP verification)
  // ══════════════════════════════════════════════════════════

  Future<void> _startRide() async {
    final token = ApiService.authToken;
    final rideId = widget.ride?['_id']?.toString();
    final otp = _otpController.text.trim();

    if (otp.length != 4) {
      _snack('Enter the 4-digit ride OTP');
      return;
    }
    if (token == null || rideId == null) {
      _snack('Ride data missing. Please refresh.');
      return;
    }

    setState(() => _isStarting = true);
    try {
      await _apiService.startRide(token: token, rideId: rideId, otp: otp);
      if (!mounted) return;
      // Keeps Cancel Ride hidden while this screen animates out — `finally`
      // below clears _isStarting before the transition ends.
      _otpVerified = true;
      _locationSub?.cancel();
      _routeRefreshTimer?.cancel();
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => NavigationScreen(ride: widget.ride)),
      );
    } on ApiException catch (e) {
      if (mounted) _snack(e.message);
    } finally {
      if (mounted) setState(() => _isStarting = false);
    }
  }

  // ══════════════════════════════════════════════════════════
  // CANCEL RIDE  (accepted, before the OTP)
  // ══════════════════════════════════════════════════════════

  Future<void> _openCancelSheet() async {
    FocusScope.of(context).unfocus();
    final cancelled = await showCancelRideSheet(
      context,
      onConfirm: _cancelRide,
    );
    if (!cancelled || !mounted) return;

    // Home the same way a completed trip goes: a fresh dashboard re-reads the
    // driver's state from the server, which clears the active ride and lets
    // the location service offer rides again. A plain pop would strand a
    // driver who reached this screen from the splash restore, where there is
    // no dashboard underneath.
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const BottomNavScreen()),
      (route) => false,
    );
    messenger.showSnackBar(
      const SnackBar(
        content: Text('Ride cancelled'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// Sends the cancellation. Throws an [ApiException] when it fails, which the
  /// sheet shows while keeping the driver's reason selected for a retry.
  Future<void> _cancelRide(String reason) async {
    final token = ApiService.authToken;
    final rideId =
        widget.ride?['_id']?.toString() ??
        widget.ride?['rideId']?.toString() ??
        '';
    if (token == null || token.isEmpty || rideId.isEmpty) {
      throw const RequestFailedException('Ride data missing. Please refresh.');
    }

    await _apiService.cancelRide(token: token, rideId: rideId, reason: reason);
    if (!mounted) return;

    // The ride is over: stop following the driver to a pickup that no longer
    // exists, and forget any pickup progress recorded for it.
    _locationSub?.cancel();
    _routeRefreshTimer?.cancel();
    unawaited(StorageService.clearPickupProgress());
    setState(() => _isCancelled = true);
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _openExternalNavigation(LatLng destination) async {
    try {
      final uri = Uri.parse(
        'google.navigation:q=${destination.latitude},${destination.longitude}&mode=d',
      );
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (e) {
      debugPrint('Direct nav intent failed: $e');
    }
    try {
      final uri = Uri.parse(
        'https://www.google.com/maps/dir/?api=1'
        '&destination=${destination.latitude},${destination.longitude}'
        '&travelmode=driving',
      );
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (e) {
      debugPrint('Browser maps failed: $e');
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not open navigation. Please install Google Maps.',
          ),
          backgroundColor: AppColors.dark,
        ),
      );
    }
  }

  Future<void> _callRider(String number) async {
    if (number.isEmpty) {
      // Used to fail silently — the button looked broken.
      _snack("The rider's phone number isn't available.");
      return;
    }
    var opened = false;
    try {
      opened = await launchUrl(Uri(scheme: 'tel', path: number));
    } catch (e) {
      debugPrint('Call error: $e');
    }
    if (!opened) _snack('Could not open the dialer.');
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: AppColors.white,
        body: LayoutBuilder(
          builder: (context, constraints) {
            // Map on the top half of the screen, ride details on the bottom.
            // Measured from the body, so when the OTP keyboard opens both
            // halves shrink and the OTP field stays in view.
            final sheetHeight = constraints.maxHeight / 2;
            return Stack(
              children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  bottom: sheetHeight - _sheetRadius,
                  child: _buildMap(),
                ),
                // Covers only the map area and never swallows taps, so the
                // rider card and action buttons stay usable while the route
                // resolves.
                if (_loadingRoute)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    bottom: sheetHeight,
                    child: IgnorePointer(child: Center(child: _mapSpinner())),
                  ),
                if (_mapReady)
                  Positioned(
                    right: 16,
                    bottom: sheetHeight + 16,
                    child: _recenterButton(),
                  ),
                Positioned(top: 0, left: 0, right: 0, child: _topBar()),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: sheetHeight,
                  child: _bottomSheet(context),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildMap() {
    return ValueListenableBuilder<Set<Marker>>(
      valueListenable: _markers,
      builder: (_, markers, _) => ValueListenableBuilder<Set<Polyline>>(
        valueListenable: _polylines,
        builder: (_, polylines, _) => GoogleMap(
          onMapCreated: (c) {
            if (!_mapController.isCompleted) _mapController.complete(c);
            setState(() => _mapReady = true);
          },
          initialCameraPosition: CameraPosition(
            target: _pickupPos ?? const LatLng(20.5937, 78.9629),
            zoom: 14,
          ),
          markers: markers,
          polylines: polylines,
          myLocationEnabled: false,
          myLocationButtonEnabled: false,
          zoomControlsEnabled: false,
          compassEnabled: false,
          mapToolbarEnabled: false,
          // Keeps the framed route clear of the top bar, and the Google logo
          // clear of the sheet's rounded corners.
          padding: EdgeInsets.only(
            top: MediaQuery.paddingOf(context).top + _topBarHeight,
            bottom: _sheetRadius,
          ),
        ),
      ),
    );
  }

  Widget _mapSpinner() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: AppColors.dark.withValues(alpha: 0.12),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: const SizedBox(
        height: 24,
        width: 24,
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          color: AppColors.primary,
        ),
      ),
    );
  }

  Widget _topBar() {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            _circleButton(
              icon: Icons.arrow_back_rounded,
              onTap: () => Navigator.pop(context),
            ),
            const SizedBox(width: 12),
            Expanded(child: _topInfoPill()),
            const SizedBox(width: 12),
            _sosButton(),
          ],
        ),
      ),
    );
  }

  Widget _circleButton({required IconData icon, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 44,
        width: 44,
        decoration: BoxDecoration(
          color: AppColors.white,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: AppColors.dark.withValues(alpha: 0.12),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Icon(icon, color: AppColors.ink, size: 22),
      ),
    );
  }

  Widget _topInfoPill() {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: AppColors.dark.withValues(alpha: 0.12),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          const Icon(
            Icons.navigation_rounded,
            color: AppColors.primary,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _durationText == '--'
                  ? 'Getting route…'
                  : _phase == RidePhase.toPickup
                  ? '$_durationText  •  $_distanceText to pickup'
                        '${_multiPickup ? ' 1' : ''}'
                  : '$_durationText  •  $_distanceText trip ahead',
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 13,
                color: Color(0xFF1A1A1A),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sosButton() {
    return GestureDetector(
      onTap: () =>
          showSosSheet(context, ride: widget.ride, location: _driverPos),
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.red,
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: AppColors.red.withValues(alpha: 0.4),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: const Text(
          'SOS',
          style: TextStyle(
            color: AppColors.white,
            fontWeight: FontWeight.w900,
            fontSize: 13,
            letterSpacing: 0.8,
          ),
        ),
      ),
    );
  }

  Widget _recenterButton() {
    return GestureDetector(
      onTap: _recenter,
      child: Container(
        height: 48,
        width: 48,
        decoration: BoxDecoration(
          color: AppColors.white,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: AppColors.dark.withValues(alpha: 0.15),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: const Icon(
          Icons.my_location_rounded,
          color: AppColors.primary,
          size: 22,
        ),
      ),
    );
  }

  Widget _bottomSheet(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(_sheetRadius)),
        boxShadow: [
          BoxShadow(
            color: Color(0x22000000),
            blurRadius: 30,
            offset: Offset(0, -8),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            margin: const EdgeInsets.only(top: 10),
            height: 4,
            width: 40,
            decoration: BoxDecoration(
              color: AppColors.line,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          // Scrolls when half the screen can't fit everything — small phones,
          // or the OTP keyboard up. The actions below stay pinned in reach.
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
              child: Column(
                children: [
                  if (_errorMsg != null) ...[
                    _errorBanner(_errorMsg!),
                    const SizedBox(height: 12),
                  ],
                  _riderRow(),
                  const SizedBox(height: 16),
                  _phase == RidePhase.toPickup
                      ? _pickupCard()
                      : _tripRouteCard(),
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              4,
              20,
              MediaQuery.paddingOf(context).bottom + 12,
            ),
            child: _phase == RidePhase.toPickup
                ? _toPickupActions()
                : _otpActions(),
          ),
        ],
      ),
    );
  }

  Widget _errorBanner(String message) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.red.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: AppColors.red,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: AppColors.red,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _riderRow() {
    final ride = widget.ride;
    final riderRaw = ride?['userId'];
    final riderName = riderRaw is Map
        ? (riderRaw['name']?.toString() ?? 'Rider')
        : (ride?['riderName']?.toString() ?? 'Rider');
    final riderPhone = riderRaw is Map
        ? (riderRaw['phone']?.toString() ?? '')
        : (ride?['riderPhone']?.toString() ?? '');
    // Shown only when the API sends one. It used to fall back to a hard-coded
    // 4.8, so every rider without a rating looked like a 4.8.
    final riderRating = ride?['riderRating']?.toString().trim() ?? '';
    final payment = ride?['paymentMethod']?.toString() ?? 'Cash';
    final fare = AppFormatters.money(
      ride?['estimatedFare'] ?? ride?['finalFare'],
    );

    return Row(
      children: [
        Container(
          height: 52,
          width: 52,
          decoration: const BoxDecoration(
            color: AppColors.primaryLight,
            shape: BoxShape.circle,
          ),
          child: Center(
            child: Text(
              riderName.isNotEmpty ? riderName[0].toUpperCase() : 'R',
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: AppColors.primaryDark,
              ),
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                riderName,
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 16,
                  color: Color(0xFF1A1A1A),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  if (riderRating.isNotEmpty) ...[
                    const Icon(
                      Icons.star_rounded,
                      color: AppColors.accent,
                      size: 16,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      riderRating,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: AppColors.muted,
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  _paymentChip(payment),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              fare,
              style: const TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 20,
                color: Color(0xFF1A1A1A),
              ),
            ),
            const SizedBox(height: 6),
            GestureDetector(
              onTap: () => _callRider(riderPhone),
              child: Container(
                height: 40,
                width: 40,
                decoration: BoxDecoration(
                  color: AppColors.green,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.green.withValues(alpha: 0.35),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.phone_rounded,
                  color: AppColors.white,
                  size: 18,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ── Sheet: phase 1 (driving to pickup) ───────────────────

  Widget _pickupCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.trip_origin_rounded,
            color: Color(0xFF43A047),
            size: 22,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _multiPickup
                      ? 'PICKUP 1 OF ${_stops.pickups.length}'
                      : 'PICKUP LOCATION',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: AppColors.muted,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _pickupAddress,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    color: Color(0xFF1A1A1A),
                    height: 1.3,
                  ),
                ),
                if (_distanceText != '--') ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const Icon(
                        Icons.directions_car_rounded,
                        size: 14,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '$_distanceText  •  $_durationText away',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                          color: AppColors.primary,
                        ),
                      ),
                    ],
                  ),
                ],
                // The rest of the pickups, so the driver heads out knowing the
                // trip does not end with this rider.
                for (var i = 0; i < _laterPickups.length; i++) ...[
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Container(
                          height: 8,
                          width: 8,
                          decoration: const BoxDecoration(
                            color: extraPickupColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Then pickup ${i + 2}: '
                          '${_laterPickups[i].displayAddress}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                            color: AppColors.muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _toPickupActions() {
    return Column(
      children: [
        SizedBox(
          width: double.infinity,
          height: 56,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: AppColors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            icon: const Icon(Icons.navigation_rounded, size: 22),
            label: const Text(
              'Navigate to Pickup',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
            ),
            onPressed: _pickupPos == null
                ? null
                : () => _openExternalNavigation(_pickupPos!),
          ),
        ),
        const SizedBox(height: 10),
        _withCancel(
          height: 52,
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.green,
              foregroundColor: AppColors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            icon: const Icon(Icons.check_circle_rounded, size: 22),
            label: Text(
              // Shortened to share the row with Cancel.
              _canCancel ? "I've Arrived" : "I've Arrived at Pickup",
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
            ),
            onPressed: () => _showArrivedSheet(context),
          ),
        ),
      ],
    );
  }

  // ── Sheet: phase 2 (at pickup, verifying OTP) ────────────

  /// Pickup → drop preview, so the driver can see the trip they're about to
  /// start before entering the OTP.
  Widget _tripRouteCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        children: [
          _tripRouteRow(
            color: AppColors.green,
            label: _multiPickup ? 'PICKUP 1' : 'PICKUP',
            address: _pickupAddress,
            dimmed: true,
          ),
          _tripRouteConnector(),
          for (var i = 0; i < _laterPickups.length; i++) ...[
            _tripRouteRow(
              color: extraPickupColor,
              label: 'PICKUP ${i + 2}',
              address: _laterPickups[i].displayAddress,
            ),
            _tripRouteConnector(),
          ],
          _tripRouteRow(
            color: AppColors.red,
            label: 'DROP-OFF',
            address: _dropAddress,
          ),
          if (_distanceText != '--') ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const Icon(
                  Icons.route_rounded,
                  size: 14,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 4),
                Text(
                  '$_distanceText  •  $_durationText trip',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    color: AppColors.primary,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// The short line joining one stop's dot to the next.
  Widget _tripRouteConnector() {
    return Padding(
      padding: const EdgeInsets.only(left: 4, top: 4, bottom: 4),
      child: Row(
        children: [
          Container(
            width: 2,
            height: 18,
            decoration: BoxDecoration(
              color: AppColors.line,
              borderRadius: BorderRadius.circular(1),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tripRouteRow({
    required Color color,
    required String label,
    required String address,
    bool dimmed = false,
  }) {
    return Opacity(
      opacity: dimmed ? 0.55 : 1,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Container(
              height: 10,
              width: 10,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  address,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF1A1A1A),
                    height: 1.3,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _otpActions() {
    return Column(
      children: [
        TextField(
          controller: _otpController,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          // The number pad still lets a paste through, and a pasted "12 34"
          // or "1234." failed the length check with a confusing message.
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          maxLength: 4,
          textAlign: TextAlign.center,
          enabled: !_isStarting,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w900,
            letterSpacing: 8,
            color: Color(0xFF1A1A1A),
          ),
          decoration: InputDecoration(
            hintText: '• • • •',
            hintStyle: TextStyle(
              letterSpacing: 8,
              color: AppColors.muted,
              fontSize: 22,
            ),
            counterText: '',
            labelText: 'Enter Ride OTP',
            prefixIcon: const Icon(
              Icons.lock_rounded,
              color: AppColors.primary,
            ),
            filled: true,
            fillColor: AppColors.white,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 18,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide(color: AppColors.line),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: BorderSide(color: AppColors.line),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(16),
              borderSide: const BorderSide(color: AppColors.primary, width: 2),
            ),
          ),
          onSubmitted: (_) {
            if (!_isStarting) _startRide();
          },
        ),
        const SizedBox(height: 12),
        _withCancel(
          height: 56,
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: AppColors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            onPressed: _isStarting ? null : _startRide,
            icon: _isStarting
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.white,
                    ),
                  )
                : const Icon(Icons.play_arrow_rounded, size: 22),
            label: Text(
              _isStarting ? 'Starting…' : 'Start Ride',
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
            ),
          ),
        ),
      ],
    );
  }

  /// The step's main action, with Cancel pinned beside it for as long as the
  /// ride can still be cancelled — always on screen, never scrolled away.
  /// Once it can't, [primary] takes the full width.
  Widget _withCancel(Widget primary, {required double height}) {
    if (!_canCancel) {
      return SizedBox(width: double.infinity, height: height, child: primary);
    }
    return SizedBox(
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 2, child: _cancelRideButton()),
          const SizedBox(width: 10),
          Expanded(flex: 3, child: primary),
        ],
      ),
    );
  }

  /// Red so it reads as the way out, outlined so it never outshouts the main
  /// action next to it. It only opens the reason sheet, so a stray tap
  /// cancels nothing.
  Widget _cancelRideButton() {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.red,
        backgroundColor: AppColors.red.withValues(alpha: 0.06),
        disabledForegroundColor: AppColors.muted,
        side: BorderSide(
          color: _isStarting ? AppColors.line : AppColors.red,
          width: 1.5,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      // Not while the OTP is being checked — the trip may be starting.
      onPressed: _isStarting ? null : _openCancelSheet,
      icon: const Icon(Icons.close_rounded, size: 20),
      label: const Text(
        'Cancel',
        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
      ),
    );
  }

  Widget _paymentChip(String method) {
    final isCash = method.toLowerCase().contains('cash');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: isCash ? const Color(0xFFE8F5E9) : const Color(0xFFE3F2FD),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isCash ? Icons.payments_rounded : Icons.credit_card_rounded,
            size: 12,
            color: isCash ? AppColors.green : AppColors.primary,
          ),
          const SizedBox(width: 4),
          Text(
            method,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: isCash ? AppColors.green : AppColors.primary,
            ),
          ),
        ],
      ),
    );
  }

  void _showArrivedSheet(BuildContext context) {
    bool isConfirming = false;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => Container(
        padding: const EdgeInsets.all(24),
        decoration: const BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 4,
              width: 40,
              decoration: BoxDecoration(
                color: AppColors.line,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 20),
            Container(
              height: 64,
              width: 64,
              decoration: const BoxDecoration(
                color: Color(0xFFE8F5E9),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.check_circle_rounded,
                color: Color(0xFF43A047),
                size: 36,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              _multiPickup ? 'Arrived at Pickup 1?' : 'Arrived at Pickup?',
              style: const TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 20,
                color: Color(0xFF1A1A1A),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Please confirm only after reaching the exact pickup location. '
              'The rider will be asked to share OTP.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.muted,
                fontSize: 14,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: BorderSide(color: AppColors.line),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: () => Navigator.pop(context),
                    child: const Text(
                      'Not Yet',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: AppColors.muted,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  // Bug: `isConfirming` used to be declared inside the
                  // builder, so every rebuild reset it to false and the
                  // spinner never showed — nor did it block a double tap.
                  child: StatefulBuilder(
                    builder: (context, setSheetState) {
                      return ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.green,
                          foregroundColor: AppColors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: isConfirming
                            ? null
                            : () async {
                                final rideId =
                                    widget.ride?['_id']?.toString() ??
                                    widget.ride?['rideId']?.toString() ??
                                    '';
                                final token = ApiService.authToken;

                                if (rideId.isEmpty ||
                                    token == null ||
                                    token.isEmpty) {
                                  Navigator.pop(context);
                                  ScaffoldMessenger.of(
                                    this.context,
                                  ).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Unable to confirm arrival. Please try again.',
                                      ),
                                      backgroundColor: AppColors.red,
                                    ),
                                  );
                                  return;
                                }

                                setSheetState(() => isConfirming = true);

                                // Captured before the await so the sheet can be
                                // dismissed without touching a stale context.
                                final sheetNavigator = Navigator.of(context);

                                try {
                                  await _apiService.arriveAtPickup(
                                    token: token,
                                    rideId: rideId,
                                  );

                                  if (!mounted) return;
                                  sheetNavigator.pop();
                                  // Stay on this screen: swap to the OTP
                                  // phase rather than pushing a new one, so
                                  // the map and GPS stream keep running.
                                  _enterOtpPhase();
                                } on ApiException catch (e) {
                                  setSheetState(() => isConfirming = false);
                                  ScaffoldMessenger.of(
                                    this.context,
                                  ).showSnackBar(
                                    SnackBar(
                                      content: Text(e.message),
                                      backgroundColor: AppColors.red,
                                    ),
                                  );
                                } catch (e) {
                                  // Everything the API layer can fail with is
                                  // an ApiException and is handled above with
                                  // its own driver-facing copy. This is now
                                  // only reached by a genuine defect, so it
                                  // logs the detail rather than showing the
                                  // driver raw exception text.
                                  debugPrint('Arrival confirmation failed: $e');
                                  setSheetState(() => isConfirming = false);
                                  ScaffoldMessenger.of(
                                    this.context,
                                  ).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Could not confirm your arrival. Please try again.',
                                      ),
                                      backgroundColor: AppColors.red,
                                    ),
                                  );
                                }
                              },
                        child: isConfirming
                            ? const SizedBox(
                                height: 18,
                                width: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppColors.white,
                                ),
                              )
                            : const Text(
                                'Confirm Arrival',
                                style: TextStyle(fontWeight: FontWeight.w900),
                              ),
                      );
                    },
                  ),
                ),
              ],
            ),
            SizedBox(height: MediaQuery.of(context).padding.bottom + 8),
          ],
        ),
      ),
    );
  }
}
