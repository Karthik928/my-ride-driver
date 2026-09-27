import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_ride_driver/screens/driver_dashboard_screen.dart';

/// Wider than a 360 phone only because the test font draws every glyph a full
/// em wide; see ride_request_dialog_test.dart.
const _phone = Size(430, 1600);

/// `data[0]` of GET /api/drivers/dashboard as the backend documents it.
Map<String, dynamic> _dashboard() => {
  'driver': {
    'id': '6a9c168a28ea5ce8fc75ac9f',
    'isOnline': false,
    'isOnRide': false,
    'status': 'APPROVED',
    'rating': 4.8,
    'totalRides': 5,
  },
  'today': {'earnings': 90, 'trips': 1},
  'weekly': {'earnings': 1370, 'trips': 5},
  'acceptanceRate': 53,
  'wallet': null,
  'unreadNotifications': 15,
  'recentTrips': [
    {
      'rideId': '6ab76f558d1dfd6f01734f6c',
      'customRideId': 'RIDE592803',
      'pickupAddress': '01, KRCR Colony Road',
      'dropAddress':
          '2, Hitech City Rd, Patrika Nagar, Madhapur, Hyderabad, '
          'Telangana 500081, India',
      'fare': 90,
      'paymentMethod': 'CASH',
      'completedAt': '2026-09-26T07:24:42.580Z',
    },
  ],
};

Future<void> _open(WidgetTester tester, Map<String, dynamic> dashboard) async {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      home: DriverDashboardScreen(
        showAppBar: false,
        onTabSelected: (_) {},
        previewDashboard: dashboard,
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('shows today and this week from the API', (tester) async {
    await _open(tester, _dashboard());

    expect(find.text('Earnings'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('1 trip'), findsOneWidget);
    expect(find.text('This Week'), findsOneWidget);
    expect(find.text('₹1,370.00'), findsOneWidget);
    expect(find.text('5 trips'), findsOneWidget);
    // Today's earnings, and the one recent trip's fare.
    expect(find.text('₹90.00'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows rating, acceptance rate and total rides', (tester) async {
    await _open(tester, _dashboard());

    expect(find.text('Performance'), findsOneWidget);
    expect(find.text('4.8'), findsOneWidget);
    expect(find.text('53%'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
  });

  testWidgets('lists the recent trips', (tester) async {
    await _open(tester, _dashboard());

    expect(find.text('Recent Trips'), findsOneWidget);
    expect(find.text('01, KRCR Colony Road'), findsOneWidget);
    expect(find.text('2, Hitech City Rd'), findsOneWidget);
    expect(find.textContaining('Cash'), findsOneWidget);
    // One for earnings, one for trips.
    expect(find.text('View All'), findsNWidgets(2));
  });

  testWidgets('drops the cards the API has no data for', (tester) async {
    await _open(tester, _dashboard());

    for (final text in [
      'Online Time',
      'Cash Collected',
      'Online Payments',
      'Earn More',
      'Total Summary',
      'Total Earnings',
    ]) {
      expect(find.text(text), findsNothing, reason: text);
    }
  });

  testWidgets('says when the driver is offline', (tester) async {
    await _open(tester, _dashboard());

    expect(find.text('Offline'), findsOneWidget);
    expect(find.textContaining("You're offline"), findsOneWidget);
  });

  testWidgets('with no trips yet it says so', (tester) async {
    await _open(tester, {..._dashboard(), 'recentTrips': []});

    expect(find.textContaining('No trips yet'), findsOneWidget);
    // Only the earnings link — there is nothing to view all of.
    expect(find.text('View All'), findsOneWidget);
  });
}
