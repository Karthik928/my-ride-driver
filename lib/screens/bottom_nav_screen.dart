import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../constants/app_colors.dart';
import 'daily_earnings_screen.dart';
import 'driver_dashboard_screen.dart';
import 'profile_screen.dart';
import 'rides_screen.dart';

class BottomNavScreen extends StatefulWidget {
  final int initialIndex;

  const BottomNavScreen({super.key, this.initialIndex = 0});

  @override
  State<BottomNavScreen> createState() => _BottomNavScreenState();
}

class _BottomNavScreenState extends State<BottomNavScreen> {
  static const _titles = ['Dashboard', 'Earnings', 'My Rides', 'Profile'];

  late int index;

  @override
  void initState() {
    super.initState();
    index = widget.initialIndex;
  }

  void _setIndex(int i) => setState(() => index = i);

  Future<bool> _confirmQuit() async {
    final shouldQuit =
        await showDialog<bool>(
          context: context,
          builder: (dialogContext) {
            return AlertDialog(
              title: const Text('Quit Application'),
              content: const Text('Do you want to quit the app?'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Quit'),
                ),
              ],
            );
          },
        ) ??
        false;
    return shouldQuit;
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      DriverDashboardScreen(onTabSelected: _setIndex, showAppBar: false),
      const DailyEarningsScreen(showAppBar: false),
      const RidesScreen(showAppBar: false),
      const ProfileScreen(showAppBar: false),
    ];

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (index != 0) {
          setState(() => index = 0);
          return;
        }
        if (await _confirmQuit()) SystemNavigator.pop();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.dark,
          statusBarBrightness: Brightness.light,
        ),
        child: Scaffold(
          backgroundColor: AppColors.white,
          appBar: AppBar(
            backgroundColor: AppColors.white,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            toolbarHeight: 58,
            centerTitle: true,
            automaticallyImplyLeading: false,
            leadingWidth: 20,
            leading: const SizedBox.shrink(),
            title: Text(
              _titles[index],
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.dark,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
            actions: [
              // if (index == 0)
              //   _NotificationBell(
              //     onPressed: () => Navigator.push(
              //       context,
              //       MaterialPageRoute(builder: (_) => const NotificationsScreen()),
              //     ),
              //   )
              // else
              if (index == 2)
                const _RidesFilterButton()
              else
                const SizedBox(width: 48),
            ],
          ),
          body: IndexedStack(index: index, children: pages),
          bottomNavigationBar: _BottomBar(
            currentIndex: index,
            onTap: _setIndex,
          ),
        ),
      ),
    );
  }
}

// // ─── Bell with unread badge ───────────────────────────────────────────────────

// class _NotificationBell extends StatelessWidget {
//   const _NotificationBell({required this.onPressed});

//   final VoidCallback onPressed;

//   @override
//   Widget build(BuildContext context) {
//     return ValueListenableBuilder<int>(
//       valueListenable: dashboardUnreadNotifications,
//       builder: (context, unread, _) {
//         return Stack(
//           alignment: Alignment.center,
//           children: [
//             IconButton(
//               tooltip: 'Notifications',
//               icon: const Icon(
//                 Icons.notifications_none_rounded,
//                 color: AppColors.dark,
//                 size: 24,
//               ),
//               onPressed: onPressed,
//             ),
//             if (unread > 0)
//               Positioned(
//                 top: 10,
//                 right: 8,
//                 child: Container(
//                   padding: const EdgeInsets.symmetric(horizontal: 4),
//                   constraints: const BoxConstraints(minWidth: 16),
//                   height: 16,
//                   decoration: BoxDecoration(
//                     color: AppColors.red,
//                     borderRadius: BorderRadius.circular(8),
//                     border: Border.all(color: AppColors.white, width: 1.5),
//                   ),
//                   child: Center(
//                     child: Text(
//                       unread > 9 ? '9+' : '$unread',
//                       style: const TextStyle(
//                         color: AppColors.white,
//                         fontSize: 9,
//                         fontWeight: FontWeight.w700,
//                       ),
//                     ),
//                   ),
//                 ),
//               ),
//           ],
//         );
//       },
//     );
//   }
// }

// ─── Rides filter action ──────────────────────────────────────────────────────

/// Drives the funnel in the app bar from the Rides tab, which owns the
/// filter state and its bottom sheet.
class _RidesFilterButton extends StatelessWidget {
  const _RidesFilterButton();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VoidCallback?>(
      valueListenable: ridesFilterAction,
      builder: (context, action, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: ridesFilterActive,
          builder: (context, isActive, _) {
            return IconButton(
              tooltip: 'Filter',
              onPressed: action,
              icon: Icon(
                Icons.filter_alt_outlined,
                color: isActive ? AppColors.primaryDark : AppColors.dark,
                size: 24,
              ),
            );
          },
        );
      },
    );
  }
}

// ─── Bottom bar ───────────────────────────────────────────────────────────────

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.currentIndex, required this.onTap});

  final int currentIndex;
  final ValueChanged<int> onTap;

  static const _items = <({IconData icon, String label})>[
    (icon: Icons.home_rounded, label: 'Home'),
    (icon: Icons.bar_chart_rounded, label: 'Earnings'),
    (icon: Icons.directions_car_filled_outlined, label: 'Rides'),
    (icon: Icons.person_outline_rounded, label: 'Profile'),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.white,
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 62,
          child: Row(
            children: [
              for (var i = 0; i < _items.length; i++)
                Expanded(
                  child: InkWell(
                    onTap: () => onTap(i),
                    child: _BottomBarItem(
                      icon: _items[i].icon,
                      label: _items[i].label,
                      selected: i == currentIndex,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomBarItem extends StatelessWidget {
  const _BottomBarItem({
    required this.icon,
    required this.label,
    required this.selected,
  });

  final IconData icon;
  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.navy : AppColors.muted;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // Indicator above the active tab, as in the design.
        Container(
          width: 26,
          height: 3,
          decoration: BoxDecoration(
            color: selected ? AppColors.navy : Colors.transparent,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(height: 8),
        Icon(icon, color: color, size: 22),
        const SizedBox(height: 3),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: color,
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ],
    );
  }
}
