import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants/app_colors.dart';
import '../models/ride_stops.dart';
import '../services/api_service.dart';
import 'support_ui.dart';

/// India's single emergency number — police, fire and ambulance.
const String _emergencyNumber = '112';

/// Emergency options for a driver on an active ride.
///
/// The backend has no SOS endpoint yet, so nothing here raises an alert with
/// MyRide on its own. Instead the sheet puts the driver one tap from each
/// kind of help: emergency services, a trusted contact (by SMS, with their
/// live location and the ride), and MyRide support.
///
/// [location] is the driver's latest fix; when it is null the last known
/// position is used instead.
Future<void> showSosSheet(
  BuildContext context, {
  Map<String, dynamic>? ride,
  LatLng? location,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => _SosSheet(ride: ride, location: location),
  );
}

class _SosSheet extends StatefulWidget {
  final Map<String, dynamic>? ride;
  final LatLng? location;

  const _SosSheet({this.ride, this.location});

  @override
  State<_SosSheet> createState() => _SosSheetState();
}

class _SosSheetState extends State<_SosSheet> {
  /// Support's number, from the help & support endpoint. Null while loading
  /// and when none is configured — the support row only shows once it's known.
  String? _supportPhone;

  @override
  void initState() {
    super.initState();
    _loadSupportPhone();
  }

  Future<void> _loadSupportPhone() async {
    try {
      final info = await ApiService().getHelpSupport(
        token: ApiService.authToken,
      );
      if (mounted && info.hasPhone) {
        setState(() => _supportPhone = info.supportPhone);
      }
    } catch (e) {
      // The other two options still work; support is a nice-to-have here.
      debugPrint('SOS: support number unavailable: $e');
    }
  }

  Future<void> _launch(Uri uri, String failureMessage) async {
    var opened = false;
    try {
      opened = await launchUrl(uri);
    } catch (e) {
      debugPrint('SOS: could not open $uri: $e');
    }
    if (!mounted) return;
    if (opened) {
      Navigator.pop(context);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(failureMessage),
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.red,
        ),
      );
    }
  }

  void _callEmergency() => _launch(
    Uri(scheme: 'tel', path: _emergencyNumber),
    'Could not open the dialer. Dial $_emergencyNumber directly.',
  );

  void _callSupport(String phone) => _launch(
    supportCallUri(phone),
    'Could not open the dialer. Call ${supportPhoneLabel(phone)}.',
  );

  Future<void> _shareLocation() async {
    var here = widget.location;
    if (here == null) {
      try {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null) here = LatLng(last.latitude, last.longitude);
      } catch (e) {
        debugPrint('SOS: last known position unavailable: $e');
      }
    }
    if (!mounted) return;
    // Built by hand: Uri.queryParameters encodes spaces as '+', which some
    // SMS apps then show literally.
    final body = Uri.encodeComponent(_sosMessage(here));
    await _launch(
      Uri(scheme: 'sms', query: 'body=$body'),
      'Could not open your messages app.',
    );
  }

  String _sosMessage(LatLng? here) {
    final ride = widget.ride;
    final lines = <String>[
      'SOS: I am a MyRide driver on an active ride and I need help.',
      if (here != null)
        'My location: https://maps.google.com/?q='
            '${here.latitude.toStringAsFixed(6)},'
            '${here.longitude.toStringAsFixed(6)}',
    ];
    final rideId = ride?['_id'] ?? ride?['rideId'];
    if (rideId != null) lines.add('Ride ID: $rideId');
    // Every stop of a multi-pickup trip, so whoever reads this knows where
    // the driver may be between the first rider and the drop.
    final stops = RideStops.fromRide(ride);
    final pickup = _address(ride?['pickup']);
    if (pickup != null) {
      lines.add(
        stops.hasMultiplePickups ? 'Pickup 1: $pickup' : 'Pickup: $pickup',
      );
    }
    if (stops.hasMultiplePickups) {
      for (var i = 1; i < stops.pickups.length; i++) {
        lines.add('Pickup ${i + 1}: ${stops.pickups[i].displayAddress}');
      }
    }
    final drop = _address(ride?['drop']);
    if (drop != null) lines.add('Drop: $drop');
    return lines.join('\n');
  }

  static String? _address(dynamic point) {
    final address = point is Map ? point['address']?.toString().trim() : null;
    return address == null || address.isEmpty ? null : address;
  }

  @override
  Widget build(BuildContext context) {
    final supportPhone = _supportPhone;
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        10,
        20,
        MediaQuery.of(context).padding.bottom + 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              height: 4,
              width: 40,
              decoration: BoxDecoration(
                color: AppColors.line,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Container(
                height: 44,
                width: 44,
                decoration: BoxDecoration(
                  color: AppColors.red.withValues(alpha: .12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.emergency_rounded,
                  color: AppColors.red,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Emergency SOS',
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 18,
                        color: AppColors.dark,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Get help right away. Your ride stays active.',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.muted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          _SosOption(
            icon: Icons.local_police_rounded,
            title: 'Call emergency services',
            subtitle: '$_emergencyNumber · Police, ambulance, fire',
            emphasised: true,
            onTap: _callEmergency,
          ),
          const SizedBox(height: 10),
          _SosOption(
            icon: Icons.share_location_rounded,
            title: 'Send my location',
            subtitle: 'Text your live location and ride details to someone',
            onTap: _shareLocation,
          ),
          if (supportPhone != null) ...[
            const SizedBox(height: 10),
            _SosOption(
              icon: Icons.support_agent_rounded,
              title: 'Call MyRide support',
              subtitle: supportPhoneLabel(supportPhone),
              onTap: () => _callSupport(supportPhone),
            ),
          ],
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text(
              'Cancel',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: AppColors.muted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SosOption extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  /// The one option drawn in solid red — calling emergency services.
  final bool emphasised;

  const _SosOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.emphasised = false,
  });

  @override
  Widget build(BuildContext context) {
    final foreground = emphasised ? AppColors.white : AppColors.dark;
    return Material(
      color: emphasised ? AppColors.red : AppColors.surfaceAlt,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: emphasised ? null : Border.all(color: AppColors.line),
          ),
          child: Row(
            children: [
              Icon(icon, color: emphasised ? AppColors.white : AppColors.red),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                        color: foreground,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: emphasised
                            ? AppColors.white.withValues(alpha: .85)
                            : AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: emphasised ? AppColors.white : AppColors.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
