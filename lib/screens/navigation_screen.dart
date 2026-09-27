import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants/app_colors.dart';
import '../core/api_exception.dart';
import '../models/ride_stops.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../utils/app_formatters.dart';
import '../utils/map_utils.dart';
import '../widgets/ride_stop_widgets.dart';
import '../widgets/sos_sheet.dart';
import 'trip_completed_screen.dart';

class NavigationScreen extends StatefulWidget {
  final Map<String, dynamic>? ride;

  const NavigationScreen({super.key, this.ride});

  @override
  State<NavigationScreen> createState() => _NavigationScreenState();
}

class _NavigationScreenState extends State<NavigationScreen> {
  /// Height of the floating top bar (back, ETA, SOS) below the status bar.
  static const double _topBarHeight = 64;

  /// Corner radius of the bottom sheet. The map runs this far under the sheet
  /// so the rounded corners sit over the map rather than over a blank strip.
  static const double _sheetRadius = 28;

  final ApiService _apiService = ApiService();

  final Completer<GoogleMapController> _mapController = Completer();

  /// Map layers live in notifiers rather than in [State]: the driver marker
  /// animation ticks ~13x/sec, and routing that through `setState` rebuilt the
  /// entire bottom sheet (stats, route card, buttons) on every frame.
  final ValueNotifier<Set<Marker>> _markers = ValueNotifier({});
  final ValueNotifier<Set<Polyline>> _polylines = ValueNotifier({});
  bool _mapReady = false;
  bool _mapLoading = true;
  bool _didFitCamera = false;

  /// A first framing is waiting for the map to be laid out; see
  /// [_fitCameraOnce].
  bool _cameraFitPending = false;
  DriverIcon? _driverIcon;

  LatLng? _pickupLatLng;
  LatLng? _dropLatLng;

  /// The ride's pickups and drop in visiting order. Only consulted for a ride
  /// that collects from more than one place — a single-pickup trip runs
  /// straight to `drop` exactly as it always has.
  late final RideStops _stops;

  bool get _multiPickup => _stops.hasMultiplePickups;

  /// Pickups on board. Starting the trip took the OTP at pickup 1, so this
  /// begins at one; the driver confirms each later pickup on this screen, and
  /// the count is kept on the device — the backend has no per-stop status —
  /// so a restart resumes at the right stop.
  int _collectedPickups = 1;

  /// The pickup still to be collected, or null once every one is on board and
  /// the trip runs to the drop like any other.
  RideStop? get _pendingPickup =>
      _multiPickup ? _stops.nextPickup(_collectedPickups) : null;

  /// "2" for the second pickup — how the driver is told which stop is next.
  int get _pendingPickupNumber => _collectedPickups + 1;

  LatLng? get _pendingPickupLatLng {
    final stop = _pendingPickup;
    return stop == null ? null : LatLng(stop.lat, stop.lng);
  }

  String? get _rideId => widget.ride?['_id']?.toString();

  /// Bumped when the route target changes — a pickup confirmed — so a
  /// Directions response for the old target that lands afterwards is dropped
  /// instead of being drawn as the current route.
  int _routeGeneration = 0;

  /// The raw GPS fix. What the driver sees is [_animatedDriverPos], which is
  /// snapped to the road — routing still works off the unsnapped position.
  LatLng? _driverLatLng;
  MarkerAnimator? _markerAnimator;
  LatLng? _animatedDriverPos;
  double _driverBearing = 0;

  /// Keeps the marker on the road and facing the way the route runs.
  final DriverTracker _tracker = DriverTracker();

  String _pickupAddress = 'Resolving…';
  String _dropAddress = 'Resolving…';

  String _liveDistance = '--';
  String _liveEta = '--';
  List<LatLng> _currentRoutePoints = [];

  /// The route on screen is the straight-line stand-in drawn when Directions
  /// fails. It is not a road, so the marker is never snapped onto it.
  bool _routeIsFallback = false;

  StreamSubscription<Position>? _locationSub;
  Timer? _routeRefreshTimer;
  bool _routeFetchInFlight = false;
  DateTime? _lastDeviationReroute;

  bool _isEndingRide = false;

  @override
  void initState() {
    super.initState();
    _pickupLatLng = MapUtils.ridePointToLatLng(widget.ride?['pickup']);
    _dropLatLng = MapUtils.ridePointToLatLng(widget.ride?['drop']);
    _stops = RideStops.fromRide(widget.ride);

    _loadDriverIcon();
    _initAddresses();
    _initLocationAndRoute();
  }

