import 'package:flutter_test/flutter_test.dart';
import 'package:footbolive/models/push_target.dart';

void main() {
  group('PushTarget subscription routing', () {
    test('accepts Decoder activation notifications', () {
      final target = PushTarget.fromData({
        'type': 'subscription',
        'kind': 'decoder_activated',
      });

      expect(target, isNotNull);
      expect(target!.kind, 'subscription');
      expect(target.hasItem, isFalse);
    });

    test('continues accepting existing notification types', () {
      expect(PushTarget.fromData({'type': 'kickoff'})?.kind, 'kickoff');
      expect(PushTarget.fromData({'type': 'highlights'})?.kind, 'highlights');
      expect(PushTarget.fromData({'type': 'movies'})?.kind, 'movies');
      expect(PushTarget.fromData({'type': 'social'})?.kind, 'social');
    });

    test('ignores unsupported notification types', () {
      expect(PushTarget.fromData({'type': 'unknown'}), isNull);
    });
  });
}
