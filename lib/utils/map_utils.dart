import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;

import '../constants/env.dart';
import 'driver_vehicle.dart';

/// A driver marker icon, together with the rotation correction its artwork
/// needs.
class DriverIcon {
  final BitmapDescriptor descriptor;

  /// Degrees to add to a compass bearing before handing it to
  /// [Marker.rotation]. Every vehicle asset is drawn nose-down, so north (0°)
  /// has to be rendered as a half turn.
  final double headingOffset;

  const DriverIcon(this.descriptor, this.headingOffset);

  /// The [Marker.rotation] that points this artwork along [bearing].
  double rotationFor(double bearing) => (bearing + headingOffset) % 360;
}

/// Shared map utilities for the driver app.
/// Avoids duplication of polyline decoding, geocoding, etc.
class MapUtils {
  MapUtils._();

  static const _apiKey = Env.googleMapsKey;

  /// Warns once per feature that the web-service key is missing.
  ///
  /// Once, because both callers run on a timer — geocoding on every ride card
  /// and routing every 20s — and an unthrottled log would bury everything
  /// else. The degradation is silent to the driver by design (coordinates
  /// instead of an address, a straight line instead of a road route), so this
  /// line is the only signal a developer gets that the build is missing
  /// `--dart-define=GOOGLE_MAPS_KEY=...`.
  static final Set<String> _warnedMissingKey = <String>{};

  static void _warnMissingKey(String feature) {
    if (!_warnedMissingKey.add(feature)) return;
    debugPrint(
      '[MapUtils] GOOGLE_MAPS_KEY is not set — $feature is disabled. '
      'Pass --dart-define=GOOGLE_MAPS_KEY=<key> to enable it.',
    );
  }

  // ── Driver marker icon (decoded once per app session) ─────

  /// Artwork per vehicle class. [width] is the marker's on-screen width in
  /// logical pixels; the assets have very different natural sizes, so each is
  /// scaled to leave the vehicle itself about the same length on the map.
  static const Map<VehicleKind, ({String asset, double width})> _vehicleAssets =
      {
        VehicleKind.bike: (asset: 'assets/icons/Bike.png', width: 32),
        VehicleKind.auto: (asset: 'assets/icons/Auto.png', width: 33),
        VehicleKind.car: (asset: 'assets/icons/car.png', width: 46),
        VehicleKind.carLarge: (asset: 'assets/icons/car_big.png', width: 52),
      };

  /// All four assets are top-down views drawn facing south.
  static const double _iconHeadingOffset = 180;

  static final Map<VehicleKind, DriverIcon> _iconCache = {};
  static final Map<VehicleKind, Future<DriverIcon?>> _iconPending = {};

  /// Loads (and caches) the marker icon for [kind].
  ///
  /// Decoding the asset costs a platform round-trip, so every screen that
  /// shows the driver marker shares one descriptor instead of re-decoding it
  /// on each push. Returns null if the asset is missing — callers should fall
  /// back to a default marker.
  static Future<DriverIcon?> vehicleIcon(VehicleKind kind) {
    final cached = _iconCache[kind];
    if (cached != null) return Future.value(cached);
    return _iconPending[kind] ??= () async {
      final art = _vehicleAssets[kind]!;
      try {
        // Width alone: the four assets have different aspect ratios, and
        // pinning both dimensions (as a square [ImageConfiguration.size] does)
        // squashes the tall bike and auto artwork.
        final descriptor = await BitmapDescriptor.asset(
          ImageConfiguration.empty,
          art.asset,
          width: art.width,
        );
        _iconCache[kind] = DriverIcon(descriptor, _iconHeadingOffset);
      } catch (e) {
        debugPrint(
          'Vehicle icon ${art.asset} failed to load: $e — using default',
        );
      }
      _iconPending.remove(kind);
      return _iconCache[kind];
    }();
  }

  /// The marker icon for the vehicle this driver actually drives.
  static Future<DriverIcon?> driverIcon() async =>
      vehicleIcon(await DriverVehicle.resolve());

  // ── Fast driver location ──────────────────────────────────

