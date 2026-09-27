import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../services/api_service.dart';
import '../widgets/ui.dart';

class WeeklyEarningsScreen extends StatefulWidget {
  const WeeklyEarningsScreen({super.key});

  @override
  State<WeeklyEarningsScreen> createState() => _WeeklyEarningsScreenState();
}

class _WeeklyEarningsScreenState extends State<WeeklyEarningsScreen> {
  final ApiService apiService = ApiService();
  late Future<List<Map<String, dynamic>>> ridesFuture;

  @override
  void initState() {
    super.initState();
    final token = ApiService.authToken;
    ridesFuture = token == null
        ? Future.value([])
        : apiService.getRideHistory(token);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceAlt,
      appBar: const DriverAppBar(title: "Earnings", showBack: true),
      body: SafeArea(
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: ridesFuture,
          builder: (context, snapshot) {
            final rides = _thisWeeksCompletedRides(snapshot.data ?? []);
            final total = _sumFare(rides);
            final cash = _sumFare(
              rides
                  .where(
                    (ride) =>
                        ride['paymentMethod']?.toString().toUpperCase() ==
                        'CASH',
                  )
                  .toList(),
            );
            final online = total - cash;
            final days = _dailyTotals(rides);

            return SingleChildScrollView(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 4),
                  if (snapshot.connectionState == ConnectionState.waiting)
                    const LinearProgressIndicator(color: AppColors.primary),
                  _summaryCard(total, rides.length),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: WeeklyCard(
                          title: "Rs ${_money(cash)}",
                          subtitle: "Cash",
                          icon: Icons.payments_rounded,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: WeeklyCard(
                          title: "Rs ${_money(online)}",
                          subtitle: "Online",
                          icon: Icons.credit_card_rounded,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 28),
                  const Text(
                    "Day Wise Earnings",
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFF111827),
                    ),
                  ),
                  const SizedBox(height: 14),
                  ...days.map((day) => _dayCard(day, total)),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _summaryCard(double total, int count) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.all(26),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF111827), Color(0xFF1F2937), Color(0xFF374151)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(28),
      ),
      child: Column(
        children: [
          const Icon(Icons.trending_up_rounded, color: Colors.white, size: 46),
          const SizedBox(height: 14),
          const Text(
            "This Week Earnings",
            style: TextStyle(
              color: Colors.white70,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            "Rs ${_money(total)}",
            style: const TextStyle(
              color: Colors.white,
              fontSize: 34,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            "$count completed rides",
            style: const TextStyle(
              color: Colors.white70,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _dayCard(_DayTotal day, double weeklyTotal) {
    final progress = weeklyTotal <= 0 ? 0.0 : day.amount / weeklyTotal;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Row(
        children: [
          Container(
            height: 46,
            width: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(15),
            ),
            child: Text(
              day.label,
              style: const TextStyle(
                color: AppColors.primary,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 9,
                backgroundColor: const Color(0xFFE5E7EB),
                color: AppColors.primary,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Text(
            "Rs ${_money(day.amount)}",
            style: const TextStyle(
              fontWeight: FontWeight.w900,
              color: Color(0xFF111827),
            ),
          ),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> _thisWeeksCompletedRides(
    List<Map<String, dynamic>> rides,
  ) {
    final threshold = DateTime.now().subtract(const Duration(days: 7));
    return rides.where((ride) {
      final date = _rideDate(ride);
      return ride['status']?.toString() == 'COMPLETED' &&
          date != null &&
          date.isAfter(threshold);
    }).toList();
  }

  List<_DayTotal> _dailyTotals(List<Map<String, dynamic>> rides) {
    final now = DateTime.now();
    return List.generate(7, (index) {
      final date = now.subtract(Duration(days: 6 - index));
      final amount = _sumFare(
        rides.where((ride) => _sameDay(_rideDate(ride), date)).toList(),
      );
      return _DayTotal(_dayLabel(date.weekday), amount);
    });
  }

  double _sumFare(List<Map<String, dynamic>> rides) {
    return rides.fold(0, (total, ride) {
      final fare = ride['finalFare'] ?? ride['estimatedFare'];
      return total + (fare is num ? fare.toDouble() : 0);
    });
  }

  DateTime? _rideDate(Map<String, dynamic> ride) {
    final value = ride['endedAt'] ?? ride['createdAt'];
    return DateTime.tryParse(value?.toString() ?? '')?.toLocal();
  }

  bool _sameDay(DateTime? left, DateTime right) {
    return left != null &&
        left.year == right.year &&
        left.month == right.month &&
        left.day == right.day;
  }

  String _dayLabel(int weekDay) {
    return const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][weekDay - 1];
  }

  String _money(double amount) {
    return amount == amount.roundToDouble()
        ? amount.toInt().toString()
        : amount.toStringAsFixed(2);
  }
}

class _DayTotal {
  final String label;
  final double amount;

  const _DayTotal(this.label, this.amount);
}

class WeeklyCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;

  const WeeklyCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        children: [
          Icon(icon, color: AppColors.primary, size: 30),
          const SizedBox(height: 10),
          FittedBox(
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w900,
                color: Color(0xFF111827),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: const TextStyle(
              color: Color(0xFF6B7280),
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
