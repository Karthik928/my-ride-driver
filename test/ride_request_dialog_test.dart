import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_ride_driver/screens/driver_dashboard_screen.dart';

import 'fixtures/sample_ride.dart';

/// A small phone's height, in logical pixels.
///
/// The width is wider than such a phone's 360 only because of the test font,
/// which draws every glyph a full em wide: at 360 the dialog's existing
/// Accept / Reject labels overflow their buttons for single-pickup rides too,
/// which Roboto on a device does not. The same font wraps addresses onto far
/// more lines than Roboto would, so the height checks below are stricter than
/// a real 360 x 640 screen, not looser.
const _phone = Size(430, 640);

/// Opens the ride request the way the dashboard does — through showDialog —
/// with the addresses the dashboard would have reverse-geocoded.
Future<void> _openRequest(
  WidgetTester tester,
  Map<String, dynamic> ride,
) async {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final countdown = ValueNotifier<int>(60);
  final running = ValueNotifier<bool>(false);
  addTearDown(countdown.dispose);
  addTearDown(running.dispose);

  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                barrierDismissible: false,
                builder: (_) => RideRequestDialog(
                  ride: ride,
                  countdownNotifier: countdown,
                  actionRunningNotifier: running,
                  onAccept: () {},
                  onReject: () {},
                  getPlaceText: (point, {required fallback}) => fallback,
                  resolvedPickup:
                      'G9V7+PP8, Bachupally, Hyderabad, Telangana 500090, India',
                  resolvedDrop:
                      '2, Hitech City Rd, Patrika Nagar, Madhapur, Hyderabad, '
                      'Telangana 500081, India',
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

double _top(WidgetTester tester, Finder finder) =>
    tester.getTopLeft(finder).dy;

void main() {
  group('multi-pickup ride request', () {
    testWidgets('tags the ride and lists Pickup 1, Pickup 2, then the drop', (
      tester,
    ) async {
      await _openRequest(tester, sampleMultiPickupRide());

      expect(find.text('2 PICKUPS'), findsOneWidget);

      final pickup1 = find.text('PICKUP 1');
      final pickup2 = find.text('PICKUP 2');
      final drop = find.text('DROP-OFF');
      expect(pickup1, findsOneWidget);
      expect(pickup2, findsOneWidget);
      expect(drop, findsOneWidget);
      expect(_top(tester, pickup1), lessThan(_top(tester, pickup2)));
      expect(_top(tester, pickup2), lessThan(_top(tester, drop)));

      // The second pickup prints the address the rider chose, held to two
      // lines — it runs to about 150 characters.
      final secondAddress = find.textContaining('JNTU College');
      expect(secondAddress, findsOneWidget);
      expect(tester.widget<Text>(secondAddress).maxLines, 2);
      expect(
        tester.widget<Text>(secondAddress).overflow,
        TextOverflow.ellipsis,
      );
      expect(_top(tester, pickup2), lessThan(_top(tester, secondAddress)));
      expect(_top(tester, secondAddress), lessThan(_top(tester, drop)));
    });

    testWidgets('keeps Accept and Reject on screen without scrolling', (
      tester,
    ) async {
      await _openRequest(tester, sampleMultiPickupRide());

      for (final label in ['Accept', 'Reject']) {
        final button = find.text(label);
        expect(button.hitTestable(), findsOneWidget, reason: label);
        expect(
          tester.getRect(button).bottom,
          lessThanOrEqualTo(_phone.height),
          reason: label,
        );
        // Pinned below the scroll area rather than at the end of it.
        expect(
          find.descendant(
            of: find.byType(SingleChildScrollView),
            matching: button,
          ),
          findsNothing,
          reason: label,
        );
      }
    });
  });

  group('single-pickup ride request', () {
    testWidgets('shows no tag and no extra row', (tester) async {
      await _openRequest(tester, sampleSinglePickupRide());

      expect(find.textContaining('PICKUPS'), findsNothing);
      expect(find.text('PICKUP'), findsOneWidget);
      expect(find.text('PICKUP 1'), findsNothing);
      expect(find.text('PICKUP 2'), findsNothing);
      expect(find.textContaining('JNTU College'), findsNothing);
      expect(find.text('Passenger pickup point'), findsOneWidget);
      expect(find.text('Destination'), findsOneWidget);
    });

    testWidgets('keeps its buttons where they always were', (tester) async {
      await _openRequest(tester, sampleSinglePickupRide());

      expect(
        find.descendant(
          of: find.byType(SingleChildScrollView),
          matching: find.text('Accept'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a parcel ride with extra points is still pickup then drop', (
      tester,
    ) async {
      await _openRequest(
        tester,
        sampleMultiPickupRide()..['category'] = 'PARCEL',
      );

      expect(find.textContaining('PICKUPS'), findsNothing);
      expect(find.text('PICKUP 2'), findsNothing);
      expect(find.text('Collect the package here'), findsOneWidget);
    });
  });
}