  /// Returns the driver's position as fast as possible.
  ///
  /// [onFix] is called immediately with the last known position (if any) so
  /// the UI can render right away, then again with the fresh GPS fix. A hard
  /// [timeLimit] keeps a cold GPS from stalling the screen indefinitely.
  static Future<void> resolveDriverPosition({
    required void Function(LatLng pos, bool isFresh) onFix,
    Duration timeLimit = const Duration(seconds: 8),
  }) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return;

      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
        if (perm == LocationPermission.denied) return;
      }
      if (perm == LocationPermission.deniedForever) return;

      // Instant, cached fix — renders the map without waiting for the GPS.
      try {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null) onFix(LatLng(last.latitude, last.longitude), false);
      } catch (e) {
        debugPrint('Last known position unavailable: $e');
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: timeLimit,
        ),
      );
      onFix(LatLng(pos.latitude, pos.longitude), true);
    } on TimeoutException {
      debugPrint('GPS fix timed out after ${timeLimit.inSeconds}s');
    } catch (e) {
      debugPrint('Driver location error: $e');
    }
  }

  // ── Ride point extraction ─────────────────────────────────

  /// Extracts [LatLng] from a ride's pickup/drop point data.
  /// Handles both `num` and `String` coordinate types.
  static LatLng? ridePointToLatLng(dynamic point) {
    if (point is! Map) return null;
    final location = point['location'];
    if (location is! Map) return null;
    final coords = location['coordinates'];
    if (coords is List && coords.length >= 2) {
      final rawLat = coords[1];
      final rawLng = coords[0];

      double? lat, lng;
      if (rawLat is num) lat = rawLat.toDouble();
      if (rawLng is num) lng = rawLng.toDouble();
      if (rawLat is String) lat = double.tryParse(rawLat);
      if (rawLng is String) lng = double.tryParse(rawLng);

      if (lat != null && lng != null) return LatLng(lat, lng);
    }
    return null;
  }

  // ── Polyline decoding ─────────────────────────────────────

  /// Decodes a Google-encoded polyline string into a list of [LatLng].
  static List<LatLng> decodePolyline(String encoded) {
    final List<LatLng> poly = [];
    int index = 0;
    final int len = encoded.length;
    int lat = 0, lng = 0;
    while (index < len) {
      int b, shift = 0, result = 0;
      do {
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      lat += ((result & 1) != 0 ? ~(result >> 1) : (result >> 1));
      shift = 0;
      result = 0;
      do {
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      lng += ((result & 1) != 0 ? ~(result >> 1) : (result >> 1));
      poly.add(LatLng(lat / 1e5, lng / 1e5));
    }
    return poly;
  }

  // ── Reverse geocoding ─────────────────────────────────────

  static final Map<String, String> _geocodeCache = {};

  /// Reverse geocodes [lat],[lng] to a human-readable address.
  /// Uses a simple in-memory cache to avoid redundant API calls.
  static Future<String> reverseGeocode(double lat, double lng) async {
    final key = '${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}';
    if (_geocodeCache.containsKey(key)) return _geocodeCache[key]!;
    if (!Env.hasGoogleMapsKey) {
      // No point spending a round trip Google will answer with REQUEST_DENIED.
      // Same outcome as a failed lookup: the caller renders the coordinates.
      _warnMissingKey('reverse geocoding');
      return key;
    }
    try {
      final url = Uri.parse(
        'https://maps.googleapis.com/maps/api/geocode/json'
        '?latlng=$lat,$lng&key=$_apiKey',
      );
      final res = await http.get(url).timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['status'] == 'OK') {
          final results = data['results'] as List;
          if (results.isNotEmpty) {
            final address =
                results.first['formatted_address']?.toString() ?? key;
            _geocodeCache[key] = address;
            return address;
          }
        }
      }
    } catch (_) {}
    return key;
  }

  /// Reverse geocodes from a [LatLng] object.
  static Future<String> reverseGeocodeLatLng(LatLng pos) =>
      reverseGeocode(pos.latitude, pos.longitude);

  // ── Directions API ────────────────────────────────────────

  static final Map<String, _CachedRoute> _routeCache = {};
  static final Map<String, Future<DirectionsResult?>> _routeInFlight = {};

  /// Routes are cached briefly so that screen transitions (and route-deviation
  /// re-routes fired on consecutive GPS pings) reuse one Directions call
  /// instead of issuing a fresh request each time. Shorter than the 20s
  /// periodic refresh, so scheduled refreshes always get live data.
  static const _routeCacheTtl = Duration(seconds: 12);

  /// Fetches route from [origin] to [destination] using Google Directions API.
  /// Returns decoded polyline points, distance text, and duration text.
  /// Returns null if the route fetch fails.
  ///
  /// Identical concurrent requests share a single in-flight call, and results
  /// are cached for [_routeCacheTtl]. Pass [forceRefresh] to bypass the cache.
  ///
  /// [waypoints] are stops to pass through on the way, visited in the order
  /// given — a multi-pickup trip's remaining pickups. The route then has one
  /// leg per stop; [DirectionsResult.distanceText] and
  /// [DirectionsResult.durationText] describe the first leg, to the next stop.
  static Future<DirectionsResult?> fetchRoute({
    required LatLng origin,
    required LatLng destination,
    List<LatLng> waypoints = const [],
    bool forceRefresh = false,
  }) {
    // ~11m precision: small GPS jitter reuses the same route.
    final key =
        '${origin.latitude.toStringAsFixed(4)},${origin.longitude.toStringAsFixed(4)}'
        '|${destination.latitude.toStringAsFixed(4)},${destination.longitude.toStringAsFixed(4)}'
        '${waypoints.map((p) => '|via ${p.latitude.toStringAsFixed(4)},${p.longitude.toStringAsFixed(4)}').join()}';

    if (!forceRefresh) {
      final cached = _routeCache[key];
      if (cached != null &&
          DateTime.now().difference(cached.fetchedAt) < _routeCacheTtl) {
        return Future.value(cached.result);
      }
      final pending = _routeInFlight[key];
      if (pending != null) return pending;
    }

    final future = _fetchRouteUncached(origin, destination, waypoints)
        .then((result) {
          if (result != null) {
            _routeCache[key] = _CachedRoute(result, DateTime.now());
          }
          _routeInFlight.remove(key);
          return result;
        })
        .catchError((Object e) {
          _routeInFlight.remove(key);
          debugPrint('Directions API error: $e');
          return null;
        });

    _routeInFlight[key] = future;
    return future;
  }

  static Future<DirectionsResult?> _fetchRouteUncached(
    LatLng origin,
    LatLng destination,
    List<LatLng> waypoints,
  ) async {
    if (!Env.hasGoogleMapsKey) {
      // Null is the same answer a failed Directions call gives, and callers
      // already fall back to a straight line between the two points.
      _warnMissingKey('route fetching');
      return null;
    }
    try {
      // Plain stops, not `via:` points: each one ends a leg, which is what
      // gives the distance and time to the next pickup rather than to the drop.
      final via = waypoints.isEmpty
          ? ''
          : '&waypoints=${Uri.encodeQueryComponent(waypoints.map((p) => '${p.latitude},${p.longitude}').join('|'))}';
      final url = Uri.parse(
        'https://maps.googleapis.com/maps/api/directions/json'
        '?origin=${origin.latitude},${origin.longitude}'
        '&destination=${destination.latitude},${destination.longitude}'
        '$via'
        '&mode=driving'
        '&key=$_apiKey',
      );
      final res = await http.get(url).timeout(const Duration(seconds: 12));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final routes = data['routes'] as List?;
        if (routes != null && routes.isNotEmpty) {
          final legs = routes[0]['legs'] as List;
          final leg = legs[0];
          var points = _stepPolylinePoints(routes[0]);
          if (points.length < 2) {
            points = decodePolyline(routes[0]['overview_polyline']['points']);
          }
          var totalMeters = 0;
          var totalSeconds = 0;
          for (final l in legs) {
            totalMeters += l['distance']['value'] as int? ?? 0;
            totalSeconds += l['duration']['value'] as int? ?? 0;
          }
          return DirectionsResult(
            points: points,
            distanceText: leg['distance']['text']?.toString() ?? '--',
            durationText: leg['duration']['text']?.toString() ?? '--',
            distanceMeters: leg['distance']['value'] as int? ?? 0,
            durationSeconds: leg['duration']['value'] as int? ?? 0,
            legCount: legs.length,
            totalDistanceMeters: totalMeters,
            totalDurationSeconds: totalSeconds,
          );
        }
      }
    } catch (e) {
      debugPrint('Directions API error: $e');
    }
    return null;
  }

  /// The route traced step by step, at full resolution.
  ///
  /// `overview_polyline` is a smoothed approximation: on a bend it takes the
  /// chord straight through whatever sits inside the curve, and the driver
  /// marker — which is snapped onto this line — cut through the buildings with
  /// it. The per-step polylines follow the actual carriageway.
  static List<LatLng> _stepPolylinePoints(dynamic route) {
    final points = <LatLng>[];
    final legs = route is Map ? route['legs'] : null;
    if (legs is! List) return points;
    for (final leg in legs) {
      final steps = leg is Map ? leg['steps'] : null;
      if (steps is! List) continue;
      for (final step in steps) {
        final polyline = step is Map ? step['polyline'] : null;
        final encoded = polyline is Map ? polyline['points'] : null;
        if (encoded is! String) continue;
        for (final p in decodePolyline(encoded)) {
          // Each step starts on the vertex the previous one ended on.
          if (points.isEmpty || points.last != p) points.add(p);
        }
      }
    }
    return points;
  }

  // ── Camera helpers ────────────────────────────────────────

  /// Computes the [LatLngBounds] that encompasses all [points].
  static LatLngBounds boundsFromPoints(List<LatLng> points) {
    double s = points.first.latitude, n = points.first.latitude;
    double w = points.first.longitude, e = points.first.longitude;
    for (final p in points) {
      if (p.latitude < s) s = p.latitude;
      if (p.latitude > n) n = p.latitude;
      if (p.longitude < w) w = p.longitude;
      if (p.longitude > e) e = p.longitude;
    }
    return LatLngBounds(southwest: LatLng(s, w), northeast: LatLng(n, e));
  }

  /// Fits camera to show all [points] with the given [padding].
  static Future<void> fitCameraToPoints(
    GoogleMapController controller,
    List<LatLng> points, {
    double padding = 80,
  }) async {
    if (points.isEmpty) return;
    await controller.animateCamera(
      CameraUpdate.newLatLngBounds(boundsFromPoints(points), padding),
    );
  }

  // ── Road snapping ─────────────────────────────────────────

  /// How far ahead along the route a heading is measured. A single overview
  /// polyline segment can be a couple of metres long, and taking the bearing
  /// off one of those makes the marker twitch; averaging over a short stretch
  /// of road ahead keeps it steady.
  static const double _headingLookaheadMeters = 25;

  /// How far behind the last match a fix may still snap. GPS jitters backwards
  /// as well as forwards, but progress along a route otherwise only advances.
  static const double _snapLookbackMeters = 40;

  /// How far ahead of the last match the scan reaches. Unbounded, a fix could
  /// match a later stretch of the route that happens to pass close by — the
  /// far carriageway after a U-turn, say — and put the marker on the wrong
  /// side of the road, facing backwards.
  static const double _snapLookaheadMeters = 600;

  /// The point on [routePoints] closest to [point], with the direction of the
  /// road there.
  ///
  /// Returns null for an empty route. [searchFrom] limits the scan to the road
  /// ahead — progress along a route is monotonic — with a short look-back so a
  /// fix landing just behind the last match still snaps instead of jumping
  /// forward.
  static RouteSnap? snapToRoute(
    LatLng point,
    List<LatLng> routePoints, {
    int searchFrom = 0,
  }) {
    if (routePoints.isEmpty) return null;
    if (routePoints.length == 1) {
      // A zero-length route: the driver is already where it leads. The one
      // point Google returned is still the road there.
      return RouteSnap(
        position: routePoints.first,
        bearing: null,
        index: 0,
        distanceFromRoute: _haversineDistance(point, routePoints.first),
      );
    }

    final lastSegment = routePoints.length - 2;
    final from = searchFrom.clamp(0, lastSegment);
    var start = from;
    for (var back = 0.0; start > 0 && back < _snapLookbackMeters; start--) {
      back += _haversineDistance(routePoints[start - 1], routePoints[start]);
    }

    double bestDistance = double.infinity;
    int bestIndex = start;
    LatLng bestPoint = routePoints[start];

    var ahead = 0.0;
    for (
      int i = start;
      i <= lastSegment && ahead <= _snapLookaheadMeters;
      i++
    ) {
      final candidate = _projectOntoSegment(
        point,
        routePoints[i],
        routePoints[i + 1],
      );
      final distance = _haversineDistance(point, candidate);
      if (distance < bestDistance) {
        bestDistance = distance;
        bestIndex = i;
        bestPoint = candidate;
      }
      if (i >= from) {
        ahead += _haversineDistance(routePoints[i], routePoints[i + 1]);
      }
    }

    return RouteSnap(
      position: bestPoint,
      bearing: _headingAlongRoute(routePoints, bestIndex, bestPoint),
      index: bestIndex,
      distanceFromRoute: bestDistance,
    );
  }

  /// Compass bearing in degrees (0 = north, clockwise) from [a] to [b].
  static double bearingBetween(LatLng a, LatLng b) {
    final dLng = _toRad(b.longitude - a.longitude);
    final lat1 = _toRad(a.latitude);
    final lat2 = _toRad(b.latitude);
    final y = math.sin(dLng) * math.cos(lat2);
    final x =
        math.cos(lat1) * math.sin(lat2) -
        math.sin(lat1) * math.cos(lat2) * math.cos(dLng);
    return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
  }

  /// Great-circle distance in meters between two points.
  static double distanceBetween(LatLng a, LatLng b) => _haversineDistance(a, b);

  /// Direction of travel at [from], looking [_headingLookaheadMeters] further
  /// along the route from segment [index].
  ///
  /// Null when the route has no length to take a direction from.
  static double? _headingAlongRoute(
    List<LatLng> routePoints,
    int index,
    LatLng from,
  ) {
    LatLng ahead = routePoints[index + 1];
    double travelled = _haversineDistance(from, ahead);
    int i = index + 1;
    while (travelled < _headingLookaheadMeters && i < routePoints.length - 1) {
      travelled += _haversineDistance(routePoints[i], routePoints[i + 1]);
      ahead = routePoints[i + 1];
      i++;
    }
    if (_haversineDistance(from, ahead) >= 0.5) {
      return bearingBetween(from, ahead);
    }
    // Sitting on the route's last vertex — nothing ahead to aim at, so take
    // the heading of the last real segment that led here.
    for (var j = index; j >= 0; j--) {
      if (_haversineDistance(routePoints[j], routePoints[j + 1]) >= 0.5) {
        return bearingBetween(routePoints[j], routePoints[j + 1]);
      }
    }
    return null;
  }

  /// Projects [p] onto the segment [a]→[b] and returns the closest point on it.
  ///
  /// Works in a local metre-ish plane centred on [a]: across one polyline
  /// segment the curvature of the Earth is irrelevant, and flat-plane maths is
  /// both accurate enough and far cheaper than a spherical projection — this
  /// runs over every segment of the route on each GPS fix.
  static LatLng _projectOntoSegment(LatLng p, LatLng a, LatLng b) {
    final lngScale = math.cos(_toRad(a.latitude));
    final abX = (b.longitude - a.longitude) * lngScale;
    final abY = b.latitude - a.latitude;
    final lengthSq = abX * abX + abY * abY;
    if (lengthSq == 0) return a;

    final apX = (p.longitude - a.longitude) * lngScale;
    final apY = p.latitude - a.latitude;
    final t = ((apX * abX + apY * abY) / lengthSq).clamp(0.0, 1.0);

    return LatLng(
      a.latitude + (b.latitude - a.latitude) * t,
      a.longitude + (b.longitude - a.longitude) * t,
    );
  }

  /// Split a route into travelled / remaining at a known [index].
  /// Returns (travelled, remaining)
  static (List<LatLng>, List<LatLng>) splitRouteAtIndex(
    LatLng driverPos,
    List<LatLng> routePoints,
    int index,
  ) {
    if (routePoints.length < 2) return (routePoints, <LatLng>[]);
    final idx = index.clamp(0, routePoints.length - 1);
    final travelled = routePoints.sublist(0, idx + 1);
    final remaining = <LatLng>[driverPos, ...routePoints.sublist(idx)];
    return (travelled, remaining);
  }

  /// Haversine distance in meters between two [LatLng] points.
  static double _haversineDistance(LatLng a, LatLng b) {
    const R = 6371000.0; // Earth radius in meters
    final dLat = _toRad(b.latitude - a.latitude);
    final dLng = _toRad(b.longitude - a.longitude);
    final sinDLat = math.sin(dLat / 2);
    final sinDLng = math.sin(dLng / 2);
    final h =
        sinDLat * sinDLat +
        math.cos(_toRad(a.latitude)) *
            math.cos(_toRad(b.latitude)) *
            sinDLng *
            sinDLng;
    return 2 * R * math.asin(math.sqrt(h));
  }

  static double _toRad(double deg) => deg * math.pi / 180;
}

