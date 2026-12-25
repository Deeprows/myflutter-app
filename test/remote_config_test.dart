import 'package:flutter_test/flutter_test.dart';
import 'package:footbolive/services/remote_config.dart';

void main() {
  final config = RemoteConfig.instance;

  setUp(() => config.reset());

  group('RemoteConfig feature controls', () {
    test('missing feature flags preserve enabled defaults', () {
      expect(config.featureEnabled('liveTv'), isTrue);
      expect(config.featureEnabled('basketball'), isTrue);
      expect(config.featureEnabled('unknown'), isTrue);
    });

    test('valid remote flags enable and disable existing features', () {
      expect(config.apply('{"featureFlags":{"liveTv":false,"movies":false,"basketball":true}}'), isTrue);
      expect(config.featureEnabled('liveTv'), isFalse);
      expect(config.featureEnabled('movies'), isFalse);
      expect(config.featureEnabled('basketball'), isTrue);
      expect(config.featureEnabled('thread'), isTrue);
    });

    test('caller can choose a safe fallback for an unspecified flag', () {
      expect(config.featureEnabled('unknown', fallback: false), isFalse);
    });

    test('platform switches preserve defaults and accept overrides', () {
      expect(config.platformEnabled('android'), isTrue);
      expect(config.apply('{"platforms":{"android":false,"windows":true}}'), isTrue);
      expect(config.platformEnabled('android'), isFalse);
      expect(config.platformEnabled('windows'), isTrue);
      expect(config.platformEnabled('webReceiver'), isTrue);
    });

    test('malformed configuration does not replace the last valid flags', () {
      expect(config.apply('{"featureFlags":{"movies":false}}'), isTrue);
      expect(config.apply('{"featureFlags":[]}'), isFalse);
      expect(config.featureEnabled('movies'), isFalse);
    });
  });
}
