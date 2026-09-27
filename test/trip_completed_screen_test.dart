import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_ride_driver/screens/trip_completed_screen.dart';

/// Wider than a 360 phone only because the test font draws every glyph a full
/// em wide; see ride_request_dialog_test.dart.
const _phone = Size(430, 1400);

/// `data[0]` of GET /api/drivers/ride-summary/{id} as the backend documents it.
Map<String, dynamic> _summary() => {
  'rideId': '6ab7aefdd0b2ab778ba94b21',
  'customRideId': 'RIDE592807',
  'customer': {
    'id': '6a9e7edb9baea472e26ef603',
    'name': 'Customer New',
    'phone': '9876543212',
  },
  'pickup': {
    'address': '01, KRCR Colony Road',
    'coordinates': [78.3642192, 17.5441401],
  },
  'drop': {
    'address': '2, Hitech City Rd, Patrika Nagar, Madhapur, Hyderabad',
    'coordinates': [78.38104539999999, 17.4503676],
  },
  'vehicle': 'MINI',
  'city': 'hyderabad',
  'dropDistance': 0,
  'pickupDistance': 0,
  'duration': 0,
  'driverEarnings': 90,
  'driverPayout': 90,
  'commissionAmount': 0,
  'tipAmount': 0,
  'fareDisplay': '90',
  'fareBreakdown': {
    'baseFare': 60,
    'distanceKm': 0,
    'durationMinutes': 35,
    'rideFare': 330,
    'estimatedFare': 340,
    'finalFare': 90,
    'totalFare': 90,
    'driverEarnings': 90,
    'remainingAmountToPay': 340,
    'collectCashAmount': 340,
  },
  'paymentMethod': 'CASH',
  'paymentStatus': 'PAID',
  'walletAmountDeducted': 0,
  'remainingAmountToPay': 340,
  'collectCashAmount': 340,
  'secondaryPaymentMethod': null,
  'startedAt': '2026-09-26T11:40:00.500Z',
  'endedAt': '2026-09-26T11:40:28.492Z',
  'createdAt': '2026-09-26T11:39:41.499Z',
  'ratings': {'driverRating': 0, 'userRating': 0},
};

Future<void> _open(
  WidgetTester tester, {
  Map<String, dynamic>? ride,
  Map<String, dynamic>? summary,
}) async {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      home: TripCompletedScreen(ride: ride, previewSummary: summary),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('renders the ride summary, not the previous screen', (
    tester,
  ) async {
    await _open(
      tester,
      // What the previous screen handed over is ignored beyond the id.
      ride: {'_id': '6ab7aefdd0b2ab778ba94b21', 'finalFare': 999},
      summary: _summary(),
    );

    expect(find.text('You earned on this trip'), findsOneWidget);
    // Earnings in the hero, the fare in the trip details.
    expect(find.text('₹90'), findsNWidgets(2));
    expect(find.text('₹999'), findsNothing);
    expect(find.text('Hyderabad'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('asks for the cash the server says is due', (tester) async {
    await _open(tester, summary: _summary());

    expect(find.text('Collect Cash from Passenger'), findsOneWidget);
    expect(find.text('Collect ₹340'), findsOneWidget);
    expect(
      find.text('Collect ₹340 in cash from the passenger'),
      findsOneWidget,
    );
    expect(find.text('Confirm Payment Received'), findsOneWidget);
  });

  testWidgets('a zero distance and duration read 0, not a dash', (
    tester,
  ) async {
    await _open(tester, summary: _summary());

    expect(find.text('0 km'), findsNWidgets(2));
    expect(find.text('0 min'), findsNWidgets(2));
    expect(find.text('- km'), findsNothing);
  });

  testWidgets('duration falls back to the start and end times', (
    tester,
  ) async {
    await _open(
      tester,
      summary: _summary()
        ..remove('duration')
        ..['startedAt'] = '2026-09-26T10:00:00.000Z'
        ..['endedAt'] = '2026-09-26T10:22:00.000Z',
    );

    expect(find.text('22 min'), findsNWidgets(2));
  });

  testWidgets('without earnings the hero shows the fare as the fare', (
    tester,
  ) async {
    final breakdown = Map<String, dynamic>.from(
      _summary()['fareBreakdown'] as Map,
    )..remove('driverEarnings');
    await _open(
      tester,
      summary: _summary()
        ..remove('driverEarnings')
        ..remove('driverPayout')
        ..['fareBreakdown'] = breakdown,
    );

    expect(find.text('Trip fare'), findsOneWidget);
    expect(find.text('You earned on this trip'), findsNothing);
  });

  testWidgets('does not show the customer', (tester) async {
    await _open(tester, summary: _summary());

    expect(find.text('Customer New'), findsNothing);
    expect(find.text('9876543212'), findsNothing);
  });

  testWidgets('offers a retry and a way home when it cannot load', (
    tester,
  ) async {
    await _open(tester, ride: const {});

    expect(find.text('Could not load this trip'), findsOneWidget);
    expect(find.text('This trip could not be identified.'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Go to dashboard'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