  @override
  void dispose() {
    _locationSub?.cancel();
    _routeRefreshTimer?.cancel();
    _markerAnimator?.dispose();
    _markers.dispose();
    _polylines.dispose();
    super.dispose();
  }

  Future<void> _loadDriverIcon() async {
    final icon = await MapUtils.driverIcon();
    if (!mounted || icon == null) return;
    _driverIcon = icon;
    _rebuildMarkers();
  }

  Future<void> _initAddresses() async {
    await Future.wait([
      _resolveAddress(
        raw: widget.ride?['pickup'],
        pos: _pickupLatLng,
        apply: (a) => _pickupAddress = a,
      ),
      _resolveAddress(
        raw: widget.ride?['drop'],
        pos: _dropLatLng,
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

  Future<void> _initLocationAndRoute() async {
    // Which stop is next decides the first route, so it is read before one is
    // requested.
    if (_multiPickup) await _loadPickupProgress();
    // Paint the pickup/drop pins before any network or GPS work so the map is
    // never blank while the fix and Directions call are in flight.
    _rebuildMarkers();
    await _fetchInitialLocation();
    await _buildRoute();
    _startLiveTracking();
  }

  Future<void> _loadPickupProgress() async {
    final rideId = _rideId;
    if (rideId == null) return;
    final stored = await StorageService.getPickupsCollected(rideId);
    if (stored == null || !mounted) return;
    setState(() => _collectedPickups = stored.clamp(1, _stops.pickups.length));
  }

  Future<void> _fetchInitialLocation() async {
    await MapUtils.resolveDriverPosition(
      onFix: (pos, isFresh) {
        if (!mounted) return;
        _driverLatLng = pos;
        _applyDriverFix(pos);
      },
    );
  }

  /// Puts a raw GPS fix on the road and turns the marker to face the way the
  /// route runs there, then repaints the polyline split and the markers.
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
      // Following the road's own vertices keeps the vehicle on it round a
      // corner, instead of gliding straight across whatever is on the inside.
      animator.updateTarget(fix.position, bearing: fix.bearing, via: fix.via);
    }

    _updateTravelledPolyline(fix.position);
    _rebuildMarkers();
    return fix;
  }

  /// Called ~13x/sec while the car marker glides between GPS fixes.
  /// Deliberately does the minimum: move the marker, nothing else.
  /// The travelled/remaining polyline split is *not* recomputed here — that is
  /// O(route length) trigonometry and only needs to run on a real position
  /// update, not on every interpolated frame.
  void _onMarkerAnimationFrame(LatLng p, double bearing) {
    if (!mounted) return;
    _animatedDriverPos = p;
    _driverBearing = bearing;
    _rebuildMarkers();
  }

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
            _driverLatLng = newPos;

            // A parked vehicle's reported heading is noise, so it only counts
            // once we're actually moving.
            final fix = _applyDriverFix(
              newPos,
              gpsHeading: pos.speed > 1 && pos.heading >= 0
                  ? pos.heading
                  : null,
            );

            // Bug #10: route deviation detection
            if (_currentRoutePoints.isNotEmpty && !_routeIsFallback) {
              // Throttled: without this, every GPS ping while off-route fires
              // its own Directions request. Uses the tracker's own threshold:
              // with a larger one, a fix in between was drawn off the road yet
              // never triggered a re-route.
              final last = _lastDeviationReroute;
              final cooledDown =
                  last == null ||
                  DateTime.now().difference(last) > const Duration(seconds: 15);
              if (fix.offRoute && cooledDown) {
                _lastDeviationReroute = DateTime.now();
                _buildRoute();
              }
            }
          },
          // Location switched off mid-ride, or permission revoked. The last
          // position stays on the map; without a handler this surfaced as an
          // unhandled async error.
          onError: (Object e) => debugPrint('Location stream error: $e'),
        );