/// The result of projecting a raw GPS fix onto a route.
class RouteSnap {
  /// The point on the route closest to the raw fix.
  final LatLng position;

  /// Compass bearing of the road at [position] — null on a zero-length route.
  final double? bearing;

  /// Index of the route vertex the matched segment starts at.
  final int index;

  /// How far the raw fix was from the route, in meters.
  final double distanceFromRoute;

  const RouteSnap({
    required this.position,
    required this.bearing,
    required this.index,
    required this.distanceFromRoute,
  });
}

/// Where the driver marker should be drawn and which way it should face.
class DriverFix {
  final LatLng position;

  /// Compass bearing the vehicle is travelling in, 0 = north.
  final double bearing;

  /// Index of the route vertex the driver has reached.
  final int routeIndex;

  /// How far the raw GPS fix was from the route — [double.infinity] when there
  /// is no route to compare against.
  final double distanceFromRoute;

  /// Whether [position] is on the road — pulled onto the route, or held at
  /// the last point it was on while a stray fix is waited out — rather than
  /// the raw GPS fix.
  final bool snapped;

  /// Route vertices between the marker's previous on-road position and
  /// [position], in travel order. Animating through them keeps the marker on
  /// the road round a corner instead of cutting straight across it.
  final List<LatLng> via;

