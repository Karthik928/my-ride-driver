// DEPRECATED: TripAcceptedScreen is redundant.
// The driver flow goes: Accept ride → RideDetailsScreen, which handles both
// navigating to the pickup and the OTP step via RidePhase.
// This screen is kept only for backward compatibility and immediately forwards to RideDetailsScreen
// to prevent circular navigation bugs.
//
// Original bug #8: TripAcceptedScreen was completely redundant and caused circular flow:
// Accept → RideDetails → Arrived → StartRide
// But TripAcceptedScreen._onIveArrived navigated to RideDetailsScreen again.
//
// Fix: Auto-forward to RideDetailsScreen.

import 'package:flutter/material.dart';
import 'ride_details_screen.dart';

class TripAcceptedScreen extends StatefulWidget {
  final Map<String, dynamic>? ride;

  const TripAcceptedScreen({super.key, this.ride});

  @override
  State<TripAcceptedScreen> createState() => _TripAcceptedScreenState();
}

class _TripAcceptedScreenState extends State<TripAcceptedScreen> {
  @override
  void initState() {
    super.initState();
    // Immediately forward to the correct screen (RideDetails)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => RideDetailsScreen(ride: widget.ride)),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}
