import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../constants/app_colors.dart';

class RideMapPreview extends StatelessWidget {
  final LatLng? pickup;
  final LatLng? drop;
  final String title;
  final String subtitle;
  final double height;

  const RideMapPreview({
    super.key,
    this.pickup,
    this.drop,
    this.title = 'Route',
    this.subtitle = '',
    this.height = 220,
  });

  @override
  Widget build(BuildContext context) {
    final showMap =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    final effectiveTarget = _mapCenter;
    final markers = _buildMarkers();
    final polylines = _buildPolylines();

    return Container(
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .08),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Stack(
          children: [
            if (showMap && effectiveTarget != null) ...[
              GoogleMap(
                initialCameraPosition: CameraPosition(
                  target: effectiveTarget,
                  zoom: _initialZoom,
                ),
                markers: markers,
                polylines: polylines,
                zoomControlsEnabled: false,
                myLocationButtonEnabled: false,
                mapToolbarEnabled: false,
                compassEnabled: false,
              ),
            ] else
              _fallbackMap(context),
            if (subtitle.isNotEmpty || title.isNotEmpty)
              Positioned(
                top: 16,
                left: 16,
                right: 16,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: .94),
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: .08),
                        blurRadius: 18,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Container(
                        height: 42,
                        width: 42,
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: .12),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(
                          Icons.navigation_rounded,
                          color: AppColors.primary,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 14,
                                color: AppColors.dark,
                              ),
                            ),
                            if (subtitle.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                subtitle,
                                style: const TextStyle(
                                  color: AppColors.muted,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (pickup != null && drop != null)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.green.withValues(alpha: .12),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Text(
                            'ETA',
                            style: TextStyle(
                              color: AppColors.green,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  LatLng? get _mapCenter {
    if (pickup != null && drop != null) {
      return LatLng(
        (pickup!.latitude + drop!.latitude) / 2,
        (pickup!.longitude + drop!.longitude) / 2,
      );
    }
    return pickup ?? drop;
  }

  double get _initialZoom {
    if (pickup != null && drop != null) return 12.4;
    return 13.6;
  }

  Set<Marker> _buildMarkers() {
    final markers = <Marker>{};
    if (pickup != null) {
      markers.add(
        Marker(
          markerId: const MarkerId('pickup'),
          position: pickup!,
          infoWindow: const InfoWindow(title: 'Pickup'),
          icon: BitmapDescriptor.defaultMarkerWithHue(
            BitmapDescriptor.hueGreen,
          ),
        ),
      );
    }
    if (drop != null) {
      markers.add(
        Marker(
          markerId: const MarkerId('drop'),
          position: drop!,
          infoWindow: const InfoWindow(title: 'Drop'),
          icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueRed),
        ),
      );
    }
    return markers;
  }

  Set<Polyline> _buildPolylines() {
    if (pickup == null || drop == null) return const <Polyline>{};
    return {
      Polyline(
        polylineId: const PolylineId('route'),
        points: [pickup!, drop!],
        color: AppColors.primary,
        width: 4,
      ),
    };
  }

  Widget _fallbackMap(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [AppColors.primaryLight, AppColors.surface],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(child: CustomPaint(painter: _FallbackRoutePainter())),
          if (pickup != null)
            const Positioned(
              left: 35,
              top: 35,
              child: Icon(
                Icons.location_on_rounded,
                color: AppColors.green,
                size: 36,
              ),
            ),
          if (drop != null)
            const Positioned(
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
    );
  }
}

class _FallbackRoutePainter extends CustomPainter {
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

LatLng? ridePointToLatLng(dynamic point) {
  if (point is! Map) return null;
  final location = point['location'];
  if (location is! Map) return null;
  final coordinates = location['coordinates'];
  if (coordinates is List && coordinates.length >= 2) {
    final lat = coordinates[1];
    final lng = coordinates[0];
    if (lat is num && lng is num) {
      return LatLng(lat.toDouble(), lng.toDouble());
    }
    if (lat is String && lng is String) {
      final parsedLat = double.tryParse(lat);
      final parsedLng = double.tryParse(lng);
      if (parsedLat != null && parsedLng != null) {
        return LatLng(parsedLat, parsedLng);
      }
    }
  }
  return null;
}