  const DriverFix({
    required this.position,
    required this.bearing,
    required this.routeIndex,
    required this.distanceFromRoute,
    required this.snapped,
    this.via = const [],
  });

  /// The raw fix is too far from the route to be GPS drift — the driver has
  /// left it, and it needs re-routing from where they are now.
  bool get offRoute => distanceFromRoute > DriverTracker.snapRadiusMeters;
}

/// Keeps the driver marker on the road and pointing the way it is travelling.
///
/// Raw GPS wanders off the carriageway — near tall buildings it can land tens
/// of metres inside one — so the marker is drawn at the closest point on the
/// route the driver is following, and faces along that stretch of road rather
/// than in whatever direction the artwork happens to be drawn.
class DriverTracker {
  /// A fix further than this from the route is a real detour rather than GPS
  /// drift, and callers should re-route (see [DriverFix.offRoute]).
  static const double snapRadiusMeters = 60;

  /// A fix has to move at least this far before it says anything about which
  /// way the vehicle is pointing — below it, the "movement" is just jitter.
  static const double _minHeadingMoveMeters = 5;

  /// Consecutive off-route fixes the marker waits out on the road before it
  /// believes them. A single stray fix — multipath off a tall building can
  /// throw one well inside it — must not drag the vehicle off the carriageway.
  /// A real detour keeps producing them, and by then the re-route it
  /// triggered has usually drawn the road the driver is actually on.
  static const int _maxHeldFixes = 2;

