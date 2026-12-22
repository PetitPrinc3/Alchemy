import 'package:alchemy/api/lastfm.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('signs parameters sorted by key, followed by the secret', () {
    final signed = LastFm.sign({
      'username': 'alice',
      'method': 'auth.getMobileSession',
      'api_key': 'KEY',
    }, 'SECRET');

    // md5('api_keyKEYmethodauth.getMobileSessionusernamealiceSECRET')
    expect(signed['api_sig'], '919354ccdc2957bbbf55d715d546a175');
    expect(signed['username'], 'alice');
  });
}
