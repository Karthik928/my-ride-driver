import 'package:flutter_test/flutter_test.dart';
import 'package:my_ride_driver/widgets/support_ui.dart';

/// The Help & Support screen turns whatever number the backend publishes into
/// a dialable / WhatsApp-able link, so the normalising is worth pinning down.
void main() {
  group('supportDialDigits', () {
    test('prefixes the country code onto a bare 10-digit number', () {
      expect(supportDialDigits('9000000000'), '919000000000');
      expect(supportDialDigits('7659938647'), '917659938647');
    });

    test('strips formatting and the trunk prefix', () {
      expect(supportDialDigits('+91 90000 00000'), '919000000000');
      expect(supportDialDigits('09000000000'), '919000000000');
      expect(supportDialDigits('(765) 993-8647'), '917659938647');
    });

    test('leaves an already-prefixed number alone', () {
      expect(supportDialDigits('919000000000'), '919000000000');
    });

    test('is empty for a number with no digits', () {
      expect(supportDialDigits('not a number'), '');
    });
  });

  group('supportPhoneLabel', () {
    test('groups an Indian number', () {
      expect(supportPhoneLabel('9000000000'), '+91 90000 00000');
      expect(supportPhoneLabel('7659938647'), '+91 76599 38647');
    });

    test('falls back to the raw value when there is nothing to dial', () {
      expect(supportPhoneLabel('call us'), 'call us');
    });
  });

  group('contact URIs', () {
    test('tel: carries the full international number', () {
      expect(supportCallUri('9000000000').toString(), 'tel:+919000000000');
    });

    test('mailto: encodes the subject', () {
      final uri = supportEmailUri(
        'support@myride.example',
        subject: 'MyRide Driver Support',
      );

      expect(uri.scheme, 'mailto');
      expect(uri.path, 'support@myride.example');
      expect(uri.queryParameters['subject'], 'MyRide Driver Support');
    });

    test('wa.me link uses the country-coded number', () {
      final uri = supportWhatsAppUri('7659938647', message: 'Hi there');

      expect(uri.host, 'wa.me');
      expect(uri.path, '/917659938647');
      expect(uri.queryParameters['text'], 'Hi there');
    });

    test('wa.me link omits an empty message', () {
      expect(
        supportWhatsAppUri('7659938647').toString(),
        'https://wa.me/917659938647',
      );
    });
  });
}
