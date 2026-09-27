import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_ride_driver/widgets/onboarding_ui.dart';

/// The wizard steps keep the tall navy header; screens that have no progress
/// dots to show opt into [OnboardingScaffold.compact] and get an AppBar.
void main() {
  Widget host({required bool compact, bool showBack = true}) => MaterialApp(
    home: OnboardingScaffold(
      title: 'Verification Status',
      subtitle: 'We are reviewing your documents',
      step: compact ? 0 : 2,
      showBack: showBack,
      compact: compact,
      children: const [Text('BODY')],
    ),
  );

  testWidgets('compact mode uses an AppBar and keeps the subtitle', (
    tester,
  ) async {
    await tester.pumpWidget(host(compact: true));

    expect(find.byType(AppBar), findsOneWidget);
    expect(find.text('Verification Status'), findsOneWidget);
    expect(find.text('We are reviewing your documents'), findsOneWidget);
    expect(find.text('BODY'), findsOneWidget);
    expect(find.byType(OnboardingStepDots), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact header is far shorter than the full one', (
    tester,
  ) async {
    await tester.pumpWidget(host(compact: false));
    final fullBodyTop = tester.getTopLeft(find.text('BODY')).dy;

    await tester.pumpWidget(host(compact: true));
    final compactBodyTop = tester.getTopLeft(find.text('BODY')).dy;

    expect(compactBodyTop, lessThan(fullBodyTop));
  });

  testWidgets('compact mode drops the back button when asked', (tester) async {
    await tester.pumpWidget(host(compact: true, showBack: false));

    expect(find.byIcon(Icons.arrow_back_ios_new_rounded), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
