import 'dart:convert';

import 'package:buzz/shared/hosted/cloudflare_access.dart';
import 'package:buzz/shared/hosted/cloudflare_access_expiry.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_journey.dart';

const _general = '11111111-1111-4111-8111-111111111111';

void main() {
  testWidgets('expired Access offers sign-in without hiding conversations', (
    tester,
  ) async {
    final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 60;
    final payload = base64Url.encode(utf8.encode(jsonEncode({'exp': exp})));
    FlutterSecureStorage.setMockInitialValues({
      'buzz_cloudflare_access_app_tokens': jsonEncode({
        'https://relay.test': 'e30.$payload.test',
      }),
    });
    final app = await AppJourney.start(
      tester,
      channels: {_general: 'general'},
      overrides: [
        cloudflareAccessProvider.overrideWithValue(CloudflareAccess()),
      ],
    );
    app.teammatePosts(_general, 'Read while disconnected');
    await app.openTab('Messages');
    await app.tapText('general');
    app.expectSees([
      'Read while disconnected',
      'Cloudflare Access session expired',
      'Sign in again',
    ]);
    // An unavailable discovery endpoint must leave recovery available.
    await app.tapText('Sign in again');
    await app.settle(const Duration(seconds: 5));
    app.expectSees([
      'Read while disconnected',
      'Cloudflare Access session expired',
      'Sign in again',
    ]);
    await app.quit();
  });
}
