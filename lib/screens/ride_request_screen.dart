import 'package:flutter/material.dart';
import 'package:my_ride_driver/screens/ride_details_screen.dart';
import '../constants/app_colors.dart';
import '../models/ride_type.dart';
import '../core/api_exception.dart';
import '../services/api_service.dart';
import '../utils/app_formatters.dart';
import '../widgets/ride_type_widgets.dart';
import '../widgets/ui.dart';

class RideRequestScreen extends StatefulWidget {
  const RideRequestScreen({super.key});

  @override
  State<RideRequestScreen> createState() => _RideRequestScreenState();
}

class _RideRequestScreenState extends State<RideRequestScreen> {
  final ApiService apiService = ApiService();
  late Future<List<Map<String, dynamic>>> ridesFuture;
  bool isLoading = false;

  @override
  void initState() {
    super.initState();
    final token = ApiService.authToken;
    ridesFuture = token == null
        ? Future.value([])
        : apiService.getAvailableRides(token);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const DriverAppBar(title: "Ride Request", showBack: true),
      body: PremiumPage(
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: ridesFuture,
          builder: (context, snapshot) {
            final rides = snapshot.data ?? [];

            return SingleChildScrollView(
              child: Column(
                children: [
                  if (snapshot.connectionState == ConnectionState.waiting)
                    const Padding(
                      padding: EdgeInsets.all(40),
                      child: CircularProgressIndicator(),
                    )
                  else if (rides.isEmpty)
                    premiumCard(
                      padding: const EdgeInsets.all(28),
                      radius: 24,
                      child: const Column(
                        children: [
                          Icon(
                            Icons.local_taxi_outlined,
                            size: 48,
                            color: AppColors.muted,
                          ),
                          SizedBox(height: 12),
                          Text(
                            "No available ride request",
                            style: TextStyle(
                              color: AppColors.dark,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    _RideRequestContent(
                      ride: rides.first,
                      isLoading: isLoading,
                      onAccept: () => _acceptRide(rides.first),
                      onReject: () => _rejectRide(rides.first),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _acceptRide(Map<String, dynamic> ride) async {
    final token = ApiService.authToken;
    final rideId = ride['_id']?.toString();

    if (token == null || rideId == null) {
      _showMessage("Ride request is missing. Please try again.");
      return;
    }

    setState(() => isLoading = true);

    try {
      await apiService.acceptRide(token: token, rideId: rideId);
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => RideDetailsScreen(ride: ride)),
      );
    } on ApiException catch (error) {
      _showMessage(error.message);
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  Future<void> _rejectRide(Map<String, dynamic> ride) async {
    final token = ApiService.authToken;
    final rideId = ride['_id']?.toString();

    if (token == null || rideId == null) {
      _showMessage("Ride request is missing. Please try again.");
      return;
    }

    setState(() => isLoading = true);

    try {
      await apiService.rejectRide(token: token, rideId: rideId);
      if (!mounted) return;
      Navigator.pop(context);
    } on ApiException catch (error) {
      _showMessage(error.message);
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }
}

class _RideRequestContent extends StatelessWidget {
  final Map<String, dynamic> ride;
  final bool isLoading;
  final VoidCallback onAccept;
  final VoidCallback onReject;

  const _RideRequestContent({
    required this.ride,
    required this.isLoading,
    required this.onAccept,
    required this.onReject,
  });

  @override
  Widget build(BuildContext context) {
    // A city ride, an intercity run and a parcel all arrive with the same
    // fields; only `category` says which one the driver is being offered.
    final type = RideTypeInfo.fromRide(ride);
    // See the dashboard dialog: `available-ride` splits distance into
    // pickupDistance / dropDistance, with `distance` kept as the fallback.
    final distance = AppFormatters.decimal2(
      ride['dropDistance'] ?? ride['distance'],
      suffix: ' Km',
    );
    final duration = AppFormatters.decimal2(ride['duration'], suffix: ' min');
    final fare = AppFormatters.money(
      ride['estimatedFare'] ?? ride['finalFare'],
    );
    final payment = ride['paymentMethod']?.toString() ?? '-';
    final pickup = _place(ride['pickup'], fallback: 'Pickup location');
    final drop = _place(ride['drop'], fallback: 'Drop location');

    return Column(
      children: [
        premiumCard(
          gradient: AppColors.premiumGradient,
          border: Border.all(color: Colors.transparent),
          padding: const EdgeInsets.all(24),
          radius: 26,
          child: Column(
            children: [
              Icon(type.icon, color: Colors.white, size: 46),
              const SizedBox(height: 14),
              Text(
                type.requestHeadline,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                type.requestSubtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(height: 10),
              RideTypeBadge(
                type: type,
                onDark: true,
                alignment: WrapAlignment.center,
              ),
              const SizedBox(height: 10),
              const Text(
                "00:18",
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 30,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        premiumCard(
          padding: const EdgeInsets.all(18),
          radius: 24,
          child: Column(
            children: [
              LocationTile(
                dotColor: AppColors.green,
                label: "Pickup Location",
                title: pickup,
                subtitle: type.isParcel
                    ? "Collect the package here"
                    : "Tap Accept to start the ride",
              ),

              const SizedBox(height: 16),

              LocationTile(
                dotColor: AppColors.red,
                label: "Drop Location",
                title: drop,
                subtitle: type.isParcel
                    ? "Hand it to the receiver here"
                    : "Passenger destination",
              ),

              // A parcel driver carries no passenger to ask, so the receiver
              // and the handling notes have to travel with the offer.
              if (type.isParcel) ...[
                const SizedBox(height: 16),
                ParcelDetailsCard(type: type),
              ],

              const SizedBox(height: 18),

              const MiniMap(),

              const SizedBox(height: 18),

              Row(
                children: [
                  Expanded(
                    child: RideInfo(
                      title: distance,
                      sub: "Distance",
                      icon: Icons.route_rounded,
                    ),
                  ),
                  Expanded(
                    child: RideInfo(
                      title: duration,
                      sub: "Est. Time",
                      icon: Icons.timer_rounded,
                    ),
                  ),
                  Expanded(
                    child: RideInfo(
                      title: fare,
                      sub: "Est. Fare",
                      icon: Icons.payments_rounded,
                    ),
                  ),
                ],
              ),

              const Divider(height: 30),

              Row(
                children: [
                  Container(
                    height: 42,
                    width: 42,
                    decoration: BoxDecoration(
                      color: AppColors.green.withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(
                      Icons.money_rounded,
                      color: AppColors.green,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    "$payment Payment",
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF111827),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 22),

        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 54),
                  side: const BorderSide(color: AppColors.red),
                  foregroundColor: AppColors.red,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                onPressed: isLoading ? null : onReject,
                icon: const Icon(Icons.close_rounded),
                label: const Text(
                  "Reject",
                  style: TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 54),
                  backgroundColor: AppColors.green,
                  foregroundColor: Colors.white,
                  elevation: 8,
                  shadowColor: AppColors.green.withValues(alpha: .35),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                onPressed: isLoading ? null : onAccept,
                icon: isLoading
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check_rounded),
                label: Text(
                  isLoading ? "Please wait" : "Accept",
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  String _place(dynamic point, {required String fallback}) {
    if (point is Map) {
      final address = point['address']?.toString();
      if (address != null && address.isNotEmpty) return address;
      final location = point['location'];
      if (location is Map) {
        final coordinates = location['coordinates'];
        if (coordinates is List && coordinates.length >= 2) {
          return '${coordinates[1]}, ${coordinates[0]}';
        }
      }
    }
    return fallback;
  }
}

class LocationTile extends StatelessWidget {
  final Color dotColor;
  final String label;
  final String title;
  final String subtitle;

  const LocationTile({
    super.key,
    required this.dotColor,
    required this.label,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          height: 14,
          width: 14,
          decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: "$label\n",
                  style: TextStyle(
                    color: dotColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                TextSpan(
                  text: "$title\n",
                  style: const TextStyle(
                    color: AppColors.dark,
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                TextSpan(
                  text: subtitle,
                  style: const TextStyle(
                    color: AppColors.muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class RideInfo extends StatelessWidget {
  final String title;
  final String sub;
  final IconData icon;

  const RideInfo({
    super.key,
    required this.title,
    required this.sub,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Icon(icon, color: AppColors.primary, size: 24),
        const SizedBox(height: 8),
        Text(
          title,
          style: const TextStyle(
            fontWeight: FontWeight.w900,
            color: Color(0xFF111827),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          sub,
          style: const TextStyle(
            fontSize: 11,
            color: AppColors.muted,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class MiniMap extends StatelessWidget {
  const MiniMap({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 195,
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.primaryLight,
        borderRadius: BorderRadius.circular(20),
      ),
      child: CustomPaint(
        painter: MiniRoutePainter(),
        child: const Stack(
          children: [
            Positioned(
              left: 35,
              top: 35,
              child: Icon(
                Icons.location_on_rounded,
                color: AppColors.green,
                size: 36,
              ),
            ),
            Positioned(
              right: 35,
              bottom: 35,
              child: Icon(
                Icons.location_on_rounded,
                color: AppColors.red,
                size: 36,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MiniRoutePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final shadowPaint = Paint()
      ..color = AppColors.primary.withValues(alpha: .15)
      ..strokeWidth = 8
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final paint = Paint()
      ..color = AppColors.primary
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final path = Path();
    path.moveTo(45, 55);
    path.cubicTo(85, 75, 90, 115, 130, 105);
    path.cubicTo(160, 98, 170, 138, size.width - 45, size.height - 55);

    canvas.drawPath(path, shadowPaint);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
