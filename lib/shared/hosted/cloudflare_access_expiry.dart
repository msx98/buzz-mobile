import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'cloudflare_access.dart';

final cloudflareAccessProvider = Provider<CloudflareAccess>(
  (ref) => cloudflareAccess,
);

/// Observe the active origin's known session without making network requests.
/// One deadline timer and foreground checks cover expiry during use, sleep,
/// and cold startup. Unknown origins retain their normal connection behavior.
bool useCloudflareAccessExpired(CloudflareAccess access, String relay) {
  final version = useListenable(access.sessionChanges).value;
  final resumes = useState(0);
  final ticks = useState(0);
  useEffect(() {
    final lifecycle = AppLifecycleListener(onResume: () => resumes.value++);
    return lifecycle.dispose;
  }, [access, relay]);

  final expiry = useFuture(
    useMemoized(() {
      final uri = Uri.tryParse(relay);
      return uri == null
          ? Future<DateTime?>.value()
          : access.sessionUsableUntil(uri);
    }, [access, relay, version, resumes.value]),
    preserveState: false,
  ).data;
  final expired = expiry != null && !expiry.isAfter(DateTime.now());
  useEffect(() {
    if (expiry == null || expired) return null;
    final timer = Timer(expiry.difference(DateTime.now()), () {
      ticks.value++;
    });
    return timer.cancel;
  }, [expiry, expired]);
  return expired;
}
