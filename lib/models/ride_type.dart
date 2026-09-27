import 'package:flutter/material.dart';

import '../constants/app_colors.dart';

/// The kinds of trip `/api/drivers/available-ride` offers a driver.
///
/// The backend sends this as `category` (`CITY`, `INTERCITY`, `PARCEL`).
/// Every other field on an offer — fare, distance, addresses, duration — looks
/// identical across the three, so this is the only thing that tells the driver
/// whether they are picking up a person or a package, and whether they are
/// about to leave the city for the rest of the day.
enum RideCategory {
  /// A normal passenger trip inside the city.
  city,

  /// A passenger trip to another city, one way or return.
  intercity,

  /// A package delivery — no passenger, but a receiver waiting at the drop.
  parcel,

  /// A category this build does not know yet. Shown verbatim rather than
  /// guessed at, so a new backend category never reads as a city ride.
  other,
}

/// What a ride offer is, in the words the driver needs before accepting it.
///
/// Built from the raw `available-ride` map so the dashboard dialog, the ride
/// request screen and the API layer all describe the same offer the same way.
class RideTypeInfo {
  final RideCategory category;

  /// The `category` string exactly as the backend sent it — kept for logging
  /// and for the [RideCategory.other] label.
  final String rawCategory;

  /// "City Ride" / "Intercity Ride" / "Parcel Delivery".
  final String label;

  /// The one-word form used on badges: "City" / "Intercity" / "Parcel".
  final String shortLabel;

  final IconData icon;
  final Color color;

  /// "One Way" / "Round Trip" — null when the offer doesn't say.
  final String? tripTypeLabel;

  /// True when the backend asked for a return leg. Worth its own flag: it is
  /// the difference between an afternoon and two days.
  final bool isRoundTrip;

  /// "Standard", "Premium", … — null when the offer doesn't say.
  final String? serviceTypeLabel;

  /// Only set for [RideCategory.parcel]. A city ride still carries a
  /// `parcelDetails` node full of defaults, so this is gated on the category
  /// rather than on the node being present.
  final ParcelInfo? parcel;

  const RideTypeInfo({
    required this.category,
    required this.rawCategory,
    required this.label,
    required this.shortLabel,
    required this.icon,
    required this.color,
    required this.tripTypeLabel,
    required this.isRoundTrip,
    required this.serviceTypeLabel,
    required this.parcel,
  });

  factory RideTypeInfo.fromRide(Map<String, dynamic>? ride) {
    final rawCategory = ride?['category']?.toString().trim() ?? '';
    final category = categoryOf(ride);
    final isRoundTrip = (ride?['tripType']?.toString().toUpperCase() ?? '')
        .contains('ROUND');

    return RideTypeInfo(
      category: category,
      rawCategory: rawCategory,
      label: _labelFor(category, rawCategory),
      shortLabel: _shortLabelFor(category, rawCategory),
      icon: _iconFor(category),
      color: _colorFor(category),
      tripTypeLabel: titleCase(ride?['tripType']),
      isRoundTrip: isRoundTrip,
      serviceTypeLabel: titleCase(ride?['serviceType']),
      parcel: category == RideCategory.parcel
          ? ParcelInfo.fromRide(ride)
          : null,
    );
  }

  bool get isParcel => category == RideCategory.parcel;
  bool get isIntercity => category == RideCategory.intercity;

  /// The dialog / card heading: "New Parcel Delivery", "New Intercity Ride".
  String get requestHeadline => 'New $label';

  /// One line under the heading saying what the driver is being asked to do.
  String get requestSubtitle {
    switch (category) {
      case RideCategory.parcel:
        return 'Collect the package and hand it to the receiver';
      case RideCategory.intercity:
        return isRoundTrip
            ? 'Out-of-city trip with a return leg'
            : 'One way trip to another city';
      case RideCategory.city:
        return 'Passenger trip within the city';
      case RideCategory.other:
        return 'Review the trip before you accept';
    }
  }

  /// Short qualifiers shown next to the type badge — trip direction for an
  /// intercity run, contents and handling for a parcel.
  List<String> get badgeTags {
    final tags = <String>[];
    if (category == RideCategory.intercity && tripTypeLabel != null) {
      tags.add(tripTypeLabel!);
    }
    final parcelInfo = parcel;
    if (parcelInfo != null) {
      final typeLabel = parcelInfo.typeLabel;
      if (typeLabel != null) tags.add(typeLabel);
      final weight = parcelInfo.weightLabel;
      if (weight != null) tags.add(weight);
      if (parcelInfo.isFragile) tags.add('Fragile');
    }
    return tags;
  }

  /// The badge as one string, for surfaces that can't lay out chips (a log
  /// line, a notification): "Parcel Delivery · 10 kg · Fragile".
  String get badgeText => [label, ...badgeTags].join(' · ');

