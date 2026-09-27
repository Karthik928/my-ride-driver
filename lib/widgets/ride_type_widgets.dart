import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../models/ride_type.dart';

/// The pill that names an offer: an icon, the type, and its qualifiers.
///
/// Drawn the same way wherever an offer is shown, so "Parcel" always looks like
/// "Parcel" — on the dashboard dialog, on the ride request screen and on the
/// trip in progress.
class RideTypeBadge extends StatelessWidget {
  final RideTypeInfo type;

  /// True on a dark header, where the type colour has no contrast and the pill
  /// is drawn in white instead.
  final bool onDark;

  /// Drops the qualifier chips (trip direction, weight, fragile) and shows the
  /// type alone — for rows that are already tight.
  final bool compact;

  /// How the pills line up when they wrap — centred under a centred heading,
  /// start-aligned in a left-aligned header.
  final WrapAlignment alignment;

  const RideTypeBadge({
    super.key,
    required this.type,
    this.onDark = false,
    this.compact = false,
    this.alignment = WrapAlignment.start,
  });

  @override
  Widget build(BuildContext context) {
    final foreground = onDark ? AppColors.white : type.color;
    final background = onDark
        ? Colors.white.withValues(alpha: .18)
        : type.color.withValues(alpha: .10);
    final border = onDark
        ? Colors.white.withValues(alpha: .35)
        : type.color.withValues(alpha: .30);
    final tags = compact ? const <String>[] : type.badgeTags;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: alignment,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(type.icon, size: 16, color: foreground),
              const SizedBox(width: 6),
              Text(
                type.label.toUpperCase(),
                style: TextStyle(
                  color: foreground,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: .6,
                ),
              ),
            ],
          ),
        ),
        for (final tag in tags)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: onDark
                  ? Colors.white.withValues(alpha: .12)
                  : AppColors.grey,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: onDark
                    ? Colors.white.withValues(alpha: .25)
                    : AppColors.line,
              ),
            ),
            child: Text(
              tag,
              style: TextStyle(
                color: onDark ? Colors.white : AppColors.ink,
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
      ],
    );
  }
}

/// The package facts a driver needs before accepting a `PARCEL` offer: who
/// receives it, what it weighs, and anything the sender asked for.
///
/// Renders nothing for a passenger trip — a city ride carries a `parcelDetails`
/// node too, so the caller passes the whole [RideTypeInfo] and this decides.
class ParcelDetailsCard extends StatelessWidget {
  final RideTypeInfo type;

  const ParcelDetailsCard({super.key, required this.type});

  @override
  Widget build(BuildContext context) {
    final parcel = type.parcel;
    if (parcel == null) return const SizedBox.shrink();

    final rows = <Widget>[];

    final receiver = parcel.receiverLine;
    if (receiver != null) {
      rows.add(
        _ParcelRow(
          icon: Icons.person_pin_circle_rounded,
          label: 'Receiver',
          value: receiver,
          color: type.color,
        ),
      );
    }

    final contents = [
      parcel.typeLabel,
      parcel.weightLabel,
      if (parcel.isFragile) 'Handle with care',
    ].whereType<String>().join(' · ');
    if (contents.isNotEmpty) {
      rows.add(
        _ParcelRow(
          icon: Icons.inventory_2_outlined,
          label: 'Package',
          value: contents,
          color: type.color,
        ),
      );
    }

    final pickupNote = parcel.pickupInstructions;
    if (pickupNote != null) {
      rows.add(
        _ParcelRow(
          icon: Icons.sticky_note_2_outlined,
          label: 'Pickup note',
          value: pickupNote,
          color: type.color,
        ),
      );
    }

    final dropNote = parcel.deliveryInstructions;
    if (dropNote != null) {
      rows.add(
        _ParcelRow(
          icon: Icons.assignment_turned_in_outlined,
          label: 'Delivery note',
          value: dropNote,
          color: type.color,
        ),
      );
    }

    if (rows.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: type.color.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: type.color.withValues(alpha: .22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'PARCEL DETAILS',
            style: TextStyle(
              color: type.color,
              fontSize: 11,
              fontWeight: FontWeight.w900,
              letterSpacing: .8,
            ),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            rows[i],
          ],
        ],
      ),
    );
  }
}

class _ParcelRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color color;

  const _ParcelRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  color: AppColors.muted,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                value,
                style: const TextStyle(
                  color: AppColors.dark,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
