import 'package:flutter/material.dart';

import '../constants/app_colors.dart';

/// Dot colour for every pickup after the first.
///
/// Pickup 1 keeps the green and the drop the red every ride already uses, so a
/// second pickup reads as a different stop at a glance — in the lists and on
/// the map, where its pin uses [extraPickupHue].
const Color extraPickupColor = AppColors.primaryDark;

/// Marker hue matching [extraPickupColor], for
/// `BitmapDescriptor.defaultMarkerWithHue`.
const double extraPickupHue = 42;

/// "2 PICKUPS" — says a ride collects from more than one place, in the ride
/// request's header where the driver reads before accepting.
///
/// Drawn for a dark header, beside [RideTypeBadge], and in the brand gold so it
/// is not mistaken for one of that badge's neutral qualifier chips.
class MultiPickupTag extends StatelessWidget {
  final int count;

  const MultiPickupTag({super.key, required this.count});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.primary,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.add_location_alt_rounded,
            size: 16,
            color: AppColors.onPrimary,
          ),
          const SizedBox(width: 6),
          Text(
            '$count PICKUPS',
            style: const TextStyle(
              color: AppColors.onPrimary,
              fontSize: 11.5,
              fontWeight: FontWeight.w900,
              letterSpacing: .6,
            ),
          ),
        ],
      ),
    );
  }
}
