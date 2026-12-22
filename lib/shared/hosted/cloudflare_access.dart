import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:pinenacl/x25519.dart' as nacl;
import 'package:pointycastle/export.dart';
import 'package:url_launcher/url_launcher.dart';

import '../storage/secure_storage.dart';

/// A user-mediated Cloudflare Access session, separate from the Nostr identity.
/// Implements the same encrypted transfer protocol as cloudflared access login.
/// Only app-scoped JWTs are kept, never organization cookies or service tokens.
final cloudflareAccess = CloudflareAccess();

class CloudflareAccess {
  static const _storageKey = 'buzz_cloudflare_access_app_tokens';
  final _tokens = <String, String>{};
  final _agentsSupport = <String, bool>{};
  final sessionChanges = ValueNotifier<int>(0);
  Future<void>? _loaded;
  final _signIns = <String, Future<void>>{};
  final _cancelSignIns = <String, void Function()>{};

  static Uri? originFor(Uri uri) {
    if (uri.scheme != 'https' && uri.scheme != 'wss') return null;
    if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
    return Uri.parse(uri.replace(scheme: 'https').origin);
  }

  Future<void> _load() => _loaded ??= () async {
    try {
      final raw = await accountSecureStorage.read(key: _storageKey);
      if (raw == null) return;
      final saved = jsonDecode(raw) as Map<String, dynamic>;
      for (final entry in saved.entries) {
        if (entry.value is String &&
            originFor(Uri.parse(entry.key))?.origin == entry.key &&
            _usableUntil(entry.value as String) != null) {
          // Keep the expiry of a previously signed-in origin across cold
          // launches and other community sign-ins. headers() still refuses
          // expired credentials.
          _tokens[entry.key] = entry.value as String;
        }
      }
    } catch (_) {
      // Keychain may be unavailable before device unlock. Do not leak tokens.
      _loaded = null;
    }
  }();

  static DateTime? _usableUntil(String token) {
    try {
      final exp = _claims(token)['exp'] as int;
      // Match the safety margin used before attaching a token to a request.
      return DateTime.fromMillisecondsSinceEpoch(
        (exp - 15) * 1000,
        isUtc: true,
      );
    } catch (_) {
      return null;
    }
  }

  static bool _notExpired(String token) =>
      _usableUntil(token)?.isAfter(DateTime.now()) ?? false;

  /// Null means this origin has no known Access session, not that it expired.
  /// An expired session is retained for recovery UI but never sent to a relay.
  Future<DateTime?> sessionUsableUntil(Uri url) async {
    final origin = originFor(url);
    if (origin == null) return null;
    await _load();
    final token = _tokens[origin.origin];
    return token == null ? null : _usableUntil(token);
  }

  Future<Map<String, String>> headers(Uri url) async {
    final origin = originFor(url);
    if (origin == null) return {};
    await _load();
    final token = _tokens[origin.origin];
    if (token == null || !_notExpired(token)) return {};
    return {'Cf-Access-Token': token};
  }

  /// Attach a separate header, preserving NIP-98 Authorization. Never follow
  /// redirects with a bearer credential, not even to another HTTPS origin.
  Future<void> decorate(http.BaseRequest request) async {
    final access = await headers(request.url);
    if (access.isEmpty) return;
    request.headers.addAll(access);
    request.followRedirects = false;
  }

  bool hasAgentsSupport(String relayUrl) {
    final origin = originFor(Uri.parse(relayUrl));
    if (origin == null) return false;
    return _agentsSupport[origin.origin] == true;
  }

