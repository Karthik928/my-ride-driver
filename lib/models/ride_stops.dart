import 'ride_type.dart';

/// One place a ride stops at — a pickup or a drop.
///
/// Mirrored by `RideOffer.Stop` in the native service
/// (android/.../native/RideOffer.kt), which draws the ride notification without
/// a Flutter engine. The two must parse alike; both follow the rules spelled
/// out on [RideStop.fromJson], and test/fixtures/available_ride_multi_pickup.json
/// is the reference ride for both.
class RideStop {
  final double lat;
  final double lng;

  /// As the backend sent it. Empty when the point carries none.
  final String address;
  final String name;
  final String label;

  const RideStop({
    required this.lat,
    required this.lng,
    this.address = '',
    this.name = '',
    this.label = '',
  });

  /// Reads one stop, or returns null when it has no usable coordinates.
  ///
  /// Three shapes arrive:
  ///  - `{coordinates: [lng, lat], address}` — a `pickupPoints` entry;
  ///  - `{location: {coordinates: [lng, lat]}, address}` — the `pickup` and
  ///    `drop` nodes;
  ///  - `{lat, lng, address}` — points written by other booking flows.
  ///
  /// `coordinates` is GeoJSON, so longitude comes first. Read the other way
  /// round a Hyderabad stop still parses — as a point in the Arabian Sea —
  /// which is why the order is fixed here once rather than at each caller.
  static RideStop? fromJson(Object? raw) {
    if (raw is! Map) return null;

    final direct = raw['coordinates'];
    final location = raw['location'];
    final coordinates = direct is List
        ? direct
        : (location is Map ? location['coordinates'] : null);

    final point =
        (coordinates is List && coordinates.length >= 2
            ? _point(lat: coordinates[1], lng: coordinates[0])
            : null) ??
        _point(lat: raw['lat'], lng: raw['lng']);
    if (point == null) return null;

    return RideStop(
      lat: point.lat,
      lng: point.lng,
      address: _text(raw['address']),
      name: _text(raw['name']),
      label: _text(raw['label']),
    );
  }

  /// What to print for this stop: the address, else whatever else names it,
  /// else the coordinates — never an empty line.
  String get displayAddress {
    for (final text in [address, name, label]) {
      if (text.isNotEmpty) return text;
    }
    return '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}';
  }

  static ({double lat, double lng})? _point({
    required Object? lat,
    required Object? lng,
  }) {
    final latValue = _asDouble(lat);
    final lngValue = _asDouble(lng);
    if (latValue == null || lngValue == null) return null;
    if (!latValue.isFinite || !lngValue.isFinite) return null;
    if (latValue.abs() > 90 || lngValue.abs() > 180) return null;
    // 0,0 is where an unset point lands, not a place anyone is collected from.
    if (latValue == 0 && lngValue == 0) return null;
    return (lat: latValue, lng: lngValue);
  }

  static double? _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  static String _text(Object? value) {
    final raw = value?.toString().trim() ?? '';
    return raw.toLowerCase() == 'null' ? '' : raw;
  }
}

/// A ride's stops, in the order the driver visits them: every pickup, then
/// the drop.
///
/// Built from the raw ride map, like [RideTypeInfo], so the ride request
/// popup, the trip screens and the ride history all read one ride the same
/// way.
class RideStops {
  /// From `pickupPoints`, falling back to the single `pickup` node.
  final List<RideStop> pickups;

  /// From `dropPoints`, falling back to the single `drop` node.
  final List<RideStop> drops;

  const RideStops({required this.pickups, required this.drops});

  /// Only a CITY ride reads the point lists. The customer app offers a second
  /// pickup nowhere else, so a parcel or intercity ride that ever arrived with
  /// extra points is still driven as it is today — pickup, then drop — rather
  /// than being half supported.
  factory RideStops.fromRide(Map<String, dynamic>? ride) {
    final listsApply = RideTypeInfo.categoryOf(ride) == RideCategory.city;
    return RideStops(
      pickups: _stops(
        listsApply ? (ride?['pickupPoints']) : null,
        ride?['pickup'],
      ),
      drops: _stops(listsApply ? (ride?['dropPoints']) : null, ride?['drop']),
    );
  }

  /// True when the driver collects from more than one place.
  bool get hasMultiplePickups => pickups.length > 1;

  /// The pickup to drive to once [collected] pickups are on board, or null
  /// once every one is — the drop is next.
  RideStop? nextPickup(int collected) =>
      collected >= 0 && collected < pickups.length ? pickups[collected] : null;

  static List<RideStop> _stops(Object? listed, Object? single) {
    if (listed is List) {
      final parsed = listed
          .map(RideStop.fromJson)
          .whereType<RideStop>()
          .toList(growable: false);
      if (parsed.isNotEmpty) return parsed;
    }
    final fallback = RideStop.fromJson(single);
    return fallback == null ? const [] : [fallback];
  }
}
