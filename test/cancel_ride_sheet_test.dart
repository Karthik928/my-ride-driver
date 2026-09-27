import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_ride_driver/constants/cancel_reasons.dart';
import 'package:my_ride_driver/core/api_exception.dart';
import 'package:my_ride_driver/widgets/cancel_ride_sheet.dart';

/// Wider than a 360 phone only because the test font draws every glyph a full
/// em wide; see ride_request_dialog_test.dart.
const _phone = Size(430, 900);

/// Opens the sheet from a host screen. [result] receives what the sheet
/// resolves to once it closes.
Future<void> _open(
  WidgetTester tester, {
  required Future<void> Function(String reason) onConfirm,
  required ValueSetter<bool> result,
}) async {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async =>
                  result(await showCancelRideSheet(context, onConfirm: onConfirm)),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String option) async {
  await tester.ensureVisible(find.text(option));
  await tester.pumpAndSettle();
  await tester.tap(find.text(option));
  await tester.pumpAndSettle();
}

/// By type, not label: the label swaps for a spinner while the request runs.
Finder get _confirmButton => find.descendant(
  of: find.byType(CancelRideSheet),
  matching: find.byType(ElevatedButton),
);

bool _confirmEnabled(WidgetTester tester) =>
    tester.widget<ElevatedButton>(_confirmButton).onPressed != null;

Future<void> _confirm(WidgetTester tester) async {
  await tester.tap(_confirmButton);
  await tester.pump();
}

void main() {
  group('canDriverCancelRide', () {
    test('allows a ride that is accepted but not started', () {
      for (final status in ['ACCEPTED', 'ARRIVED', 'ASSIGNED', 'SEARCHING']) {
        expect(canDriverCancelRide({'status': status}), isTrue, reason: status);
      }
      // The offer map handed over on accept often carries no status at all.
      expect(canDriverCancelRide({'_id': 'r1'}), isTrue);
      expect(canDriverCancelRide({'status': 'ARRIVED', 'startedAt': null}), isTrue);
    });

    test('refuses a ride whose trip has started or ended', () {
      for (final status in [
        'ONGOING',
        'IN_PROGRESS',
        'STARTED',
        'COMPLETED',
        'CANCELLED',
      ]) {
        expect(canDriverCancelRide({'status': status}), isFalse, reason: status);
      }
      expect(
        canDriverCancelRide({'status': 'ARRIVED', 'pickupStatus': 'PICKED_UP'}),
        isFalse,
      );
      expect(
        canDriverCancelRide({
          'status': 'ARRIVED',
          'startedAt': '2026-09-26T10:15:00.000Z',
        }),
        isFalse,
      );
      expect(canDriverCancelRide(null), isFalse);
    });
  });

  testWidgets('lists every reason and needs one before confirming', (
    tester,
  ) async {
    await _open(tester, onConfirm: (_) async {}, result: (_) {});

    for (final option in DriverCancelReasons.all) {
      expect(find.text(option), findsOneWidget, reason: option);
    }
    expect(_confirmEnabled(tester), isFalse);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('sends a preset reason exactly as written', (tester) async {
    final sent = <String>[];
    bool? closedWith;
    await _open(
      tester,
      onConfirm: (reason) async => sent.add(reason),
      result: (value) => closedWith = value,
    );

    await _choose(tester, 'Vehicle issue / breakdown');
    expect(_confirmEnabled(tester), isTrue);

    await _confirm(tester);
    await tester.pumpAndSettle();

    expect(sent, ['Vehicle issue / breakdown']);
    expect(closedWith, isTrue);
    expect(find.byType(CancelRideSheet), findsNothing);
  });

  testWidgets('"Other" needs text, and sends the text instead of the label', (
    tester,
  ) async {
    final sent = <String>[];
    await _open(
      tester,
      onConfirm: (reason) async => sent.add(reason),
      result: (_) {},
    );

    await _choose(tester, DriverCancelReasons.other);
    expect(find.byType(TextField), findsOneWidget);
    expect(_confirmEnabled(tester), isFalse);

    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    expect(_confirmEnabled(tester), isFalse);

    await tester.enterText(find.byType(TextField), '  Rider changed the drop  ');
    await tester.pump();
    expect(_confirmEnabled(tester), isTrue);

    await _confirm(tester);
    await tester.pumpAndSettle();
    expect(sent, ['Rider changed the drop']);
  });

  testWidgets('holds the sheet open with a spinner while the request runs', (
    tester,
  ) async {
    final request = Completer<void>();
    bool? closedWith;
    await _open(
      tester,
      onConfirm: (_) => request.future,
      result: (value) => closedWith = value,
    );

    await _choose(tester, 'Personal emergency');
    await _confirm(tester);

    expect(
      find.descendant(
        of: _confirmButton,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    expect(_confirmEnabled(tester), isFalse);
    final keep = find.widgetWithText(OutlinedButton, 'Keep Ride');
    expect(tester.widget<OutlinedButton>(keep).onPressed, isNull);

    // Neither the system back button nor a fling can close it mid-request.
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.fling(keep, const Offset(0, 600), 2500);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(CancelRideSheet), findsOneWidget);
    expect(closedWith, isNull);

    request.complete();
    await tester.pumpAndSettle();
    expect(closedWith, isTrue);
  });

  testWidgets('on failure shows the error and keeps the reason for a retry', (
    tester,
  ) async {
    var attempts = 0;
    final sent = <String>[];
    bool? closedWith;
    await _open(
      tester,
      onConfirm: (reason) async {
        attempts++;
        sent.add(reason);
        if (attempts == 1) {
          throw const RequestFailedException('Ride has already started');
        }
      },
      result: (value) => closedWith = value,
    );

    await _choose(tester, 'Customer not at pickup location');
    await _confirm(tester);
    await tester.pumpAndSettle();

    expect(find.byType(CancelRideSheet), findsOneWidget);
    expect(find.text('Ride has already started'), findsOneWidget);
    expect(closedWith, isNull);
    // Still selected, so one tap retries.
    expect(_confirmEnabled(tester), isTrue);
    expect(find.byIcon(Icons.radio_button_checked_rounded), findsOneWidget);

    await _confirm(tester);
    await tester.pumpAndSettle();

    expect(sent, [
      'Customer not at pickup location',
      'Customer not at pickup location',
    ]);
    expect(closedWith, isTrue);
  });

  testWidgets('can still be swiped away when nothing is in flight', (
    tester,
  ) async {
    bool? closedWith;
    await _open(
      tester,
      onConfirm: (_) async {},
      result: (value) => closedWith = value,
    );

    await tester.fling(
      find.widgetWithText(OutlinedButton, 'Keep Ride'),
      const Offset(0, 600),
      2500,
    );
    await tester.pumpAndSettle();

    expect(find.byType(CancelRideSheet), findsNothing);
    expect(closedWith, isFalse);
  });

  testWidgets('Keep Ride closes the sheet without cancelling', (tester) async {
    var called = false;
    bool? closedWith;
    await _open(
      tester,
      onConfirm: (_) async => called = true,
      result: (value) => closedWith = value,
    );

    await _choose(tester, 'Personal emergency');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Keep Ride'));
    await tester.pumpAndSettle();

    expect(called, isFalse);
    expect(closedWith, isFalse);
  });
}