  LatLng? _lastRaw;
  double _bearing = 0;
  int _routeIndex = 0;

  /// Where the marker was last put on the road, and which segment of the
  /// current route that was on (null once the route has been replaced).
  LatLng? _lastOnRoad;
  int? _lastOnRoadIndex;
  int _heldFixes = 0;

  /// The heading the marker is currently facing.
  double get bearing => _bearing;

  /// How far along the route the driver has progressed.
  int get routeIndex => _routeIndex;

  /// Call when a new route replaces the old one — progress restarts at its
  /// head. The last on-road position is kept: it is still a point on a road,
  /// but its segment index belonged to the old route.
  void resetProgress() {
    _routeIndex = 0;
    _lastOnRoadIndex = null;
  }

  /// Places [raw] against [routePoints].
  ///
  /// [routePoints] must follow real roads — pass an empty list for a
  /// straight-line fallback, or the marker gets snapped through whatever the
  /// line crosses. [gpsHeading] is the device's own heading, used only when
  /// the road can't say; pass null when the vehicle is too slow for it to mean
  /// anything.
  DriverFix update(LatLng raw, List<LatLng> routePoints, {double? gpsHeading}) {
    final previous = _lastRaw;
    _lastRaw = raw;

    final snap = MapUtils.snapToRoute(
      raw,
      routePoints,
      searchFrom: _routeIndex,
    );
    final distanceFromRoute = snap?.distanceFromRoute ?? double.infinity;

    if (snap != null && snap.distanceFromRoute <= snapRadiusMeters) {
      final from = _lastOnRoadIndex;
      final via = from != null && snap.index > from
          ? routePoints.sublist(from + 1, snap.index + 1)
          : const <LatLng>[];
      _routeIndex = snap.index;
      _lastOnRoad = snap.position;
      _lastOnRoadIndex = snap.index;
      _heldFixes = 0;
      final roadBearing = snap.bearing;
      if (roadBearing != null) {
        _bearing = roadBearing;
      } else {
        _turnTowardsMovement(previous, raw, gpsHeading);
      }
      return DriverFix(
        position: snap.position,
        bearing: _bearing,
        routeIndex: _routeIndex,
        distanceFromRoute: distanceFromRoute,
        snapped: true,
        via: via,
      );
    }

    // Off the route. Hold the vehicle where it last was on the road for a fix
    // or two, in case this is a stray fix rather than a detour.
    final held = _lastOnRoad;
    if (held != null && _heldFixes < _maxHeldFixes) {
      _heldFixes++;
      return DriverFix(
        position: held,
        bearing: _bearing,
        routeIndex: _routeIndex,
        distanceFromRoute: distanceFromRoute,
        snapped: true,
      );
    }

    // Still off route, or no route yet: trust the GPS for position.
    _lastOnRoad = null;
    _lastOnRoadIndex = null;
    _turnTowardsMovement(previous, raw, gpsHeading);
    return DriverFix(
      position: raw,
      bearing: _bearing,
      routeIndex: _routeIndex,
      distanceFromRoute: distanceFromRoute,
      snapped: false,
    );
  }