  Future<bool> probeAgentsSupport(String relayUrl) async {
    final origin = originFor(Uri.parse(relayUrl));
    if (origin == null) return false;
    final auth = await headers(origin);
    if (auth.isEmpty) {
      _agentsSupport[origin.origin] = false;
      return false;
    }
    final client = http.Client();
    try {
      final response = await _request(
        client,
        'GET',
        origin.resolve('/__buzz_access/agents/health'),
        headers: {...auth, 'X-Buzz-Identity-Request': 'native'},
      );
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        final ok = decoded is Map && decoded['ok'] == true;
        _agentsSupport[origin.origin] = ok;
        return ok;
      }
      _agentsSupport[origin.origin] = false;
      return false;
    } catch (_) {
      return _agentsSupport[origin.origin] == true;
    } finally {
      client.close();
    }
  }

  Future<Map<String, dynamic>> postAgents(
    String relayUrl,
    String action,
    Map<String, dynamic> body,
  ) async {
    final origin = originFor(Uri.parse(relayUrl));
    if (origin == null) {
      throw StateError('Invalid relay origin for agents.');
    }
    final auth = await headers(origin);
    if (auth.isEmpty) {
      throw StateError('Cloudflare Access session expired. Sign in again.');
    }
    final client = http.Client();
    try {
      final request =
          http.Request('POST', origin.resolve('/__buzz_access/agents/$action'))
            ..followRedirects = false
            ..headers.addAll({
              ...auth,
              'Content-Type': 'application/json',
              'X-Buzz-Identity-Request': 'native',
            })
            ..body = jsonEncode(body);
      final streamed = await client
          .send(request)
          .timeout(const Duration(seconds: 20));
      final response = await http.Response.fromStream(streamed);
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw StateError('Cloudflare Access authentication required.');
      }
      if (response.statusCode != 200) {
        String detail = 'HTTP ${response.statusCode}';
        try {
          final err = jsonDecode(response.body);
          if (err is Map && err['error'] is String) {
            detail = err['error'] as String;
          }
        } catch (_) {}
        throw StateError('Agent service rejected $action ($detail).');
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw StateError('Invalid response from agent service.');
      }
      return decoded;
    } finally {
      client.close();
    }
  }

  /// HEAD discovery uses no credentials and never follows an origin redirect.
  /// A relay not protected by Access simply has no metadata.
  Future<AccessApplication?> discover(String relay) async {
    final origin = originFor(Uri.parse(relay));
    if (origin == null) return null;
    final client = http.Client();
    try {
      final response = await _request(
        client,
        'HEAD',
        origin,
        headers: {
          'Cf-Access-Metadata-Request': 'true',
          'User-Agent': 'Buzz-Mobile',
        },
      );
      final token = response.headers['cf-access-metadata'];
      if (token == null) return null;
      final claims = _claims(token);
      final host = claims['auth_domain'];
      if (host is! String ||
          !RegExp(r'^[a-z0-9-]+\.cloudflareaccess\.com$').hasMatch(host)) {
        throw const FormatException(
          'Unrecognized Access authentication domain',
        );
      }
      final issuer = Uri.https(host);
      final keys = await _keys(client, issuer);
      _verify(token, keys);
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final iat = claims['iat'];
      final audience = claims['aud'];
      if (claims['hostname'] != origin.host ||
          claims['type'] != 'match' ||
          audience is! String ||
          audience.isEmpty ||
          iat is! int ||
          iat > now + 300 ||
          iat < now - 86400) {
        throw const FormatException('Invalid Access application metadata');
      }
      return AccessApplication(origin, issuer, audience);
    } finally {
      client.close();
    }
  }

  /// Call only from an explicit user action. Browser passkeys are supported
  /// without VPN, callback URI registration, or a secret built into the app.
  Future<void> signIn(
    AccessApplication application, {
    bool Function()? isCurrent,
  }) {
    final origin = application.origin.origin;
    return _signIns.putIfAbsent(
      origin,
      () => _signIn(application, isCurrent ?? () => true).whenComplete(() {
        _signIns.remove(origin);
        _cancelSignIns.remove(origin);
      }),
    );
  }

  /// Abort an in-flight Access sign-in for [application] so the UI can recover
  /// immediately instead of waiting for the long-poll timeout.
  void cancelSignIn(AccessApplication application) {
    _cancelSignIns[application.origin.origin]?.call();
  }

  Future<void> _signIn(
    AccessApplication application,
    bool Function() isCurrent,
  ) async {
    await _load();
    final origin = application.origin.origin;
    var cancelled = false;
    var restarted = false;
    var openedInApp = false;
    http.Client? activeClient;
    Completer<void>? sleepWake;

    void wakePoll({required bool cancel}) {
      if (cancel) {
        cancelled = true;
      } else {
        restarted = true;
      }
      activeClient?.close();
      activeClient = null;
      if (sleepWake != null && !sleepWake!.isCompleted) {
        sleepWake!.complete();
      }
    }

    _cancelSignIns[origin] = () => wakePoll(cancel: true);

    AppLifecycleListener? lifecycle;
    try {
      lifecycle = AppLifecycleListener(
        onResume: () {
          if (!cancelled) wakePoll(cancel: false);
        },
      );
    } catch (_) {
      // Non-Flutter or uninitialized binding environments skip lifecycle hooks.
    }

    bool active() => !cancelled && isCurrent();

    try {
      final secret = nacl.PrivateKey.generate();
      final id = base64Url.encode(secret.publicKey.asTypedList);
      final query = {'token': id, 'aud': application.audience};
      final redirect = application.origin.replace(queryParameters: query);
      final login = application.origin.replace(
        path: '/cdn-cgi/access/cli',
        queryParameters: {
          ...query,
          'redirect_url': redirect.toString(),
          'send_org_token': 'true',
          'edge_token_transfer': 'true',
          'close_interstitial': 'true',
        },
      );
      // Prefer SFSafariViewController / Chrome Custom Tabs so the app stays
      // alive while polling, supports passkeys, and can dismiss the sheet
      // automatically once the transfer token arrives.
      openedInApp = await launchUrl(login, mode: LaunchMode.inAppBrowserView);
      if (!openedInApp &&
          !await launchUrl(login, mode: LaunchMode.externalApplication)) {
        throw StateError('Could not open Access sign-in');
      }
      final expires = DateTime.now().add(const Duration(minutes: 10));
      final transfer = Uri.https('login.cloudflareaccess.org', '/transfer/$id');
      while (active() && DateTime.now().isBefore(expires)) {
        restarted = false;
        final pollClient = http.Client();
        activeClient = pollClient;
        http.Response response;
        try {
          response = await _request(
            pollClient,
            'GET',
            transfer,
            timeout: const Duration(seconds: 65),
          );
        } on TimeoutException {
          if (!active()) throw const AccessSignInCancelled();
          continue;
        } on http.ClientException {
          if (!active()) throw const AccessSignInCancelled();
          if (restarted) continue;
          // Backgrounding can reset an open socket; retry with a fresh client.
          await _interruptibleDelay(
            const Duration(seconds: 1),
            (c) => sleepWake = c,
          );
          continue;
        } on SocketException {
          if (!active()) throw const AccessSignInCancelled();
          if (restarted) continue;
          await _interruptibleDelay(
            const Duration(seconds: 1),
            (c) => sleepWake = c,
          );
          continue;
        } finally {
          if (identical(activeClient, pollClient)) activeClient = null;
          pollClient.close();
        }
        if (!active()) throw const AccessSignInCancelled();
        if (response.statusCode == 200) {
          final peer = response.headers['service-public-key'];
          if (peer == null) throw const FormatException('Missing transfer key');
          final encrypted = base64.decode(response.body.trim());
          if (encrypted.length < 40 || encrypted.length > 65536) {
            throw const FormatException('Invalid Access transfer');
          }
          final box = nacl.Box(
            myPrivateKey: secret,
            theirPublicKey: nacl.PublicKey(_decode(peer)),
          );
          final decrypted = box.decrypt(
            nacl.EncryptedMessage.fromList(encrypted),
          );
          final data =
              jsonDecode(utf8.decode(decrypted)) as Map<String, dynamic>;
          final token = data['app_token'] as String;
          final verifyClient = http.Client();
          activeClient = verifyClient;
          try {
            final keys = await _keys(verifyClient, application.issuer);
            _verify(token, keys);
          } finally {
            if (identical(activeClient, verifyClient)) activeClient = null;
            verifyClient.close();
          }
          final claims = _claims(token);
          final aud = claims['aud'];
          if (claims['iss'] != application.issuer.origin ||
              claims['type'] != 'app' ||
              (aud != application.audience &&
                  !(aud is List && aud.contains(application.audience))) ||
              !_notExpired(token)) {
            throw const FormatException('Invalid Access application token');
          }
          if (!active()) throw const AccessSignInCancelled();
          _tokens[origin] = token;
          sessionChanges.value++;
          await accountSecureStorage.write(
            key: _storageKey,
            value: jsonEncode(_tokens),
          );
          return;
        }
        if (response.statusCode >= 500) {
          throw StateError('Access sign-in service is unavailable');
        }
        await _interruptibleDelay(
          const Duration(seconds: 2),
          (c) => sleepWake = c,
        );
      }
      if (!active()) throw const AccessSignInCancelled();
      throw TimeoutException('Access sign-in expired');
    } finally {
      lifecycle?.dispose();
      activeClient?.close();
      activeClient = null;
      if (openedInApp) {
        try {
          await closeInAppWebView();
        } catch (_) {}
      }
    }
  }

  static Future<void> _interruptibleDelay(
    Duration duration,
    void Function(Completer<void>?) register,
  ) async {
    final completer = Completer<void>();
    register(completer);
    final timer = Timer(duration, () {
      if (!completer.isCompleted) completer.complete();
    });
    try {
      await completer.future;
    } finally {
      timer.cancel();
      register(null);
    }
  }

  /// Optional deployment feature. The origin can offer a single-user Nostr
  /// identity after Access authentication. Standard relays need not implement it.
  Future<String?> sharedIdentity(AccessApplication application) async {
    final client = http.Client();
    try {
      final url = application.origin.resolve('/__buzz_access/identity');
      final response = await _request(
        client,
        'POST',
        url,
        headers: {...await headers(url), 'X-Buzz-Identity-Request': 'native'},
      );
      if (response.statusCode == 404 || response.statusCode == 405) return null;
      if (response.statusCode != 200) {
        throw StateError('Could not retrieve community identity');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final nsec = data['nsec'];
      if (nsec is! String || !nsec.startsWith('nsec1') || nsec.length != 63) {
        throw const FormatException('Invalid community identity');
      }
      return nsec;
    } finally {
      client.close();
    }
  }

  static Future<http.Response> _request(
    http.Client client,
    String method,
    Uri url, {
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final request = http.Request(method, url)
      ..followRedirects = false
      ..headers.addAll(headers);
    final response = await client.send(request).timeout(timeout);
    // Bound untrusted discovery and transfer response data.
    final bytes = <int>[];
    await for (final chunk in response.stream.timeout(timeout)) {
      if (bytes.length + chunk.length > 65536) {
        throw const FormatException('Access response too large');
      }
      bytes.addAll(chunk);
    }
    return http.Response.bytes(
      bytes,
      response.statusCode,
      headers: response.headers,
    );
  }

  static Uint8List _decode(String value) =>
      Uint8List.fromList(base64Url.decode(base64Url.normalize(value)));

  static Map<String, dynamic> _claims(String token) {
    final parts = token.split('.');
    if (parts.length != 3 || token.length > 32768) {
      throw const FormatException('Invalid Access JWT');
    }
    return jsonDecode(utf8.decode(_decode(parts[1]))) as Map<String, dynamic>;
  }

  static Future<List<dynamic>> _keys(http.Client client, Uri issuer) async {
    final response = await _request(
      client,
      'GET',
      issuer.resolve('/cdn-cgi/access/certs'),
    );
    if (response.statusCode != 200) {
      throw StateError('Access signing keys unavailable');
    }
    return (jsonDecode(response.body) as Map<String, dynamic>)['keys'] as List;
  }

  static BigInt _integer(String value) => _decode(
    value,
  ).fold<BigInt>(BigInt.zero, (acc, byte) => (acc << 8) | BigInt.from(byte));

  static void _verify(String token, List<dynamic> keys) {
    _claims(token);
    final parts = token.split('.');
    final header =
        jsonDecode(utf8.decode(_decode(parts[0]))) as Map<String, dynamic>;
    if (header['alg'] != 'RS256' || header['kid'] is! String) {
      throw const FormatException('Unsupported Access signature');
    }
    for (final key in keys) {
      if (key is! Map || key['kid'] != header['kid'] || key['kty'] != 'RSA') {
        continue;
      }
      final signer = Signer('SHA-256/RSA')
        ..init(
          false,
          PublicKeyParameter<RSAPublicKey>(
            RSAPublicKey(
              _integer(key['n'] as String),
              _integer(key['e'] as String),
            ),
          ),
        );
      if (signer.verifySignature(
        Uint8List.fromList(utf8.encode('${parts[0]}.${parts[1]}')),
        RSASignature(_decode(parts[2])),
      )) {
        return;
      }
    }
    throw const FormatException('Access signature verification failed');
  }
}

class AccessSignInCancelled implements Exception {
  const AccessSignInCancelled();
}

class AccessApplication {
  const AccessApplication(this.origin, this.issuer, this.audience);
  final Uri origin;
  final Uri issuer;
  final String audience;
}