    _routeRefreshTimer?.cancel();
    _routeRefreshTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted && _driverLatLng != null) _buildRoute();
    });
  }

  Future<void> _buildRoute() async {
    final dest = _dropLatLng;
    final origin = _driverLatLng ?? _pickupLatLng;
    if (dest == null || origin == null) {
      if (mounted && _mapLoading) setState(() => _mapLoading = false);
      return;
    }
    // Stops the refresh tick, a deviation re-route and the initial load from
    // racing each other's results onto the map.
    if (_routeFetchInFlight) return;
    _routeFetchInFlight = true;
    final generation = _routeGeneration;

    // With a pickup still to collect, the route runs through it to the drop,
    // and its first leg — what the ETA and distance describe — ends there.
    final pending = _pendingPickupLatLng;
    final waypoints = pending == null ? const <LatLng>[] : [pending];

    final DirectionsResult? result;
    try {
      result = await MapUtils.fetchRoute(
        origin: origin,
        destination: dest,
        waypoints: waypoints,
      );
    } finally {
      _routeFetchInFlight = false;
    }
    if (!mounted) return;
    // A pickup was confirmed while this was in flight: it leads through a
    // stop the driver has already collected.
    if (generation != _routeGeneration) return;

    if (result == null) {
      // A failed refresh keeps the road route already on screen. Swapping it
      // for the straight-line stand-in also dropped the marker off the road
      // until the next refresh succeeded.
      if (_currentRoutePoints.isNotEmpty && !_routeIsFallback) return;
      _buildFallback(origin, dest, via: waypoints);
      return;
    }

    _currentRoutePoints = result.points;
    _routeIsFallback = false;
    _tracker.resetProgress(); // new route — restart progress tracking
    setState(() {
      _liveDistance = result!.distanceText;
      _liveEta = result.durationText;
      _mapLoading = false;
    });
    final raw = _driverLatLng;
    if (raw != null) {
      // Re-snap onto the new road before drawing it.
      _applyDriverFix(raw);
    } else {
      _updateTravelledPolyline(null);
      _rebuildMarkers();
    }
    _fitCameraOnce(result.points);
  }

  // Bug #9: travelled polyline hiding
  void _updateTravelledPolyline(LatLng? driverPos) {
    // The dashed stand-in is left as drawn — it isn't a road to make progress
    // along.
    if (_currentRoutePoints.isEmpty || _routeIsFallback) return;

    // [DriverTracker] already walked the route to snap the marker, so the
    // progress index it kept is reused rather than rescanned here.
    final (travelled, remaining) = driverPos == null
        ? (const <LatLng>[], _currentRoutePoints)
        : MapUtils.splitRouteAtIndex(
            driverPos,
            _currentRoutePoints,
            _tracker.routeIndex,
          );

    final polylines = <Polyline>{};
    if (travelled.length > 1) {
      polylines.add(
        Polyline(
          polylineId: const PolylineId('travelled'),
          points: travelled,
          color: Colors.grey.shade400,
          width: 5,
          startCap: Cap.roundCap,
          endCap: Cap.roundCap,
          jointType: JointType.round,
        ),
      );
    }
    if (remaining.length > 1) {
      polylines.add(
        Polyline(
          polylineId: const PolylineId('nav_route'),
          points: remaining,
          color: AppColors.primary,
          width: 6,
          startCap: Cap.roundCap,
          endCap: Cap.roundCap,
          jointType: JointType.round,
        ),
      );
    }
    _polylines.value = polylines;
  }

  void _buildFallback(
    LatLng origin,
    LatLng dest, {
    List<LatLng> via = const [],
  }) {
    if (!mounted) return;
    final points = [origin, ...via, dest];
    _currentRoutePoints = points;
    _routeIsFallback = true;
    _tracker.resetProgress();
    _polylines.value = {
      Polyline(
        polylineId: const PolylineId('fallback'),
        points: points,
        color: AppColors.primary,
        width: 4,
        patterns: [PatternItem.dash(20), PatternItem.gap(10)],
      ),
    };
    if (_mapLoading) setState(() => _mapLoading = false);
    _rebuildMarkers();
    _fitCameraOnce(points);
  }

  /// Rebuilds the marker set. Writes to a [ValueNotifier] so the animation
  /// loop repaints the map only — never the surrounding sheet.
  void _rebuildMarkers() {
    if (!mounted) return;
    final icon = _driverIcon;
    final driverPos = _animatedDriverPos ?? _driverLatLng;
    final newMarkers = <Marker>{};
    if (_pickupLatLng != null) {
      newMarkers.add(
        Marker(
          markerId: const MarkerId('pickup'),
          position: _pickupLatLng!,
          icon: BitmapDescriptor.defaultMarkerWithHue(
            BitmapDescriptor.hueGreen,
          ),
          alpha: 0.6,
          infoWindow: InfoWindow(
            title: _multiPickup ? 'Pickup 1' : 'Pickup',
            snippet: _pickupAddress,
          ),
        ),
      );
    }
    if (_multiPickup) {
      final pending = _pendingPickup;
      for (var i = 1; i < _stops.pickups.length; i++) {
        final stop = _stops.pickups[i];
        newMarkers.add(
          Marker(
            markerId: MarkerId('pickup_${i + 1}'),
            position: LatLng(stop.lat, stop.lng),
            icon: BitmapDescriptor.defaultMarkerWithHue(extraPickupHue),
            // Full strength only while it is where the driver is headed.
            alpha: identical(stop, pending) ? 1.0 : 0.6,
            infoWindow: InfoWindow(
              title: 'Pickup ${i + 1}',
              snippet: stop.displayAddress,
            ),
          ),
        );
      }
    }
    if (_dropLatLng != null) {
      newMarkers.add(
        Marker(
          markerId: const MarkerId('drop'),
          position: _dropLatLng!,
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
          infoWindow: InfoWindow(title: 'Destination', snippet: _dropAddress),
        ),
      );
    }
    if (driverPos != null) {
      newMarkers.add(
        Marker(
          markerId: const MarkerId('driver'),
          position: driverPos,
          icon:
              icon?.descriptor ??
              BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
          anchor: const Offset(0.5, 0.5),
          flat: true,
          // Turns the artwork to face the way the vehicle is travelling.
          rotation: icon?.rotationFor(_driverBearing) ?? 0,
          zIndexInt: 3,
          infoWindow: const InfoWindow(title: 'You'),
        ),
      );
    }
    _markers.value = newMarkers;
  }

  /// Frames the route the first time one is drawn. Later refreshes leave the
  /// camera alone, so a driver who has panned or zoomed isn't yanked back
  /// every 20 seconds.
  ///
  /// Straight after the OTP, the first route is usually ready at once — the
  /// OTP screen fetched the same one seconds earlier and it is still cached —
  /// so it lands while this page is sliding in and before the map view has
  /// been laid out. Fitting bounds then throws ("map size can't be 0"), and
  /// the old code, having already marked the camera fitted, never tried again:
  /// the map stayed on its initial zoom around the drop. So this waits for the
  /// map and the page transition, and only counts a fit that worked.
  Future<void> _fitCameraOnce(List<LatLng> points) async {
    if (_didFitCamera || _cameraFitPending) return;
    _cameraFitPending = true;
    try {
      await _mapController.future;
      if (!mounted) return;
      await _pageTransitionDone();
      for (var attempt = 0; attempt < 4; attempt++) {
        if (!mounted || _didFitCamera) return;
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        // The newest route, in case a refresh replaced it while waiting.
        final latest = _currentRoutePoints.isNotEmpty
            ? _currentRoutePoints
            : points;
        if (await _fitCamera(latest)) {
          _didFitCamera = true;
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    } finally {
      _cameraFitPending = false;
    }
  }

  /// Completes once this page has finished animating in.
  Future<void> _pageTransitionDone() async {
    final animation = ModalRoute.of(context)?.animation;
    if (animation == null || animation.isCompleted) return;
    final done = Completer<void>();
    void onStatus(AnimationStatus status) {
      if (status != AnimationStatus.forward && !done.isCompleted) {
        done.complete();
      }
    }

    animation.addStatusListener(onStatus);
    try {
      // Bounded, so a transition that never reports back can't hold the
      // framing forever.
      await done.future.timeout(const Duration(seconds: 2), onTimeout: () {});
    } finally {
      animation.removeStatusListener(onStatus);
    }
  }

  /// Moves the camera to show [points]. Returns whether it did.
  Future<bool> _fitCamera(List<LatLng> points) async {
    if (points.isEmpty) return false;
    try {
      final controller = await _mapController.future;
      // Modest padding: the map is only half the screen, and the top bar and
      // sheet overlap are already excluded by the map's own padding.
      await MapUtils.fitCameraToPoints(controller, points, padding: 48);
      return true;
    } catch (e) {
      debugPrint('Camera error: $e');
      return false;
    }
  }

  /// Frames the driver and the road still ahead of them.
  void _recenter() {
    final driver = _animatedDriverPos ?? _driverLatLng;
    final route = _currentRoutePoints;
    final ahead = route.isEmpty || _routeIsFallback
        ? route
        : route.sublist(_tracker.routeIndex.clamp(0, route.length - 1));
    final points = <LatLng>[?driver, ...ahead];
    if (points.length >= 2) {
      _fitCamera(points);
      return;
    }
    final focus = points.isNotEmpty
        ? points.first
        : (_pendingPickupLatLng ?? _dropLatLng);
    if (focus == null) return;
    _mapController.future.then(
      (c) => c.animateCamera(CameraUpdate.newLatLngZoom(focus, 15)),
    );
  }

  /// The driver has the rider at the pending pickup on board: point the route,
  /// the ETA and Open Maps at the next stop.
  ///
  /// Nothing is sent to the backend — it has no per-stop status to set. The
  /// count is stored on the device, keyed by ride, so a restart resumes here.
  Future<void> _confirmPendingPickup() async {
    if (_pendingPickup == null) return;
    final number = _pendingPickupNumber;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'Picked up at stop $number?',
          style: const TextStyle(fontWeight: FontWeight.w900),
        ),
        content: const Text(
          'Confirm only once the rider is in the vehicle. Navigation will '
          'then move on to the next stop.',
          style: TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Not Yet'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.green,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text(
              'Confirm',
              style: TextStyle(fontWeight: FontWeight.w900),
            ),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    final collected = _collectedPickups + 1;
    final rideId = _rideId;
    if (rideId != null) {
      await StorageService.savePickupsCollected(rideId, collected);
    }
    if (!mounted) return;

    setState(() {
      _collectedPickups = collected;
      _liveDistance = '--';
      _liveEta = '--';
      _mapLoading = true;
    });
    // Same reset a new destination always gets: frame the new route, restart
    // progress along it, and drop any request still heading for the old one.
    _currentRoutePoints = [];
    _tracker.resetProgress();
    _didFitCamera = false;
    _routeGeneration++;
    _routeFetchInFlight = false;
    _rebuildMarkers();
    _buildRoute();
  }

  Future<void> _endRide() async {
    final token = ApiService.authToken;
    final rideId = widget.ride?['_id']?.toString();
    if (token == null || rideId == null) {
      _snack('Ride data missing. Please refresh.');
      return;
    }
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          'End Ride?',
          style: TextStyle(fontWeight: FontWeight.w900),
        ),
        content: const Text(
          'Confirm that you have reached the drop location and the ride is complete.',
          style: TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Not Yet'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.red,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text(
              'End Ride',
              style: TextStyle(fontWeight: FontWeight.w900),
            ),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _isEndingRide = true);
    try {
      final completedRide = await _apiService.endRide(
        token: token,
        rideId: rideId,
      );
      if (!mounted) return;

      // Torn down only once the server has confirmed the trip is over.
      // Cancelling before the call meant a refused or failed end-ride left the
      // driver on this screen with a frozen map and no live position, still on
      // a trip the backend considers open.
      _locationSub?.cancel();
      _routeRefreshTimer?.cancel();
      unawaited(StorageService.clearPickupProgress());

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          // `endRide` returns null when the server confirms the trip is over
          // but echoes no ride back. That is still a completed trip, so fall
          // back to the one we already hold rather than handing the completion
          // screen a null it will read as "Ride ID is missing".
          builder: (_) => TripCompletedScreen(
            ride: completedRide ?? widget.ride,
            token: token,
          ),
        ),
      );
    } on ApiException catch (e) {
      if (mounted) _snack(e.message);
    } finally {
      if (mounted) setState(() => _isEndingRide = false);
    }
  }

  /// Hands the next stop to Google Maps: a pickup still to be collected,
  /// otherwise the drop.
  Future<void> _openExternalNav() async {
    final d = _pendingPickupLatLng ?? _dropLatLng;
    if (d == null) {
      _snack('Drop location is not available for this ride.');
      return;
    }
    try {
      final uri = Uri.parse(
        'google.navigation:q=${d.latitude},${d.longitude}&mode=d',
      );
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    try {
      final uri = Uri.parse(
        'https://www.google.com/maps/dir/?api=1'
        '&destination=${d.latitude},${d.longitude}&travelmode=driving',
      );
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    _snack('Could not open navigation. Please install Google Maps.');
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
    );
  }

  // Bug #16: back button confirmation
  Future<bool> _onWillPop() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text(
          'Leave navigation?',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        content: const Text(
          'A ride is in progress. Are you sure you want to leave this screen? You can return from the dashboard.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Stay'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    return confirm ?? false;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final ok = await _onWillPop();
        if (ok && context.mounted) Navigator.pop(context);
      },
      // Dark status-bar icons over the light map tiles.
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: Scaffold(
          backgroundColor: AppColors.surfaceAlt,
          body: LayoutBuilder(
            builder: (context, constraints) {
              // Map on the top half of the screen, trip details on the bottom.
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
                  // Non-blocking: the driver can still use the sheet's actions
                  // while the route is resolving.
                  if (_mapLoading)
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
                      child: _buildRecenterBtn(),
                    ),
                  Positioned(top: 0, left: 0, right: 0, child: _buildTopBar()),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: sheetHeight,
                    child: _buildBottomSheet(),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildMap() {
    final initialTarget =
        _dropLatLng ?? _pickupLatLng ?? const LatLng(17.385044, 78.486671);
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
            target: initialTarget,
            zoom: 13,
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
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .12),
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

  Widget _buildTopBar() {
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            _circleBtn(
              icon: Icons.arrow_back_rounded,
              // Goes through the PopScope above, which asks for confirmation.
              onTap: () => Navigator.maybePop(context),
            ),
            const SizedBox(width: 10),
            Expanded(child: _buildEtaPill()),
            const SizedBox(width: 10),
            _buildSosBtn(),
          ],
        ),
      ),
    );
  }

  Widget _circleBtn({required IconData icon, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 44,
        width: 44,
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .12),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Icon(icon, color: AppColors.dark, size: 20),
      ),
    );
  }

  Widget _buildEtaPill() {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .12),
            blurRadius: 10,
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
              _pendingPickup != null
                  ? (_liveEta == '--'
                        ? 'Heading to pickup $_pendingPickupNumber'
                        : '$_liveEta  •  $_liveDistance to pickup '
                              '$_pendingPickupNumber')
                  : _liveEta == '--'
                  ? 'Heading to drop-off'
                  : '$_liveEta  •  $_liveDistance',
              style: const TextStyle(
                color: AppColors.dark,
                fontWeight: FontWeight.w800,
                fontSize: 13,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSosBtn() {
    return GestureDetector(
      onTap: () =>
          showSosSheet(context, ride: widget.ride, location: _driverLatLng),
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.red,
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: AppColors.red.withValues(alpha: .40),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: const Text(
          'SOS',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w900,
            fontSize: 14,
            letterSpacing: 0.8,
          ),
        ),
      ),
    );
  }

  Widget _buildRecenterBtn() {
    return GestureDetector(
      onTap: _recenter,
      child: Container(
        height: 48,
        width: 48,
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: .15),
              blurRadius: 10,
              offset: const Offset(0, 3),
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

  Widget _buildBottomSheet() {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(_sheetRadius)),
        boxShadow: [
          BoxShadow(
            color: Color(0x22000000),
            blurRadius: 24,
            offset: Offset(0, -6),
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
              color: Colors.grey.shade300,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          // Scrolls on short screens, where half the height can't fit
          // everything; the actions below stay pinned within thumb reach.
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: Column(
                children: [
                  _buildStatsRow(),
                  const SizedBox(height: 12),
                  _buildRouteCard(),
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              4,
              16,
              MediaQuery.paddingOf(context).bottom + 12,
            ),
            child: _buildActionButtons(),
          ),
        ],
      ),
    );
  }

  /// Reads a number the API may send as either a number or a string.
  static double? _asDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  Widget _buildStatsRow() {
    // The ride's own figures cover the whole trip, so they are no stand-in for
    // the leg to a pickup still ahead.
    final toPickup = _pendingPickup != null;
    final distKm = toPickup ? null : _asDouble(widget.ride?['distance']);
    final durMin = toPickup ? null : _asDouble(widget.ride?['duration']);
    final fareRaw = widget.ride?['estimatedFare'] ?? widget.ride?['finalFare'];
    final distVal = _liveDistance != '--'
        ? _liveDistance
        : distKm != null
        ? '${distKm.toStringAsFixed(1)} km'
        : '--';
    final etaVal = _liveEta != '--'
        ? _liveEta
        : durMin != null
        ? '${durMin.ceil()} min'
        : '--';
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF8F9FA),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFEEEEEE)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _statItem(
              icon: Icons.route_rounded,
              value: distVal,
              label: _pendingPickup != null
                  ? 'To Pickup $_pendingPickupNumber'
                  : 'To Drop',
            ),
          ),
          Container(width: 1, height: 36, color: const Color(0xFFE2E8F0)),
          Expanded(
            child: _statItem(
              icon: Icons.timer_rounded,
              value: etaVal,
              label: 'Est. Time',
            ),
          ),
          Container(width: 1, height: 36, color: const Color(0xFFE2E8F0)),
          Expanded(
            child: _statItem(
              icon: Icons.currency_rupee_rounded,
              value: fareRaw == null ? '--' : AppFormatters.money(fareRaw),
              label: 'Fare',
            ),
          ),
        ],
      ),
    );
  }

  Widget _statItem({
    required IconData icon,
    required String value,
    required String label,
  }) {
    return Column(
      children: [
        Icon(icon, color: AppColors.primary, size: 20),
        const SizedBox(height: 5),
        // Shrinks a long value ("1 hour 12 mins") to fit rather than wrapping
        // it and knocking the three columns out of line.
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: const TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 13,
              color: AppColors.dark,
            ),
            maxLines: 1,
          ),
        ),
        Text(
          label,
          style: const TextStyle(
            fontSize: 10,
            color: AppColors.muted,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildRouteCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF8F9FA),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFEEEEEE)),
      ),
      child: Column(
        // Start-aligned so the connector sits under the dots — centred, it
        // floated in the middle of the card.
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Opacity(
            opacity: 0.55,
            child: _routeRow(
              color: AppColors.green,
              label: _multiPickup ? 'PICKUP 1' : 'PICKUP',
              address: _pickupAddress,
            ),
          ),
          _routeConnector(),
          // Later pickups, dimmed like the first once collected.
          if (_multiPickup)
            for (var i = 1; i < _stops.pickups.length; i++) ...[
              Opacity(
                opacity: i < _collectedPickups ? 0.55 : 1,
                child: _routeRow(
                  color: extraPickupColor,
                  label: 'PICKUP ${i + 1}',
                  address: _stops.pickups[i].displayAddress,
                ),
              ),
              _routeConnector(),
            ],
          _routeRow(
            color: AppColors.red,
            label: 'DROP-OFF',
            address: _dropAddress,
          ),
        ],
      ),
    );
  }

  /// The short line joining one stop's dot to the next.
  Widget _routeConnector() {
    return Padding(
      padding: const EdgeInsets.only(left: 4, top: 5, bottom: 5),
      child: Container(
        width: 2,
        height: 18,
        decoration: BoxDecoration(
          color: const Color(0xFFCBD5E1),
          borderRadius: BorderRadius.circular(1),
        ),
      ),
    );
  }

  Widget _routeRow({
    required Color color,
    required String label,
    required String address,
  }) {
    return Row(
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
                  color: AppColors.dark,
                  height: 1.3,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildActionButtons() {
    if (_pendingPickup == null) return _mapsAndEndRideButtons();
    // A pickup still to collect leads the actions, the way "I've Arrived at
    // Pickup" leads them on the way to the first rider. End Ride stays below
    // it: a rider who never shows at the stop must not trap the trip.
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: double.infinity,
          height: 50,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.green,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            onPressed: _confirmPendingPickup,
            icon: const Icon(Icons.how_to_reg_rounded, size: 20),
            label: Text(
              'Picked up at stop $_pendingPickupNumber',
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
          ),
        ),
        const SizedBox(height: 10),
        _mapsAndEndRideButtons(),
      ],
    );
  }

  Widget _mapsAndEndRideButtons() {
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 50,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: AppColors.primary),
                foregroundColor: AppColors.primary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: _openExternalNav,
              icon: const Icon(Icons.navigation_rounded, size: 18),
              label: const Text(
                'Open Maps',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: SizedBox(
            height: 50,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.red,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: _isEndingRide ? null : _endRide,
              icon: _isEndingRide
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.stop_circle_rounded, size: 18),
              label: Text(
                _isEndingRide ? 'Ending…' : 'End Ride',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
