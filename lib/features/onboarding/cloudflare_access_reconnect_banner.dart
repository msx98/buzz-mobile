import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../shared/hosted/cloudflare_access.dart';
import '../../shared/hosted/cloudflare_access_expiry.dart';
import '../../shared/relay/relay_provider.dart';
import '../../shared/relay/relay_session.dart';
import '../../shared/widgets/buzz_toast.dart';

/// Keeps the signed-in workspace available while its Access session expires.
class CloudflareAccessReconnectBanner extends ConsumerWidget {
  const CloudflareAccessReconnectBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final relay = ref.watch(relayConfigProvider.select((c) => c.baseUrl));
    return _AccessBanner(
      key: ValueKey(relay),
      relay: relay,
      access: ref.watch(cloudflareAccessProvider),
    );
  }
}

class _AccessBanner extends HookConsumerWidget {
  const _AccessBanner({super.key, required this.relay, required this.access});

  final String relay;
  final CloudflareAccess access;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expired = useCloudflareAccessExpired(access, relay);
    final signingIn = useState(false);
    final attempt = useRef<Object?>(null);
    final application = useRef<AccessApplication?>(null);

    void abandon() {
      attempt.value = null;
      final active = application.value;
      application.value = null;
      if (active != null) access.cancelSignIn(active);
    }

    useEffect(() => abandon, [access, relay]);

    Future<void> renew() async {
      if (signingIn.value) return;
      final owner = Object();
      attempt.value = owner;
      signingIn.value = true;
      bool current() =>
          context.mounted &&
          identical(owner, attempt.value) &&
          ref.read(relayConfigProvider).baseUrl == relay;
      try {
        final discovered = await access.discover(relay);
        if (!current()) return;
        if (discovered == null) {
          throw StateError('Cloudflare Access discovery unavailable');
        }
        application.value = discovered;
        await access.signIn(discovered, isCurrent: current);
        if (!current()) return;
        unawaited(ref.read(relaySessionProvider.notifier).reconnect());
        showBuzzToast(context, 'Cloudflare Access signed in');
      } on AccessSignInCancelled {
        // The browser or the user cancelled. Leave the expired state visible.
      } catch (_) {
        if (current()) {
          showBuzzToast(
            context,
            'Access sign-in failed. Try again.',
            kind: ToastKind.error,
          );
        }
      } finally {
        if (current()) {
          abandon();
          signingIn.value = false;
        }
      }
    }

    if (!expired && !signingIn.value) return const SizedBox.shrink();
    return ReconnectCapsule(
      message: signingIn.value
          ? 'Finish Access sign-in in your browser'
          : 'Cloudflare Access session expired',
      actionLabel: signingIn.value ? 'Cancel' : 'Sign in again',
      destructiveAction: signingIn.value,
      onSignIn: signingIn.value
          ? () {
              abandon();
              signingIn.value = false;
            }
          : () => unawaited(renew()),
    );
  }
}