  /// Takes the heading from the device, falling back to the way we actually
  /// moved; leaves it alone when neither says anything.
  void _turnTowardsMovement(LatLng? previous, LatLng raw, double? gpsHeading) {
    if (gpsHeading != null && gpsHeading >= 0) {
      _bearing = gpsHeading % 360;
    } else if (previous != null &&
        MapUtils.distanceBetween(previous, raw) >= _minHeadingMoveMeters) {
      _bearing = MapUtils.bearingBetween(previous, raw);
    }
  }
}

/// A [DirectionsResult] with the time it was fetched, for TTL expiry.
class _CachedRoute {
  final DirectionsResult result;
  final DateTime fetchedAt;

  const _CachedRoute(this.result, this.fetchedAt);
}

/// Result from a Google Directions API call.
///
/// The distance and duration fields describe the first leg — to the first
/// waypoint when there are any, otherwise the whole route. The `total` ones
/// cover every leg.
class DirectionsResult {
  final List<LatLng> points;
  final String distanceText;
  final String durationText;
  final int distanceMeters;
  final int durationSeconds;

  /// One more than the number of waypoints routed through.
  final int legCount;
  final int totalDistanceMeters;
  final int totalDurationSeconds;

  const DirectionsResult({
    required this.points,
    required this.distanceText,
    required this.durationText,
    required this.distanceMeters,
    required this.durationSeconds,
    this.legCount = 1,
    this.totalDistanceMeters = 0,
    this.totalDurationSeconds = 0,
  });

