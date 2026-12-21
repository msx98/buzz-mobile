import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'remote_agents.dart';

/// Health state of an agent's backend worker.
enum AgentBackendStatus { ok, loading, error }

AgentBackendStatus? _parseBackendStatus(dynamic raw) {
  if (raw is! String) return null;
  switch (raw.trim().toLowerCase()) {
    case 'ok':
    case 'ready':
    case 'online':
      return AgentBackendStatus.ok;
    case 'loading':
    case 'starting':
    case 'connecting':
    case 'busy':
      return AgentBackendStatus.loading;
    case 'error':
    case 'crashed':
    case 'offline':
    case 'down':
      return AgentBackendStatus.error;
    default:
      return null;
  }
}

/// Maps lowercase agent pubkeys to their last known backend status from
/// [RemoteAgentController].
final agentBackendStatusesProvider = Provider<Map<String, AgentBackendStatus>>((
  ref,
) {
  final controller = ref.watch(remoteAgentControllerProvider);
  void onChanged() => ref.invalidateSelf();
  controller.addListener(onChanged);
  ref.onDispose(() => controller.removeListener(onChanged));

  final map = <String, AgentBackendStatus>{};
  for (final row in controller.agents) {
    final pk = row['agent_pubkey'];
    if (pk is! String || pk.trim().isEmpty) continue;
    final parsed = _parseBackendStatus(row['backend_status']);
    if (parsed != null) {
      map[pk.trim().toLowerCase()] = parsed;
    }
  }
  return map;
});

/// Small green/yellow/red status dot rendered next to an agent's avatar.
class AgentBackendStatusDot extends StatelessWidget {
  const AgentBackendStatusDot({
    super.key,
    required this.status,
    this.size = 10,
  });

  final AgentBackendStatus status;
  final double size;

  Color get _color => switch (status) {
    AgentBackendStatus.ok => const Color(0xFF22C55E),
    AgentBackendStatus.loading => const Color(0xFFF59E0B),
    AgentBackendStatus.error => const Color(0xFFEF4444),
  };

  String get _label => switch (status) {
    AgentBackendStatus.ok => 'Backend responsive',
    AgentBackendStatus.loading => 'Backend loading',
    AgentBackendStatus.error => 'Backend error',
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: _label,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: _color,
          shape: BoxShape.circle,
          border: Border.all(color: scheme.surface, width: 1.5),
        ),
      ),
    );
  }
}
