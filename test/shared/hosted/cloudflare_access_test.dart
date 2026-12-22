import 'dart:convert';

import 'package:buzz/shared/hosted/cloudflare_access.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'expired sessions remain identifiable without sending credentials',
    () async {
      final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 3600;
      final payload = base64Url.encode(utf8.encode(jsonEncode({'exp': exp})));
      final token = 'e30.$payload.test';
      FlutterSecureStorage.setMockInitialValues({
        'buzz_cloudflare_access_app_tokens': jsonEncode({
          'https://relay.example.org': token,
        }),
      });
      final access = CloudflareAccess();
      final relay = Uri.parse('wss://relay.example.org');

      expect(
        await access.sessionUsableUntil(relay),
        DateTime.fromMillisecondsSinceEpoch((exp - 15) * 1000, isUtc: true),
      );
      expect(await access.headers(relay), isEmpty);
      expect(
        await access.sessionUsableUntil(Uri.parse('https://other.example.org')),
        isNull,
      );
    },
  );

  test(
    'Access credentials stay on the authenticated HTTPS/WSS origin',
    () async {
      final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
      final payload = base64Url.encode(utf8.encode(jsonEncode({'exp': exp})));
      final token = 'e30.$payload.test';
      FlutterSecureStorage.setMockInitialValues({
        'buzz_cloudflare_access_app_tokens': jsonEncode({
          'https://relay.example.org': token,
        }),
      });
      final access = CloudflareAccess();

      final request = http.Request(
        'POST',
        Uri.parse('https://relay.example.org/query'),
      )..headers['Authorization'] = 'Nostr example';
      await access.decorate(request);
      expect(request.headers['Cf-Access-Token'], token);
      expect(request.headers['Authorization'], 'Nostr example');
      expect(request.followRedirects, isFalse);
      expect(await access.headers(Uri.parse('wss://relay.example.org/')), {
        'Cf-Access-Token': token,
      });

      for (final url in [
        'https://evil.example.org',
        'https://relay.example.org.evil.example.org',
        'https://relay.example.org:444',
        'http://relay.example.org',
        'ws://relay.example.org',
      ]) {
        final unrelated = http.Request('GET', Uri.parse(url));
        await access.decorate(unrelated);
        expect(unrelated.headers['Cf-Access-Token'], isNull, reason: url);
        expect(unrelated.followRedirects, isTrue, reason: url);
      }
    },
  );
}