  /// Resolves the category of a raw `available-ride` map.
  ///
  /// Exposed on its own so non-UI callers — the API layer's normalisation, a
  /// debug line — can ask the question without building the whole description.
  static RideCategory categoryOf(Map<String, dynamic>? ride) {
    final value = ride?['category']?.toString().trim().toUpperCase() ?? '';

    // INTERCITY is tested before CITY: it contains it.
    if (value.contains('PARCEL') ||
        value.contains('COURIER') ||
        value.contains('DELIVERY')) {
      return RideCategory.parcel;
    }
    if (value.contains('INTERCITY') ||
        value.contains('INTER_CITY') ||
        value.contains('OUTSTATION')) {
      return RideCategory.intercity;
    }
    if (value.contains('CITY') ||
        value.contains('LOCAL') ||
        value.contains('NORMAL') ||
        value.contains('RIDE')) {
      return RideCategory.city;
    }
    if (value.isNotEmpty) return RideCategory.other;

    // No category at all — an older backend build. The geo-fence flag is the
    // only other honest signal; a `parcelDetails` node is not one, because a
    // city ride carries that too, filled with defaults.
    final geoFenced = ride?['isGeoFenceIntercity'];
    if (geoFenced == true || geoFenced?.toString().toLowerCase() == 'true') {
      return RideCategory.intercity;
    }
    return RideCategory.city;
  }

  static String _labelFor(RideCategory category, String raw) {
    switch (category) {
      case RideCategory.city:
        return 'City Ride';
      case RideCategory.intercity:
        return 'Intercity Ride';
      case RideCategory.parcel:
        return 'Parcel Delivery';
      case RideCategory.other:
        return titleCase(raw) ?? 'Ride Request';
    }
  }

  static String _shortLabelFor(RideCategory category, String raw) {
    switch (category) {
      case RideCategory.city:
        return 'City';
      case RideCategory.intercity:
        return 'Intercity';
      case RideCategory.parcel:
        return 'Parcel';
      case RideCategory.other:
        return titleCase(raw) ?? 'Ride';
    }
  }

  static IconData _iconFor(RideCategory category) {
    switch (category) {
      case RideCategory.city:
        return Icons.local_taxi_rounded;
      case RideCategory.intercity:
        return Icons.alt_route_rounded;
      case RideCategory.parcel:
        return Icons.inventory_2_rounded;
      case RideCategory.other:
        return Icons.directions_car_rounded;
    }
  }

  static Color _colorFor(RideCategory category) {
    switch (category) {
      case RideCategory.city:
        return AppColors.primaryDark;
      case RideCategory.intercity:
        return const Color(0xFF2F6FEB);
      case RideCategory.parcel:
        return const Color(0xFF8B5CF6);
      case RideCategory.other:
        return AppColors.navyLight;
    }
  }

  /// `ONE_WAY` → `One Way`, `PACKAGE` → `Package`. Null for an empty value.
  static String? titleCase(Object? value) {
    final raw = value?.toString().trim();
    if (raw == null || raw.isEmpty || raw.toLowerCase() == 'null') return null;
    return raw
        .replaceAll(RegExp(r'[_\-]+'), ' ')
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .map((word) => word[0].toUpperCase() + word.substring(1).toLowerCase())
        .join(' ');
  }
}

/// The package half of a `PARCEL` offer.
///
/// Everything here changes how the driver handles the trip: a fragile 10 kg box
/// is a different job from an envelope, and the receiver is who they hand it to
/// at the drop — there is no passenger riding along to ask.
class ParcelInfo {
  /// "Package", "Documents", "Other" — from `parcelDetails.parcelType`.
  final String? typeLabel;
  final double? weightKg;
  final bool isFragile;
  final String? receiverName;
  final String? receiverPhone;
  final String? pickupInstructions;
  final String? deliveryInstructions;

  const ParcelInfo({
    required this.typeLabel,
    required this.weightKg,
    required this.isFragile,
    required this.receiverName,
    required this.receiverPhone,
    required this.pickupInstructions,
    required this.deliveryInstructions,
  });

  static ParcelInfo? fromRide(Map<String, dynamic>? ride) {
    final details = ride?['parcelDetails'];
    if (details is! Map) return null;

    final fragile = details['isFragile'];
    return ParcelInfo(
      typeLabel: RideTypeInfo.titleCase(details['parcelType']),
      weightKg: _asDouble(details['weightKg']),
      isFragile: fragile == true || fragile?.toString().toLowerCase() == 'true',
      receiverName: _text(details['receiverName']),
      receiverPhone: _text(details['receiverPhone']),
      pickupInstructions: _text(details['pickupInstructions']),
      deliveryInstructions: _text(details['deliveryInstructions']),
    );
  }

  /// "10 kg" / "1.5 kg" — null when the offer doesn't say.
  String? get weightLabel {
    final weight = weightKg;
    if (weight == null || weight <= 0) return null;
    final value = weight == weight.roundToDouble()
        ? weight.toInt().toString()
        : weight.toStringAsFixed(1);
    return '$value kg';
  }

  /// "Vikram Reddy · 9000001002", or whichever half the offer carries.
  String? get receiverLine {
    final parts = [receiverName, receiverPhone].whereType<String>().toList();
    return parts.isEmpty ? null : parts.join(' · ');
  }

  bool get hasInstructions =>
      pickupInstructions != null || deliveryInstructions != null;

  static String? _text(Object? value) {
    final raw = value?.toString().trim();
    if (raw == null || raw.isEmpty || raw.toLowerCase() == 'null') return null;
    return raw;
  }

  static double? _asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }
}
