import 'package:flutter_test/flutter_test.dart';
import 'package:daily_tracker_app/data/services/google_calendar_service.dart';

void main() {
  test('PKCE S256 challenge = base64url(sha256(verifier)) without padding',
      () {
    // Reference value computed independently with Python hashlib.
    expect(
      GoogleCalendarService.pkceChallenge(
          'dBjftJeZ4CVP-mJ92IZnjOx1i4PpVPhXjsEr9aV2_lL-TestVerifier-0123456789'),
      'NjwxpeDQemnsbBdnuehVWzgmiiYqdMXWwpjTRzZQ1hc',
    );
  });

  test('state and verifier are URL-safe, long enough and not repeated', () {
    final a = GoogleCalendarService.oauthRandomToken(48);
    final b = GoogleCalendarService.oauthRandomToken(48);
    // RFC 7636: verifier 43..128 chars of [A-Za-z0-9-._~].
    expect(a.length, inInclusiveRange(43, 128));
    expect(RegExp(r'^[A-Za-z0-9\-_]+$').hasMatch(a), isTrue);
    expect(a, isNot(b));
    expect(GoogleCalendarService.oauthRandomToken(24).length, 32);
  });
}