  /// "15.8 km" for the whole route. A one-leg route reports Google's own text,
  /// so it reads exactly as [distanceText] does.
  String get totalDistanceText {
    if (legCount <= 1) return distanceText;
    if (totalDistanceMeters < 1000) return '$totalDistanceMeters m';
    return '${(totalDistanceMeters / 1000).toStringAsFixed(1)} km';
  }

  /// "37 mins" / "1 hour 12 mins" for the whole route, in Google's wording.
  String get totalDurationText {
    if (legCount <= 1) return durationText;
    final minutes = (totalDurationSeconds / 60).round();
    if (minutes < 60) return minutes == 1 ? '1 min' : '$minutes mins';
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    final hourText = hours == 1 ? '1 hour' : '$hours hours';
    if (rest == 0) return hourText;
    return '$hourText ${rest == 1 ? '1 min' : '$rest mins'}';
  }
}

/// Helper to animate a marker smoothly between positions.
/// google_maps_flutter doesn't support native marker animation,
/// so we interpolate — along the road when [updateTarget] is given the
/// corners in between, rather than in a straight line across them.
class MarkerAnimator {
  LatLng _current;
  double _currentBearing;
  LatLng? _target;
  double? _targetBearing;
  Timer? _timer;

  /// The polyline the running animation follows, the distance from its start
  /// to each point, and how far along it the marker has got — in metres.
  List<LatLng> _path = const [];
  List<double> _pathOffsets = const [];
  double _progress = 0;

