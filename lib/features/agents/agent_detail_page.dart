import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../shared/agents/owned_agent_directory.dart';
import '../../shared/agents/remote_agents.dart';
import '../../shared/community/community_provider.dart';
import '../../shared/identity_names/identity_names_provider.dart';
import '../../shared/profile/user_cache_provider.dart';
import '../../shared/theme/theme.dart';
import '../../shared/widgets/avatar_image.dart';
import '../../shared/widgets/avatar_shape.dart';
import '../channels/channel.dart';
import '../channels/channel_management_actions.dart';
import 'agent_identity_sections.dart';
import 'agent_thoughts_section.dart';
import 'bestie_agent_action.dart';
import 'delete_agent_action.dart';
import 'remote_agent_model_control.dart';

/// Dedicated per-agent page with Overview, Schedule (activity & priority),
/// History, and Settings tabs.
class AgentDetailPage extends HookConsumerWidget {
  const AgentDetailPage({
    required this.pubkey,
    required this.controller,
    this.onOpenChannel,
    this.embedded = false,
    this.contentPadding = EdgeInsets.zero,
    super.key,
  });

  final String pubkey;
  final RemoteAgentController controller;
  final ValueChanged<Channel>? onOpenChannel;
  final bool embedded;
  final EdgeInsets contentPadding;

