import 'package:flutter_test/flutter_test.dart';
import 'package:holo_alarm/screens/settings_screen.dart' show privacyPolicyUrl;
import 'package:holo_alarm/services/launch_handler.dart';

void main() {
  group('isSafeExternalUrl', () {
    test('allows https links the app opens', () {
      expect(isSafeExternalUrl('https://www.youtube.com/watch?v=dQw4w9WgXcQ'), isTrue);
      expect(isSafeExternalUrl('https://www.youtube.com/'), isTrue); // test alarm
      expect(isSafeExternalUrl('https://x.com/post/1'), isTrue); // placeholder link
      expect(isSafeExternalUrl('  https://x.com/post/1  '), isTrue); // stray spaces
      expect(isSafeExternalUrl(privacyPolicyUrl), isTrue); // Settings → About link
    });

    test('blocks every other scheme', () {
      for (final url in [
        'http://example.com', // not encrypted
        'intent://scan/#Intent;scheme=zxing;package=com.example;end',
        'file:///data/data/dev.holoalarm.holo_alarm/shared_prefs/x.xml',
        'javascript:alert(1)',
        'content://com.android.contacts/contacts',
        'market://details?id=com.example',
        'tel:123',
      ]) {
        expect(isSafeExternalUrl(url), isFalse, reason: url);
      }
    });

    test('blocks malformed or host-less links', () {
      expect(isSafeExternalUrl(''), isFalse);
      expect(isSafeExternalUrl('https://'), isFalse);
      expect(isSafeExternalUrl('youtube.com/watch?v=x'), isFalse); // no scheme
      expect(isSafeExternalUrl('https:///path-only'), isFalse);
    });
  });
}
