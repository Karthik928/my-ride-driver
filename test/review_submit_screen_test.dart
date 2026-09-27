import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_ride_driver/models/auth_models.dart';
import 'package:my_ride_driver/models/picked_file.dart';
import 'package:my_ride_driver/screens/review_submit_screen.dart';

DriverRegistrationDraft buildDraft({bool withSelfie = true}) {
  const file = PickedFileInfo(path: '', name: 'image_picker_ABCDEF.jpg');
  return DriverRegistrationDraft(
    phone: '9876543221',
    token: 'TOKEN',
    name: 'Ramesh Kumar Venkataraman',
    gender: 'MALE',
    email: 'flutteraisubsriptions@gmail.com',
    cityId: 'CITY',
    cityName: 'Hyderabad',
    documents: {for (final f in kRegistrationDocumentFields) f: file},
    vehicleTypeId: 'TYPE',
    vehicleTypeName: 'Auto Rickshaw',
    vehicleNumber: 'TS 09 AB 1234',
    modelName: 'Bajaj Compact 4S',
    modelColor: 'Yellow-Green',
    acceptsParcel: true,
    acceptsIntercity: true,
    passengerPreference: 'BOTH',
    selfie: withSelfie ? file : null,
  );
}

void main() {
  setUp(() => DriverRegistrationSession.draft = buildDraft());
  tearDown(() => DriverRegistrationSession.clear());

  test('the selfie is sent as both the KYC selfie and the avatar', () {
    final draft = buildDraft();
    final files = draft.allFiles;

    // The driver only poses once, but the API still expects both fields.
    expect(files['selfie'], isNotNull);
    expect(files['profileImage'], same(files['selfie']));
    expect(files.length, kRegistrationDocumentFields.length + 2);
  });

  test('a missing selfie is the only thing that reports a missing photo', () {
    final draft = buildDraft(withSelfie: false);

    expect(draft.missingFields, contains('selfie'));
    expect(draft.missingFields, isNot(contains('profile photo')));
    expect(draft.allFiles.containsKey('profileImage'), isFalse);
  });

  Future<void> pumpAt(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: ReviewSubmitScreen()));
    await tester.pump();
  }

  testWidgets('renders every value on one line at 360dp', (tester) async {
    await pumpAt(tester, const Size(360, 800));
    expect(tester.takeException(), isNull);

    for (final value in [
      'Ramesh Kumar Venkataraman',
      '+91 9876543221',
      'Male',
      'Hyderabad',
      'flutteraisubsriptions@gmail.com',
    ]) {
      // .last: the driver's name also appears on the summary card above.
      final text = tester.widget<Text>(find.text(value).last);
      expect(text.maxLines, 1, reason: '$value should not wrap');
    }
  });

  testWidgets('vehicle values survive a narrow screen', (tester) async {
    await pumpAt(tester, const Size(320, 800));
    expect(tester.takeException(), isNull);

    await tester.dragUntilVisible(
      find.text('Bajaj Compact 4S'),
      find.byType(SingleChildScrollView),
      const Offset(0, -120),
    );
    expect(find.text('TS 09 AB 1234'), findsOneWidget);
    expect(find.text('Yellow-Green'), findsOneWidget);
    expect(find.text('All passengers'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('document rows show status, not picker filenames', (
    tester,
  ) async {
    await pumpAt(tester, const Size(360, 800));

    await tester.dragUntilVisible(
      find.text('Driving License'),
      find.byType(SingleChildScrollView),
      const Offset(0, -120),
    );

    expect(find.text('image_picker_ABCDEF.jpg'), findsNothing);
    expect(find.text('Ready to upload'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
