import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../widgets/ui.dart';

class VehicleInformationScreen extends StatelessWidget {
  final Map<String, dynamic>? profile;

  const VehicleInformationScreen({super.key, this.profile});

  @override
  Widget build(BuildContext context) {
    final vehicleType = _nested(profile, 'vehicleType', 'name');
    final capacity = _nested(profile, 'vehicleType', 'capacity');
    final description = _nested(profile, 'vehicleType', 'description');
    final vehicleNumber = profile?['vehicleNumber']?.toString() ?? '-';
    final status = profile?['status']?.toString() ?? '-';
    final isOnline = profile?['isOnline'] == true;
    final name = profile?['name']?.toString() ?? '-';
    final city = _nested(profile, 'city', 'name');

    final isApproved = status.toUpperCase() == 'APPROVED';

    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: const DriverAppBar(title: "Vehicle Information", showBack: true),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            // ── Hero ─────────────────────────────────────────
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: AppColors.navy,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: .12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(
                          Icons.directions_car_filled_rounded,
                          color: AppColors.primary,
                          size: 27,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              vehicleNumber,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppColors.white,
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${vehicleType.toUpperCase()} · ${city.toUpperCase()}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: AppColors.white.withValues(alpha: .72),
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                letterSpacing: .4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 16),
                  Container(
                    height: 1,
                    color: AppColors.white.withValues(alpha: .16),
                  ),
                  const SizedBox(height: 16),

                  Row(
                    children: [
                      Expanded(
                        child: _heroStat(
                          icon: Icons.verified_rounded,
                          label: 'Account',
                          value: status,
                          valueColor: isApproved
                              ? AppColors.green
                              : AppColors.primary,
                        ),
                      ),
                      _heroDivider(),
                      Expanded(
                        child: _heroStat(
                          icon: isOnline
                              ? Icons.wifi_rounded
                              : Icons.wifi_off_rounded,
                          label: 'Status',
                          value: isOnline ? 'Online' : 'Offline',
                          valueColor: isOnline
                              ? AppColors.green
                              : AppColors.white.withValues(alpha: .7),
                        ),
                      ),
                      _heroDivider(),
                      Expanded(
                        child: _heroStat(
                          icon: Icons.people_rounded,
                          label: 'Seats',
                          value: capacity,
                          valueColor: AppColors.white,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: 26),

            _sectionTitle('Vehicle Details'),
            _card([
              _infoRow(
                icon: Icons.directions_car_filled_rounded,
                label: 'Vehicle Type',
                value: vehicleType,
              ),
              _infoRow(
                icon: Icons.pin_rounded,
                label: 'Registration No.',
                value: vehicleNumber,
              ),
              _infoRow(
                icon: Icons.people_rounded,
                label: 'Seating Capacity',
                value: capacity == '-' ? '-' : '$capacity passengers',
              ),
              _descriptionRow(description),
            ]),

            const SizedBox(height: 26),

            _sectionTitle('Driver Details'),
            _card([
              _infoRow(
                icon: Icons.person_rounded,
                label: 'Driver Name',
                value: name,
              ),
              _infoRow(
                icon: Icons.location_on_rounded,
                label: 'City',
                value: city,
              ),
              _infoRow(
                icon: Icons.verified_rounded,
                label: 'Account Status',
                value: status,
                valueColor: isApproved
                    ? AppColors.green
                    : AppColors.primaryDark,
              ),
              _infoRow(
                icon: isOnline ? Icons.wifi_rounded : Icons.wifi_off_rounded,
                label: 'Online Status',
                value: isOnline ? 'Online' : 'Offline',
                valueColor: isOnline ? AppColors.green : AppColors.muted,
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _heroDivider() => Container(
    width: 1,
    height: 34,
    color: AppColors.white.withValues(alpha: .16),
  );

  Widget _heroStat({
    required IconData icon,
    required String label,
    required String value,
    required Color valueColor,
  }) {
    return Column(
      children: [
        Icon(icon, color: valueColor, size: 18),
        const SizedBox(height: 5),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: valueColor,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            color: AppColors.white.withValues(alpha: .6),
            fontSize: 11,
            fontWeight: FontWeight.w400,
          ),
        ),
      ],
    );
  }

  Widget _sectionTitle(String title) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(
      title,
      style: const TextStyle(
        color: AppColors.dark,
        fontSize: 17,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  /// Draws its own separators so rows can be added or removed freely.
  Widget _card(List<Widget> children) => Container(
    decoration: BoxDecoration(
      color: AppColors.white,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.line),
    ),
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) Container(height: 1, color: AppColors.line),
          children[i],
        ],
      ],
    ),
  );

  Widget _infoRow({
    required IconData icon,
    required String label,
    required String value,
    Color? valueColor,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppColors.green.withValues(alpha: .12),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: AppColors.green, size: 19),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.muted,
                fontSize: 14,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(
                color: valueColor ?? AppColors.dark,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _descriptionRow(String description) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppColors.navy.withValues(alpha: .08),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.info_outline_rounded,
              color: AppColors.navy,
              size: 19,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Description',
                  style: TextStyle(
                    color: AppColors.muted,
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  style: const TextStyle(
                    color: AppColors.dark,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _nested(Map<String, dynamic>? p, String parent, String key) {
    final val = p?[parent];
    if (val is Map && val[key] != null) {
      final s = val[key].toString().trim();
      return s.isNotEmpty ? s : '-';
    }
    return '-';
  }
}
