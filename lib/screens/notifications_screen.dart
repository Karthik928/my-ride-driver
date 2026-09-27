import 'package:flutter/material.dart';

import '../constants/app_colors.dart';
import '../services/api_service.dart';
import '../utils/app_formatters.dart';
import '../widgets/ui.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final ApiService apiService = ApiService();
  late Future<List<NotificationItem>> notificationsFuture;

  @override
  void initState() {
    super.initState();
    notificationsFuture = _loadNotifications();
  }

  Future<List<NotificationItem>> _loadNotifications() async {
    final token = ApiService.authToken;
    if (token == null || token.isEmpty) return [];

    final profile = await _safe(() => apiService.getDriverProfile(token));
    final rides = await _safe(() => apiService.getRideHistory(token)) ?? [];
    final transactions =
        await _safe(() => apiService.getWalletTransactions(token)) ?? [];

    final items = <NotificationItem>[];
    final status = profile?['status']?.toString();
    if (status != null && status.isNotEmpty) {
      items.add(
        NotificationItem(
          "Account Status",
          "Your driver account status is $status.",
          Icons.verified_rounded,
          _toDate(profile?['updatedAt']),
          const Color(0xFF6366F1), // indigo — account/identity events
        ),
      );
    }

    for (final ride in rides.take(5)) {
      final city = ride['city']?.toString() ?? 'ride';
      final rideStatus = ride['status']?.toString() ?? 'UPDATED';
      final fare = AppFormatters.money(
        ride['finalFare'] ?? ride['estimatedFare'],
      );
      final upperStatus = rideStatus.toUpperCase();
      final isCompleted = upperStatus == 'COMPLETED';
      final isCancelled =
          upperStatus == 'CANCELLED' || upperStatus == 'CANCELED';
      items.add(
        NotificationItem(
          "Ride $rideStatus",
          "$city ride updated. Fare: $fare.",
          isCompleted
              ? Icons.check_circle_rounded
              : isCancelled
              ? Icons.cancel_rounded
              : Icons.local_taxi_rounded,
          _toDate(ride['updatedAt'] ?? ride['createdAt']),
          isCompleted
              ? const Color(0xFF16A34A) // green — completed
              : isCancelled
              ? const Color(0xFFDC2626) // red — cancelled
              : const Color(0xFF2563EB), // blue — in progress/other
        ),
      );
    }

    for (final transaction in transactions.take(5)) {
      final amount = transaction['amount'] ?? 0;
      final amountValue = num.tryParse(amount.toString()) ?? 0;
      final typeStr = transaction['type']?.toString().toUpperCase() ?? '';
      final isDebit = typeStr.contains('DEBIT') || amountValue < 0;
      items.add(
        NotificationItem(
          "Wallet Transaction",
          "${transaction['description'] ?? transaction['type'] ?? 'Wallet updated'}: Rs $amount.",
          isDebit ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
          _toDate(transaction['createdAt']),
          isDebit
              ? const Color(0xFFDC2626) // red — money out
              : const Color(0xFF0D9488), // teal — money in
        ),
      );
    }

    items.sort((a, b) => b.sortDate.compareTo(a.sortDate));
    final trimmed = items.take(12).toList();
    // Mark the freshest handful as "new" so the badge means something.
    final cutoff = DateTime.now().subtract(const Duration(hours: 6));
    for (final item in trimmed) {
      item.isNew = item.sortDate.isAfter(cutoff);
    }
    return trimmed;
  }

  Future<T?> _safe<T>(Future<T> Function() request) async {
    try {
      return await request();
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceAlt,
      appBar: const DriverAppBar(title: "Notifications", showBack: true),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async {
            final future = _loadNotifications();
            // Braces matter: an arrow body would return the Future to
            // setState, which Flutter rejects.
            setState(() {
              notificationsFuture = future;
            });
            await future;
          },
          child: FutureBuilder<List<NotificationItem>>(
            future: notificationsFuture,
            builder: (context, snapshot) {
              final notifications = snapshot.data ?? [];

              return SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(18),
                child: Column(
                  children: [
                    _headerCard(),
                    const SizedBox(height: 24),
                    if (snapshot.connectionState == ConnectionState.waiting)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(),
                      )
                    else if (notifications.isEmpty)
                      _emptyCard()
                    else
                      ..._buildGroupedList(notifications),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _headerCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [AppColors.primary, AppColors.primary.withValues(alpha: .82)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: .28),
            blurRadius: 26,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            height: 62,
            width: 62,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: .18),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Icon(
              Icons.notifications_active_rounded,
              color: Colors.white,
              size: 34,
            ),
          ),
          const SizedBox(width: 16),
          const Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: "Latest Updates\n",
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  TextSpan(
                    text: "Ride, payment and account alerts",
                    style: TextStyle(
                      color: Colors.white70,
                      fontWeight: FontWeight.w600,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 22),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        children: [
          Container(
            height: 56,
            width: 56,
            decoration: BoxDecoration(
              color: AppColors.muted.withValues(alpha: .10),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.notifications_off_rounded,
              color: AppColors.muted,
              size: 28,
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            "You're all caught up",
            style: TextStyle(
              color: Color(0xFF111827),
              fontWeight: FontWeight.w900,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            "No new updates right now",
            style: TextStyle(
              color: AppColors.muted,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildGroupedList(List<NotificationItem> notifications) {
    final now = DateTime.now();
    final today = <NotificationItem>[];
    final earlier = <NotificationItem>[];
    for (final item in notifications) {
      final d = item.sortDate;
      final isToday =
          d.year == now.year && d.month == now.month && d.day == now.day;
      (isToday ? today : earlier).add(item);
    }
    final widgets = <Widget>[];
    if (today.isNotEmpty) {
      widgets.add(_sectionLabel("Today"));
      widgets.addAll(today.map(_notificationCard));
    }
    if (earlier.isNotEmpty) {
      widgets.add(_sectionLabel("Earlier"));
      widgets.addAll(earlier.map(_notificationCard));
    }
    return widgets;
  }

  Widget _sectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          color: Color(0xFF9CA3AF),
          letterSpacing: .3,
        ),
      ),
    );
  }

  Widget _notificationCard(NotificationItem item) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: item.isNew
              ? item.accentColor.withValues(alpha: .35)
              : const Color(0xFFE5E7EB),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .04),
            blurRadius: 16,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 48,
              width: 48,
              decoration: BoxDecoration(
                color: item.accentColor.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Icon(item.icon, color: item.accentColor, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 15,
                            color: Color(0xFF111827),
                          ),
                        ),
                      ),
                      if (item.isNew) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: item.accentColor.withValues(alpha: .12),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            "NEW",
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              letterSpacing: .4,
                              color: item.accentColor,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.message,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF6B7280),
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _relativeTime(item.sortDate),
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF9CA3AF),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _relativeTime(DateTime date) {
    if (date.millisecondsSinceEpoch == 0) return '';
    final diff = DateTime.now().difference(date);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays == 1) return 'Yesterday';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${date.day}/${date.month}/${date.year}';
  }

  DateTime _toDate(dynamic value) {
    return DateTime.tryParse(value?.toString() ?? '')?.toLocal() ??
        DateTime.fromMillisecondsSinceEpoch(0);
  }
}

class NotificationItem {
  final String title;
  final String message;
  final IconData icon;
  final DateTime sortDate;
  final Color accentColor;
  bool isNew;

  NotificationItem(
    this.title,
    this.message,
    this.icon,
    this.sortDate,
    this.accentColor, {
    this.isNew = false,
  });
}