  static int _asInt(Object? raw, int fallback) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw) ?? fallback;
    return fallback;
  }

  static double _asDouble(Object? raw, double fallback) {
    if (raw is double) return raw;
    if (raw is num) return raw.toDouble();
    if (raw is String) return double.tryParse(raw) ?? fallback;
    return fallback;
  }

  static String _policyLabel(Map<String, dynamic> activity) {
    final mode = (activity['mode'] as String?)?.toLowerCase() ?? 'continuous';
    switch (mode) {
      case 'on_demand':
        return 'On demand';
      case 'periodic':
        final sec = _asInt(activity['interval_sec'], 1800);
        if (sec >= 3600 && sec % 3600 == 0) {
          final h = sec ~/ 3600;
          return 'Periodic · ${h}h';
        }
        return 'Periodic · ${(sec / 60).round()}m';
      case 'duty_cycle':
        final pct = (_asDouble(activity['duty_cycle'], 0.25) * 100).round();
        return 'Duty cycle · $pct%';
      default:
        return 'Continuous';
    }
  }

  static String _priorityLabel(int priority) {
    if (priority == 0) return 'Low (0)';
    if (priority == 50) return 'Normal (50)';
    if (priority == 100) return 'High (100)';
    return 'Custom ($priority)';
  }

  static String _formatRelativeTime(int tsSec) {
    if (tsSec <= 0) return '';
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final diff = (nowSec - tsSec).clamp(0, 1 << 30);
    if (diff < 60) return 'Just now';
    if (diff < 3600) return '${diff ~/ 60} min ago';
    if (diff < 86400) return '${diff ~/ 3600}h ago';
    return '${diff ~/ 86400}d ago';
  }

  static String _formatElapsed(int startedAtSec) {
    if (startedAtSec <= 0) return '';
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final diff = (nowSec - startedAtSec).clamp(0, 1 << 30);
    if (diff < 60) return 'Running for ${diff}s';
    final mins = diff ~/ 60;
    return 'Running for $mins ${mins == 1 ? 'minute' : 'minutes'}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    useListenable(controller);
    useListenable(controller.account.subjectChanges);

    final selectedTab = useState<int>(0);
    final openingDm = useState<bool>(false);

    final community = ref.watch(activeCommunityProvider).asData?.value;
    final names = ref.watch(identityNamesProvider);
    final profiles = ref.watch(userCacheProvider);
    final directoryAvatar = ref
        .watch(ownedAgentDirectoryProvider)
        .asData
        ?.value
        .where((entry) => entry.pubkey == pubkey)
        .firstOrNull
        ?.avatarUrl;

    final name = names.labelFor(pubkey);
    final avatarUrl = profiles[pubkey]?.avatarUrl ?? directoryAvatar;

    final remoteRow = controller.agents
        .where((agent) => agent['agent_pubkey'] == pubkey)
        .firstOrNull;
    final isRemote = remoteRow != null;
    final canEditRemote =
        isRemote &&
        community != null &&
        community.pubkey != null &&
        controller.owner == community.pubkey;

    final modelId = (remoteRow?['model_id'] as String?)?.trim();
    final modelLabel = (modelId != null && modelId.isNotEmpty)
        ? modelId.split('/').last
        : (isRemote ? 'Remote model' : 'Desktop');

    final activityMap = remoteRow?['activity'] is Map
        ? Map<String, dynamic>.from(remoteRow!['activity'] as Map)
        : const <String, dynamic>{};
    final stateMap = remoteRow?['activity_state'] is Map
        ? Map<String, dynamic>.from(remoteRow!['activity_state'] as Map)
        : const <String, dynamic>{};

    final liveState = (stateMap['state'] as String?)?.toLowerCase() ?? 'idle';
    final liveSummary = (stateMap['summary'] as String?)?.trim() ?? '';
    final liveStartedAt = _asInt(stateMap['started_at'], 0);
    final priority = _asInt(activityMap['priority'], 50);

    final recentRaw = stateMap['recent_activity'];
    final recentEntries = recentRaw is List
        ? [
            for (final item in recentRaw)
              if (item is Map) Map<String, dynamic>.from(item),
          ]
        : const <Map<String, dynamic>>[];

    final activityMode =
        (activityMap['mode'] as String?)?.trim().toLowerCase() ?? 'continuous';
    final backendStatus =
        (remoteRow?['backend_status'] as String?)?.trim().toLowerCase() ?? '';
    final backendError = (remoteRow?['backend_error'] as String?)?.trim() ?? '';
    final isBlocked =
        liveState == 'blocked' ||
        liveState == 'error' ||
        backendStatus == 'error' ||
        backendError.isNotEmpty;

    final (Color dotColor, String stateLabel) = activityMode == 'on_demand'
        ? (
            const Color(0xFFA855F7),
            liveState == 'working' ? 'Working' : 'On demand',
          )
        : isBlocked
        ? (const Color(0xFFEF4444), 'Blocked')
        : liveState == 'working'
        ? (const Color(0xFF22C55E), 'Working')
        : (
            const Color(0xFFEAB308),
            liveState == 'queued'
                ? 'Queued'
                : liveState == 'resting'
                ? 'Resting'
                : 'Idle',
          );

    Future<void> openDm() async {
      if (openingDm.value) return;
      openingDm.value = true;
      try {
        final channel = await ref
            .read(channelActionsProvider)
            .openDm(pubkeys: [pubkey], waitForChannelList: false);
        if (!context.mounted) return;
        if (onOpenChannel != null) {
          onOpenChannel!(channel);
        } else {
          Navigator.of(context).pop(channel);
        }
      } catch (_) {
        if (context.mounted) openingDm.value = false;
      }
    }

    const tabs = <String>['Overview', 'Thoughts', 'Schedule', 'History', 'Settings'];

    Widget metaRow(String label, Widget trailing) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Text(
              label,
              style: context.textTheme.bodyMedium?.copyWith(
                color: context.colors.onSurfaceVariant,
              ),
            ),
            const Spacer(),
            Flexible(child: trailing),
          ],
        ),
      );
    }

    Widget activityEntryRow(Map<String, dynamic> entry) {
      final kind = entry['kind'] as String? ?? '';
      final icon = (kind == 'switch' || kind == 'monologue_switch')
          ? Icons.swap_horiz_rounded
          : (kind == 'yield' || kind == 'monologue_yield')
          ? Icons.bedtime_outlined
          : Icons.show_chart_rounded;
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                icon,
                size: 18,
                color: context.colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (entry['summary'] as String?) ?? '',
                    style: context.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _formatRelativeTime(_asInt(entry['ts'], 0)),
                    style: context.textTheme.bodySmall?.copyWith(
                      color: context.colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final body = CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            Grid.xs + contentPadding.left,
            Grid.xs + contentPadding.top,
            Grid.xs + contentPadding.right,
            Grid.sm + contentPadding.bottom + MediaQuery.paddingOf(context).bottom,
          ),
          sliver: SliverList.list(
            children: [
              // Hero header
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox.square(
                    dimension: 68,
                    child: AvatarClip(
                      isAgent: true,
                      child: AvatarImageContent(
                        imageUrl: avatarUrl,
                        preferThumbnail: true,
                        fallback: ColoredBox(
                          color: context.colors.surfaceContainerHighest,
                          child: Center(
                            child: Text(
                              name.characters.isEmpty
                                  ? '?'
                                  : name.characters.first,
                              style: context.textTheme.headlineSmall,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: Grid.xs),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isRemote ? '$modelLabel · CAX' : 'Desktop',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.textTheme.bodySmall?.copyWith(
                            color: context.colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: dotColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              stateLabel,
                              style: context.textTheme.bodySmall?.copyWith(
                                color: liveState == 'working'
                                    ? const Color(0xFF22C55E)
                                    : context.colors.onSurfaceVariant,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Grid.xs),

              // Message & Activity action buttons
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: openingDm.value ? null : openDm,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        shape: const StadiumBorder(),
                      ),
                      icon: const Icon(Icons.chat_bubble_outline, size: 18),
                      label: const Text('Message'),
                    ),
                  ),
                  const SizedBox(width: Grid.twelve),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => selectedTab.value = 2,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        shape: const StadiumBorder(),
                      ),
                      icon: const Icon(Icons.schedule, size: 18),
                      label: const Text('Activity'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Grid.xs),

              // Underline Tab Bar
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < tabs.length; i++) ...[
                      if (i > 0) const SizedBox(width: 20),
                      InkWell(
                        onTap: () => selectedTab.value = i,
                        borderRadius: BorderRadius.circular(Radii.xs),
                        child: Container(
                          padding: const EdgeInsets.only(bottom: 8, top: 4),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: selectedTab.value == i
                                    ? context.colors.onSurface
                                    : Colors.transparent,
                                width: 2,
                              ),
                            ),
                          ),
                          child: Text(
                            tabs[i],
                            style: context.textTheme.titleSmall?.copyWith(
                              fontWeight: selectedTab.value == i
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: selectedTab.value == i
                                  ? context.colors.onSurface
                                  : context.colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Divider(
                height: 1,
                color: context.colors.outlineVariant.withValues(alpha: 0.4),
              ),
              const SizedBox(height: Grid.xs),

              // Tab 0: Overview
              if (selectedTab.value == 0) ...[
                Text(
                  'Current activity',
                  style: context.textTheme.bodySmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  liveSummary.isNotEmpty
                      ? liveSummary
                      : (liveState == 'working'
                            ? 'Running autonomous turn'
                            : 'Idle — waiting for messages or next schedule'),
                  style: context.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (liveStartedAt > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    _formatElapsed(liveStartedAt),
                    style: context.textTheme.bodySmall?.copyWith(
                      color: context.colors.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: Grid.xs),
                Divider(
                  color: context.colors.outlineVariant.withValues(alpha: 0.4),
                ),
                if (isRemote)
                  metaRow(
                    'Activity policy',
                    InkWell(
                      onTap: () => selectedTab.value = 2,
                      child: Text(
                        _policyLabel(activityMap),
                        textAlign: TextAlign.end,
                        style: context.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                if (isRemote)
                  metaRow(
                    'Priority',
                    InkWell(
                      onTap: () => selectedTab.value = 2,
                      child: Text(
                        _priorityLabel(priority),
                        textAlign: TextAlign.end,
                        style: context.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                metaRow(
                  'Backend',
                  Text(
                    isRemote ? 'CAX' : 'Desktop',
                    textAlign: TextAlign.end,
                    style: context.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                metaRow(
                  'Model',
                  canEditRemote
                      ? Align(
                          alignment: Alignment.centerRight,
                          child: RemoteAgentModelControl(
                            controller: controller,
                            agent: remoteRow,
                            community: community,
                            isCurrent: () =>
                                ref
                                    .read(activeCommunityProvider)
                                    .asData
                                    ?.value
                                    ?.id ==
                                community.id,
                          ),
                        )
                      : Text(
                          modelLabel,
                          textAlign: TextAlign.end,
                          style: context.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                ),
                Divider(
                  color: context.colors.outlineVariant.withValues(alpha: 0.4),
                ),
                const SizedBox(height: 8),
                Text(
                  'Recent activity',
                  style: context.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                if (recentEntries.isEmpty)
                  Text(
                    'No recent autonomous activity recorded yet.',
                    style: context.textTheme.bodySmall?.copyWith(
                      color: context.colors.onSurfaceVariant,
                    ),
                  )
                else
                  for (final entry in recentEntries.take(5))
                    activityEntryRow(entry),
              ],

              // Tab 1: Thoughts (active streaming or last segmented context & speed)
              if (selectedTab.value == 1) ...[
                AgentThoughtsSection(
                  pubkey: pubkey,
                  agentRow: remoteRow,
                  controller: controller,
                ),
              ],

              // Tab 2: Schedule (Agent activity & scheduling priority)
              if (selectedTab.value == 2) ...[
                if (canEditRemote)
                  AgentActivityCard(
                    pubkey: pubkey,
                    row: remoteRow,
                    community: community,
                    controller: controller,
                  )
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: Grid.sm),
                    child: Text(
                      'Activity scheduling is available for remote agents owned by this community.',
                      style: context.textTheme.bodyMedium?.copyWith(
                        color: context.colors.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],

              // Tab 3: History
              if (selectedTab.value == 3) ...[
                if (recentEntries.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: Grid.sm),
                    child: Text(
                      'No internal monologue or autonomous activity history yet.',
                      style: context.textTheme.bodyMedium?.copyWith(
                        color: context.colors.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  for (final entry in recentEntries) activityEntryRow(entry),
              ],

              // Tab 4: Settings
              if (selectedTab.value == 4) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: BestieAgentAction(pubkey: pubkey, compact: true),
                ),
                const SizedBox(height: Grid.xs),
                AgentIdentitySections(
                  pubkey: pubkey,
                  controller: controller,
                  includeActivity: false,
                ),
                const SizedBox(height: Grid.xs),
                DeleteAgentAction(
                  asSettingsRow: true,
                  controller: controller,
                  pubkey: pubkey,
                ),
              ],
            ],
          ),
        ),
      ],
    );

    if (embedded) {
      return body;
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Agent'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: Grid.xxs),
            child: Center(
              child: BestieAgentAction(pubkey: pubkey, compact: true),
            ),
          ),
        ],
      ),
      body: body,
    );
  }
}