  final void Function(LatLng pos, double bearing) onUpdate;
  final int steps;
  final Duration duration;

  MarkerAnimator({
    required LatLng initialPosition,
    required this.onUpdate,
    double initialBearing = 0,
    this.steps = 12,
    this.duration = const Duration(milliseconds: 900),
  }) : _current = initialPosition,
       _currentBearing = initialBearing;

  LatLng get current => _current;

  double get bearing => _currentBearing;

  /// Glides the marker to [newTarget], passing through [via] on the way.
  ///
  /// [via] is the road between here and there (see [DriverFix.via]); without
  /// it the marker moves in a straight line.
  void updateTarget(
    LatLng newTarget, {
    double? bearing,
    List<LatLng> via = const [],
  }) {
    final newBearing = bearing ?? _targetBearing ?? _currentBearing;
    final samePosition =
        _target != null &&
        (newTarget.latitude - _target!.latitude).abs() < 0.00001 &&
        (newTarget.longitude - _target!.longitude).abs() < 0.00001;
    // A turn on the spot still has to animate, so the bearing gets a say in
    // whether this is a no-op.
    final turn = _shortestTurn(_currentBearing, newBearing);
    if (samePosition && turn.abs() < 1) return;

    // A fix that lands mid-glide carries on round whatever corners the
    // running animation hadn't reached yet, rather than cutting across them.
    final path = <LatLng>[_current];
    if (_timer?.isActive ?? false) {
      for (var i = 0; i < _path.length; i++) {
        if (_pathOffsets[i] > _progress) path.add(_path[i]);
      }
    }
    path
      ..addAll(via)
      ..add(newTarget);
    final offsets = <double>[0];
    for (var i = 1; i < path.length; i++) {
      offsets.add(
        offsets.last + MapUtils.distanceBetween(path[i - 1], path[i]),
      );
    }

    _target = newTarget;
    _targetBearing = newBearing;
    _path = path;
    _pathOffsets = offsets;
    _progress = 0;
    _timer?.cancel();
    final startBearing = _currentBearing;
    int step = 0;
    final stepDuration = Duration(
      milliseconds: (duration.inMilliseconds / steps).round().clamp(16, 200),
    );
    _timer = Timer.periodic(stepDuration, (t) {
      step++;
      if (step >= steps) {
        t.cancel();
        _progress = offsets.last;
        _current = newTarget;
        _currentBearing = newBearing % 360;
      } else {
        // easeOut
        final eased = 1 - math.pow(1 - step / steps, 2).toDouble();
        _progress = offsets.last * eased;
        _current = _pointAlongPath(_progress);
        _currentBearing = (startBearing + turn * eased) % 360;
      }
      onUpdate(_current, _currentBearing);
    });
  }

  /// The point [distance] metres along [_path].
  LatLng _pointAlongPath(double distance) {
    for (var i = 1; i < _path.length; i++) {
      if (distance > _pathOffsets[i] && i < _path.length - 1) continue;
      final a = _path[i - 1];
      final b = _path[i];
      final span = _pathOffsets[i] - _pathOffsets[i - 1];
      final t = span <= 0
          ? 1.0
          : ((distance - _pathOffsets[i - 1]) / span).clamp(0.0, 1.0);
      return LatLng(
        a.latitude + (b.latitude - a.latitude) * t,
        a.longitude + (b.longitude - a.longitude) * t,
      );
    }
    return _path.last;
  }

  /// Signed degrees to turn from [from] to [to], taking the short way round —
  /// without it, a heading crossing north spins the marker most of a circle.
  static double _shortestTurn(double from, double to) =>
      (to - from + 540) % 360 - 180;

  void dispose() {
    _timer?.cancel();
  }
}
