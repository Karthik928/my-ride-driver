import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_ride_driver/screens/ride_history_details_screen.dart';

/// Wider than a 360 phone only because the test font draws every glyph a full
/// em wide; see ride_request_dialog_test.dart.
const _phone = Size(430, 900);

/// The ride from `GET /api/drivers/ride/{id}` as the backend documents it.
Map<String, dynamic> _sampleRide() => {
  'rideId': '65f123456789abcdef012345',
  'customRideId': 'RID-1727345678',
  'customer': {
    'id': '65f123456789abcdef012399',
    'name': 'Suresh',
    'phone': '9876543210',
    'profileImage': 'https://api.myride.example/uploads/customer.png',
  },
  'pickup': {
    'address': 'Kukatpally, Hyderabad',
    'coordinates': [78.3915, 17.4947],
  },
  'drop': {
    'address': 'Hitech City, Hyderabad',
    'coordinates': [78.3820, 17.4474],
  },
  'distance': 8.5,
  'duration': 22,
  'tripDuration': 22,
  'actualDuration': 22,
  'estimatedDuration': 18,
  'finalFare': 200,
  'estimatedFare': 200,
  'paymentMethod': 'CASH',
  'paymentStatus': 'PAID',
  'collectCashAmount': 200,
  'commissionAmount': 30,
  'commission': 30,
  'commissionPercent': 15,
  'driverEarnings': 170,
  'driverPayout': 170,
  'outstandingAmount': 30,
  'driverWalletBalance': 450,
  'fare': {
    'finalFare': 200,
    'driverEarnings': 170,
    'commissionAmount': 30,
    'commissionPercent': 15,
    'outstandingAmount': 30,
    'tipAmount': 0,
    'collectCashAmount': 200,
    'paymentMethod': 'CASH',
    'paymentStatus': 'PAID',
  },
  'status': 'COMPLETED',
  'startedAt': '2026-09-26T10:00:00.000Z',
  'endedAt': '2026-09-26T10:22:00.000Z',
};

Future<void> _open(WidgetTester tester, Map<String, dynamic> ride) async {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      home: RideHistoryDetailsScreen(
        rideId: 'x',
        token: 't',
        previewRide: ride,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _expandEarnings(WidgetTester tester) async {
  await tester.tap(find.text('Your earnings'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the fare, trip stats and earnings', (tester) async {
    await _open(tester, _sampleRide());

    expect(find.text('Completed'), findsOneWidget);
    expect(find.text('RID-1727345678'), findsOneWidget);
    expect(find.text('₹200.00'), findsOneWidget);
    expect(find.text('8.5 km'), findsOneWidget);
    expect(find.text('22 min'), findsOneWidget);
    expect(find.text('Cash'), findsOneWidget);
    expect(find.text('₹170.00'), findsOneWidget);
    expect(find.text('Kukatpally'), findsOneWidget);
    expect(find.text('Hitech City'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaves out the customer, estimates and the wallet balance', (
    tester,
  ) async {
    await _open(tester, _sampleRide());
    await _expandEarnings(tester);

    for (final text in [
      'Suresh',
      '9876543210',
      '18 min',
      '₹450.00',
      'Tip',
    ]) {
      expect(find.text(text), findsNothing, reason: text);
    }
  });

  testWidgets('earnings breakdown is collapsed until tapped', (tester) async {
    await _open(tester, _sampleRide());

    expect(find.text('Commission (15%)'), findsNothing);

    await _expandEarnings(tester);
    expect(find.text('Ride fare'), findsOneWidget);
    expect(find.text('Commission (15%)'), findsOneWidget);
    expect(find.text('−₹30.00'), findsOneWidget);
    expect(
      find.text('₹30.00 commission will be deducted from your wallet'),
      findsOneWidget,
    );

    await _expandEarnings(tester);
    expect(find.text('Commission (15%)'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no wallet note once the commission is settled', (tester) async {
    final ride = _sampleRide()
      ..['outstandingAmount'] = 0
      ..['fare'] = {..._sampleRide()['fare'] as Map, 'outstandingAmount': 0};
    await _open(tester, ride);
    await _expandEarnings(tester);

    expect(find.textContaining('deducted from your wallet'), findsNothing);
  });

  testWidgets('duration is the actual one, not the estimate', (tester) async {
    await _open(tester, {..._sampleRide(), 'actualDuration': 25});

    expect(find.text('25 min'), findsOneWidget);
  });

  testWidgets('a zero distance reads 0 km', (tester) async {
    await _open(tester, {..._sampleRide(), 'distance': 0});

    expect(find.text('0 km'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a cancelled ride shows no earnings', (tester) async {
    await _open(tester, {
      ..._sampleRide(),
      'status': 'CANCELLED',
      'cancelledBy': 'CUSTOMER',
      'cancellationReason': 'Plans changed',
    });

    expect(find.text('Cancelled by Customer'), findsOneWidget);
    expect(find.text('Your earnings'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
