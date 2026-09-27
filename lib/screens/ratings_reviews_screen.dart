import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../services/api_service.dart';
import '../widgets/ui.dart';

class RatingsReviewsScreen extends StatefulWidget {
  const RatingsReviewsScreen({super.key});

  @override
  State<RatingsReviewsScreen> createState() => _RatingsReviewsScreenState();
}

class _RatingsReviewsScreenState extends State<RatingsReviewsScreen> {
  final ApiService apiService = ApiService();
  late Future<_RatingData> ratingFuture;

  @override
  void initState() {
    super.initState();
    ratingFuture = _loadRatings();
  }

  Future<_RatingData> _loadRatings() async {
    final token = ApiService.authToken;
    if (token == null || token.isEmpty) return const _RatingData();

    try {
      final profile = await apiService.getDriverProfile(token);
      final rides = await apiService.getRideHistory(token);
      return _RatingData(profile: profile, rides: rides);
    } catch (_) {
      return const _RatingData();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.white,
      appBar: const DriverAppBar(title: "Ratings & Reviews", showBack: true),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          color: AppColors.primary,
          onRefresh: () async {
            final future = _loadRatings();
            setState(() {
              ratingFuture = future;
            });
            await future;
          },
          child: FutureBuilder<_RatingData>(
            future: ratingFuture,
            builder: (context, snapshot) {
              final data = snapshot.data ?? const _RatingData();
              final profileRating = _toDouble(data.profile?['rating']);
              final ratedRides = data.rides
                  .where((ride) => _toDouble(ride['driverRating']) > 0)
                  .toList();
              final rideAverage = ratedRides.isEmpty
                  ? 0.0
                  : ratedRides.fold<double>(
                          0,
                          (total, ride) =>
                              total + _toDouble(ride['driverRating']),
                        ) /
                        ratedRides.length;
              final rating = profileRating > 0 ? profileRating : rideAverage;

              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                children: [
                  if (snapshot.connectionState == ConnectionState.waiting)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 8),
                      child: LinearProgressIndicator(
                        minHeight: 2,
                        color: AppColors.primary,
                        backgroundColor: AppColors.line,
                      ),
                    ),

                  _summaryCard(rating, ratedRides.length),

                  const SizedBox(height: 18),

                  Row(
                    children: [
                      Expanded(
                        child: RatingMiniCard(
                          title: "${ratedRides.length}",
                          subtitle: "Rated Rides",
                          icon: Icons.rate_review_outlined,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: RatingMiniCard(
                          title: rating > 0 ? rating.toStringAsFixed(1) : "-",
                          subtitle: "Average",
                          icon: Icons.thumb_up_outlined,
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 26),

                  const Text(
                    "Recent Feedback",
                    style: TextStyle(
                      color: AppColors.dark,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),

                  const SizedBox(height: 12),

                  if (ratedRides.isEmpty)
                    _emptyCard()
                  else
                    for (final ride in ratedRides) ...[
                      _ratingTile(ride),
                      const SizedBox(height: 12),
                    ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _summaryCard(double rating, int rideCount) {
    final displayRating = rating > 0 ? rating.toStringAsFixed(1) : "-";

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      decoration: BoxDecoration(
        color: AppColors.navy,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Text(
            displayRating,
            style: const TextStyle(
              color: AppColors.white,
              fontSize: 46,
              fontWeight: FontWeight.w700,
              height: 1.1,
            ),
          ),
          const SizedBox(height: 10),
          _StarRow(rating: rating),
          const SizedBox(height: 12),
          Text(
            rideCount == 0 ? "No rated rides yet" : "Based on $rideCount rides",
            style: TextStyle(
              color: AppColors.white.withValues(alpha: .72),
              fontSize: 13.5,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 20),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: const BoxDecoration(
              color: AppColors.grey,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.star_border_rounded,
              size: 28,
              color: AppColors.hint,
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            "No ratings yet",
            style: TextStyle(
              color: AppColors.dark,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            "Passenger ratings will show up here after your rides.",
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 13,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }

  Widget _ratingTile(Map<String, dynamic> ride) {
    final rating = _toDouble(ride['driverRating']);
    final city = ride['city']?.toString() ?? 'Ride';
    final date = _date(ride['endedAt'] ?? ride['createdAt']);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          Container(
            height: 42,
            width: 42,
            decoration: BoxDecoration(
              color: AppColors.green.withValues(alpha: .12),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.local_taxi_rounded,
              color: AppColors.green,
              size: 21,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  "$city ride",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.dark,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  date,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.muted,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: .14),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.star_rounded,
                  size: 14,
                  color: AppColors.primaryDark,
                ),
                const SizedBox(width: 3),
                Text(
                  rating.toStringAsFixed(1),
                  style: const TextStyle(
                    color: AppColors.primaryDark,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static double _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? 0;
    return 0;
  }

  static String _date(dynamic value) {
    final raw = value?.toString();
    if (raw == null || raw.isEmpty) return '';
    final date = DateTime.tryParse(raw)?.toLocal();
    if (date == null) return raw;
    return '${date.day}/${date.month}/${date.year}';
  }
}

/// Five stars, filled to the rating (half star included).
class _StarRow extends StatelessWidget {
  const _StarRow({required this.rating});

  final double rating;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 1; i <= 5; i++)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Icon(
              rating >= i
                  ? Icons.star_rounded
                  : rating >= i - 0.5
                  ? Icons.star_half_rounded
                  : Icons.star_border_rounded,
              size: 26,
              color: rating >= i - 0.5
                  ? AppColors.primary
                  : AppColors.white.withValues(alpha: .35),
            ),
          ),
      ],
    );
  }
}

class _RatingData {
  final Map<String, dynamic>? profile;
  final List<Map<String, dynamic>> rides;

  const _RatingData({this.profile, this.rides = const []});
}

class RatingMiniCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;

  const RatingMiniCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 14),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: AppColors.green.withValues(alpha: .12),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: AppColors.green, size: 19),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: AppColors.dark,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.muted,
              fontWeight: FontWeight.w400,
              fontSize: 12.5,
            ),
          ),
        ],
      ),
    );
  }
}
