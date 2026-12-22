import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../shared/agents/remote_agents.dart';
import '../../shared/theme/theme.dart';

enum _ThoughtsViewMode { pretty, tokens }

enum _SegmentFilter { all, thoughts, tools, messages }

/// Live streaming (or last) segmented context, thoughts, remaining token budget,
/// and inference telemetry (prefill progress/speed & tg speed) for an agent.
class AgentThoughtsSection extends HookWidget {
  const AgentThoughtsSection({
    required this.pubkey,
    required this.agentRow,
    required this.controller,
    this.fetcher,
    super.key,
  });

  final String pubkey;
  final Map<String, dynamic>? agentRow;
  final RemoteAgentController? controller;

  /// Optional override for widget tests.
  final Future<Map<String, dynamic>> Function()? fetcher;

  @override
  Widget build(BuildContext context) {
    final snapshot = useState<Map<String, dynamic>?>(null);
    final loading = useState<bool>(true);
    final error = useState<String?>('');
    final viewMode = useState<_ThoughtsViewMode>(_ThoughtsViewMode.pretty);
    final filter = useState<_SegmentFilter>(_SegmentFilter.all);
    final expandedIds = useState<Set<String>>(<String>{});

    final agentId = (agentRow?['agent_id'] as String?)?.trim() ?? '';

    final fetchNow = useCallback(() async {
      try {
        final Map<String, dynamic> data;
        if (fetcher != null) {
          data = await fetcher!();
        } else if (controller != null && (agentId.isNotEmpty || pubkey.isNotEmpty)) {
          data = await controller!.fetchAgentThoughts(
            agentId: agentId.isNotEmpty ? agentId : null,
            agentPubkey: pubkey,
          );
        } else {
          loading.value = false;
          return;
        }
        if (!context.mounted) return;
        snapshot.value = data;
        error.value = '';
        loading.value = false;
      } catch (e) {
        if (!context.mounted) return;
        error.value = e.toString();
        loading.value = false;
      }
    }, [agentId, pubkey, controller, fetcher]);

    useEffect(() {
      var cancelled = false;
      Timer? timer;

      Future<void> loop() async {
        if (cancelled) return;
        await fetchNow();
        if (cancelled) return;
        final cur = snapshot.value;
        final isLive = cur?['is_live'] == true;
        final inf = cur?['inference'];
        final phase = inf is Map ? (inf['phase'] as String? ?? 'idle') : 'idle';
        final delay = (isLive || phase != 'idle')
            ? const Duration(milliseconds: 1500)
            : const Duration(seconds: 5);
        timer = Timer(delay, loop);
      }

      loop();
      return () {
        cancelled = true;
        timer?.cancel();
      };
    }, [fetchNow]);

    if (agentRow == null && fetcher == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Grid.sm),
        child: Text(
          'Live thoughts and context telemetry are available for remote agents.',
          style: context.textTheme.bodyMedium?.copyWith(
            color: context.colors.onSurfaceVariant,
          ),
        ),
      );
    }

    if (loading.value && snapshot.value == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: Grid.md),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    final data = snapshot.value;
    if (data == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Grid.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Could not load agent thoughts.',
              style: context.textTheme.bodyMedium?.copyWith(
                color: context.colors.error,
              ),
            ),
            if ((error.value ?? '').isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                error.value!,
                style: context.textTheme.bodySmall?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () {
                loading.value = true;
                fetchNow();
              },
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    return _AgentThoughtsBody(
      data: data,
      viewMode: viewMode.value,
      onViewModeChanged: (m) => viewMode.value = m,
      filter: filter.value,
      onFilterChanged: (f) => filter.value = f,
      expandedIds: expandedIds.value,
      onToggleExpanded: (id) {
        final next = Set<String>.from(expandedIds.value);
        if (!next.add(id)) next.remove(id);
        expandedIds.value = next;
      },
      onRefresh: fetchNow,
    );
  }
}

class _AgentThoughtsBody extends StatelessWidget {
  const _AgentThoughtsBody({
    required this.data,
    required this.viewMode,
    required this.onViewModeChanged,
    required this.filter,
    required this.onFilterChanged,
    required this.expandedIds,
    required this.onToggleExpanded,
    required this.onRefresh,
  });

  final Map<String, dynamic> data;
  final _ThoughtsViewMode viewMode;
  final ValueChanged<_ThoughtsViewMode> onViewModeChanged;
  final _SegmentFilter filter;
  final ValueChanged<_SegmentFilter> onFilterChanged;
  final Set<String> expandedIds;
  final ValueChanged<String> onToggleExpanded;
  final VoidCallback onRefresh;

  static int _asInt(Object? raw, [int fallback = 0]) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw) ?? fallback;
    return fallback;
  }

  static double? _asDoubleOrNull(Object? raw) {
    if (raw is double) return raw;
    if (raw is num) return raw.toDouble();
    if (raw is String) return double.tryParse(raw);
    return null;
  }

  static String _fmtTok(int n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(2)}M';
    if (n >= 10000) return '${(n / 1000).toStringAsFixed(1)}k';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(2)}k';
    return '$n';
  }

  static String _fmtRate(double? rate) {
    if (rate == null || rate <= 0) return '—';
    if (rate >= 100) return '${rate.round()} tok/s';
    return '${rate.toStringAsFixed(1)} tok/s';
  }

  static String _fmtRelative(int tsSec) {
    if (tsSec <= 0) return '';
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final diff = (nowSec - tsSec).clamp(0, 1 << 30);
    if (diff < 10) return 'Just now';
    if (diff < 60) return '${diff}s ago';
    if (diff < 3600) return '${diff ~/ 60}m ago';
    if (diff < 86400) return '${diff ~/ 3600}h ago';
    return '${diff ~/ 86400}d ago';
  }

  static Color _colorForKey(String key) {
    switch (key) {
      case 'system':
      case 'compaction':
        return const Color(0xFF6366F1); // Indigo
      case 'user':
        return const Color(0xFF3B82F6); // Blue
      case 'thoughts':
      case 'thought':
        return const Color(0xFFA855F7); // Purple
      case 'tools':
      case 'tool':
        return const Color(0xFFF59E0B); // Amber
      case 'assistant':
        return const Color(0xFF22C55E); // Green
      default:
        return const Color(0xFF64748B); // Slate
    }
  }

  static String _labelForKind(String kind) {
    switch (kind) {
      case 'compaction':
        return 'Compaction';
      case 'system':
        return 'System';
      case 'user':
        return 'Prompt';
      case 'thought':
        return 'Thought';
      case 'tool':
        return 'Tool';
      case 'assistant':
        return 'Reply';
      default:
        return kind;
    }
  }

  static String _tokenTagForSegment(Map<String, dynamic> seg) {
    final kind = (seg['kind'] as String?) ?? 'segment';
    final title = (seg['title'] as String?)?.trim() ?? '';
    final tok = _asInt(seg['est_tokens']);
    final status = (seg['status'] as String?) ?? '';
    final suffix = status == 'streaming' ? ' streaming' : '';
    final namePart = (kind == 'tool' && title.isNotEmpty) ? ':$title' : '';
    return '<|$kind$namePart ~${_fmtTok(tok)} tok$suffix|>';
  }

  @override
  Widget build(BuildContext context) {
    final isLive = data['is_live'] == true;
    final contextLabel = (data['context_label'] as String?)?.trim() ?? 'Last session';
    final modelRaw = (data['model'] as String?)?.trim() ?? '';
    final modelShort = modelRaw.isNotEmpty ? modelRaw.split('/').last : '';
    final compacted = data['compacted'] == true;
    final compactionCount = _asInt(data['compaction_count']);
    final updatedAt = _asInt(data['updated_at']);

    final ctxMap = data['context'] is Map
        ? Map<String, dynamic>.from(data['context'] as Map)
        : const <String, dynamic>{};
    final ctxUsed = _asInt(ctxMap['used']);
    final ctxLimit = _asInt(ctxMap['limit'], 252144);
    final ctxRemaining = _asInt(ctxMap['remaining'], (ctxLimit - ctxUsed).clamp(0, ctxLimit));
    final ctxPct = _asDoubleOrNull(ctxMap['percent']) ??
        (ctxLimit > 0 ? (100.0 * ctxUsed / ctxLimit).clamp(0.0, 100.0) : 0.0);
    final remainingPct = (100.0 - ctxPct).clamp(0.0, 100.0);

    final breakdownRaw = ctxMap['breakdown'];
    final breakdown = breakdownRaw is List
        ? [
            for (final item in breakdownRaw)
              if (item is Map) Map<String, dynamic>.from(item),
          ]
        : const <Map<String, dynamic>>[];

    final infMap = data['inference'] is Map
        ? Map<String, dynamic>.from(data['inference'] as Map)
        : const <String, dynamic>{};
    final phase = (infMap['phase'] as String?)?.toLowerCase() ?? 'idle';
    final prefillTotal = _asInt(infMap['prefill_total']);
    final prefillProcessed = _asInt(infMap['prefill_processed']);
    final prefillCache = _asInt(infMap['prefill_cache']);
    final prefillPct = _asDoubleOrNull(infMap['prefill_percent']);
    final prefillCacheSource = (infMap['prefill_cache_source'] as String?)?.trim() ?? '';
    final ppRate = _asDoubleOrNull(infMap['prefill_tok_per_sec']);
    final prefillEta = _asDoubleOrNull(infMap['prefill_eta_sec']);
    final tgRate = _asDoubleOrNull(infMap['tg_tok_per_sec']);
    final decodedTokens = _asInt(infMap['decoded_tokens']);
    final decodeLimit = _asInt(infMap['decode_limit']);
    final queuePos = infMap['queue_position'];
    final queueTotal = infMap['queue_total'];

    final modelStatusMap = data['model_status'] is Map
        ? Map<String, dynamic>.from(data['model_status'] as Map)
        : const <String, dynamic>{};
    final modelStatusStr = (modelStatusMap['status'] as String?)?.trim() ?? '';

    final liveMap = data['live'] is Map
        ? Map<String, dynamic>.from(data['live'] as Map)
        : null;

    final segmentsRaw = data['segments'];
    final segments = segmentsRaw is List
        ? [
            for (final item in segmentsRaw)
              if (item is Map) Map<String, dynamic>.from(item),
          ]
        : const <Map<String, dynamic>>[];

    final colors = context.colors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Top header row: live/last status + Pretty/Tokens toggle + Refresh
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: (isLive ? const Color(0xFF22C55E) : colors.onSurfaceVariant)
                    .withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(Radii.full),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: isLive
                          ? const Color(0xFF22C55E)
                          : colors.onSurfaceVariant,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    isLive ? 'Streaming' : 'Last context',
                    style: context.textTheme.labelSmall?.copyWith(
                      color: isLive
                          ? const Color(0xFF22C55E)
                          : colors.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                contextLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 8),
            // Compact Pretty / Tokens toggle
            _ViewModeToggle(
              mode: viewMode,
              onChanged: onViewModeChanged,
            ),
            const SizedBox(width: 4),
            IconButton(
              onPressed: onRefresh,
              tooltip: 'Refresh',
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              icon: Icon(Icons.refresh_rounded, color: colors.onSurfaceVariant),
            ),
          ],
        ),

        if (modelShort.isNotEmpty || updatedAt > 0) ...[
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (modelShort.isNotEmpty)
                Text(
                  modelStatusStr.isNotEmpty
                      ? '$modelShort · $modelStatusStr'
                      : modelShort,
                  style: context.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              if (compacted)
                Text(
                  'Compacted ×$compactionCount',
                  style: context.textTheme.labelSmall?.copyWith(
                    color: const Color(0xFF6366F1),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              if (updatedAt > 0 && !isLive)
                Text(
                  _fmtRelative(updatedAt),
                  style: context.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ],

        const SizedBox(height: 12),

        // Context Window & Segmented Usage Card
        _SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Context window',
                    style: context.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${_fmtTok(ctxRemaining)} left (${remainingPct.toStringAsFixed(1)}%)',
                    style: context.textTheme.labelMedium?.copyWith(
                      color: remainingPct < 15
                          ? const Color(0xFFEF4444)
                          : remainingPct < 30
                          ? const Color(0xFFF59E0B)
                          : const Color(0xFF22C55E),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${_fmtTok(ctxUsed)} / ${_fmtTok(ctxLimit)} tokens used (${ctxPct.toStringAsFixed(1)}%)',
                style: context.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              _SegmentedBar(
                total: ctxLimit,
                segments: [
                  for (final b in breakdown)
                    _BarSlice(
                      value: _asInt(b['tokens']),
                      color: _colorForKey((b['key'] as String?) ?? ''),
                    ),
                ],
              ),
              if (breakdown.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  children: [
                    for (final b in breakdown)
                      _LegendDot(
                        color: _colorForKey((b['key'] as String?) ?? ''),
                        label:
                            '${b['label'] ?? b['key']} ${_fmtTok(_asInt(b['tokens']))}',
                      ),
                    _LegendDot(
                      color: colors.outlineVariant.withValues(alpha: 0.6),
                      label: 'Left ${_fmtTok(ctxRemaining)}',
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 10),

        // Prefill Progress & Speed (PP / TG) Card
        _SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Inference speed',
                    style: context.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  _PhaseChip(
                    phase: phase,
                    queuePos: queuePos,
                    queueTotal: queueTotal,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // PP & TG Speed Metrics Row
              Row(
                children: [
                  Expanded(
                    child: _MetricTile(
                      label: 'Prefill (PP)',
                      value: _fmtRate(ppRate),
                      accent: const Color(0xFF3B82F6),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _MetricTile(
                      label: 'Decode (TG)',
                      value: _fmtRate(tgRate),
                      accent: const Color(0xFF22C55E),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _MetricTile(
                      label: 'Output',
                      value: decodeLimit > 0 && phase == 'decode'
                          ? '${_fmtTok(decodedTokens)}/${_fmtTok(decodeLimit)}'
                          : '${_fmtTok(decodedTokens)} tok',
                      accent: const Color(0xFFA855F7),
                    ),
                  ),
                ],
              ),
              if (prefillTotal > 0) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text(
                      phase == 'prefill' ? 'Prefill progress' : 'Last prefill',
                      style: context.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${_fmtTok(prefillProcessed)} / ${_fmtTok(prefillTotal)}'
                      '${prefillPct != null ? ' (${prefillPct.toStringAsFixed(1)}%)' : ''}'
                      '${prefillEta != null ? ' · ~${prefillEta.toStringAsFixed(0)}s' : ''}',
                      style: context.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                _SegmentedBar(
                  total: prefillTotal,
                  segments: [
                    if (prefillCache > 0)
                      _BarSlice(
                        value: prefillCache.clamp(0, prefillTotal),
                        color: const Color(0xFF14B8A6), // Teal = KV cache hit
                      ),
                    if (prefillProcessed > prefillCache)
                      _BarSlice(
                        value: (prefillProcessed - prefillCache)
                            .clamp(0, prefillTotal),
                        color: const Color(0xFF3B82F6), // Blue = computed prefill
                      ),
                  ],
                ),
                if (prefillCache > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    'KV cache hit: ${_fmtTok(prefillCache)} tok'
                    '${prefillCacheSource.isNotEmpty ? ' ($prefillCacheSource)' : ''}',
                    style: context.textTheme.labelSmall?.copyWith(
                      color: const Color(0xFF14B8A6),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),

        const SizedBox(height: 12),

        if (viewMode == _ThoughtsViewMode.tokens)
          _TextTokensView(
            ctxUsed: ctxUsed,
            ctxLimit: ctxLimit,
            ctxRemaining: ctxRemaining,
            ppRate: ppRate,
            tgRate: tgRate,
            phase: phase,
            segments: segments,
          )
        else ...[
          // Live streaming callout (when active)
          if (liveMap != null &&
              (((liveMap['thought'] as String?)?.trim().isNotEmpty ?? false) ||
                  ((liveMap['reply'] as String?)?.trim().isNotEmpty ?? false) ||
                  ((liveMap['tools'] as List?)?.isNotEmpty ?? false))) ...[
            _LiveStreamCard(live: liveMap),
            const SizedBox(height: 12),
          ],

          // Filter chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final f in _SegmentFilter.values) ...[
                  if (f.index > 0) const SizedBox(width: 6),
                  ChoiceChip(
                    label: Text(_filterLabel(f, segments)),
                    selected: filter == f,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => onFilterChanged(f),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),

          // Segmented cards (newest-first in Pretty view)
          ..._buildPrettySegments(context, segments),
        ],
      ],
    );
  }

  String _filterLabel(_SegmentFilter f, List<Map<String, dynamic>> segments) {
    switch (f) {
      case _SegmentFilter.all:
        return 'All (${segments.length})';
      case _SegmentFilter.thoughts:
        final c = segments.where((s) => s['kind'] == 'thought').length;
        return 'Thoughts ($c)';
      case _SegmentFilter.tools:
        final c = segments.where((s) => s['kind'] == 'tool').length;
        return 'Tools ($c)';
      case _SegmentFilter.messages:
        final c = segments
            .where((s) =>
                s['kind'] == 'user' ||
                s['kind'] == 'assistant' ||
                s['kind'] == 'system' ||
                s['kind'] == 'compaction')
            .length;
        return 'Context ($c)';
    }
  }

  List<Widget> _buildPrettySegments(
    BuildContext context,
    List<Map<String, dynamic>> segments,
  ) {
    final filtered = segments.where((s) {
      final kind = (s['kind'] as String?) ?? '';
      switch (filter) {
        case _SegmentFilter.all:
          return true;
        case _SegmentFilter.thoughts:
          return kind == 'thought';
        case _SegmentFilter.tools:
          return kind == 'tool';
        case _SegmentFilter.messages:
          return kind == 'user' ||
              kind == 'assistant' ||
              kind == 'system' ||
              kind == 'compaction';
      }
    }).toList().reversed.toList();

    if (filtered.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(
            'No context segments recorded for this filter yet.',
            style: context.textTheme.bodySmall?.copyWith(
              color: context.colors.onSurfaceVariant,
            ),
          ),
        ),
      ];
    }

    // Auto-expand the newest thought or any streaming segment unless explicitly toggled
    final newestThoughtId = filtered
        .where((s) => s['kind'] == 'thought')
        .map((s) => (s['id'] as String?) ?? '')
        .firstOrNull;

    return [
      for (final seg in filtered)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _SegmentCard(
            seg: seg,
            color: _colorForKey((seg['kind'] as String?) ?? ''),
            kindLabel: _labelForKind((seg['kind'] as String?) ?? ''),
            estTokensLabel: _fmtTok(_asInt(seg['est_tokens'])),
            relativeTime: _fmtRelative(_asInt(seg['ts'])),
            expanded: expandedIds.contains(seg['id']) ||
                seg['status'] == 'streaming' ||
                (expandedIds.isEmpty &&
                    newestThoughtId != null &&
                    seg['id'] == newestThoughtId),
            onToggle: () => onToggleExpanded((seg['id'] as String?) ?? ''),
          ),
        ),
    ];
  }
}

class _ViewModeToggle extends StatelessWidget {
  const _ViewModeToggle({
    required this.mode,
    required this.onChanged,
  });

  final _ThoughtsViewMode mode;
  final ValueChanged<_ThoughtsViewMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(Radii.full),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _pill(
            context,
            label: 'Pretty',
            selected: mode == _ThoughtsViewMode.pretty,
            onTap: () => onChanged(_ThoughtsViewMode.pretty),
          ),
          _pill(
            context,
            label: 'Tokens',
            selected: mode == _ThoughtsViewMode.tokens,
            onTap: () => onChanged(_ThoughtsViewMode.tokens),
          ),
        ],
      ),
    );
  }

  Widget _pill(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final colors = context.colors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Radii.full),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? colors.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(Radii.full),
        ),
        child: Text(
          label,
          style: context.textTheme.labelSmall?.copyWith(
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? colors.onSurface : colors.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Radii.sm),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: child,
    );
  }
}

class _BarSlice {
  const _BarSlice({required this.value, required this.color});
  final int value;
  final Color color;
}

class _SegmentedBar extends StatelessWidget {
  const _SegmentedBar({
    required this.total,
    required this.segments,
  });

  final int total;
  final List<_BarSlice> segments;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final denom = total > 0 ? total : 1;
    var used = 0;
    for (final s in segments) {
      used += s.value;
    }
    final remaining = (denom - used).clamp(0, denom);

    return ClipRRect(
      borderRadius: BorderRadius.circular(Radii.full),
      child: SizedBox(
        height: 8,
        child: Row(
          children: [
            for (final s in segments)
              if (s.value > 0)
                Expanded(
                  flex: (s.value * 1000 ~/ denom).clamp(1, 1000),
                  child: Container(color: s.color),
                ),
            if (remaining > 0)
              Expanded(
                flex: (remaining * 1000 ~/ denom).clamp(1, 1000),
                child: Container(
                  color: colors.surfaceContainerHighest,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: context.textTheme.labelSmall?.copyWith(
            color: context.colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _PhaseChip extends StatelessWidget {
  const _PhaseChip({
    required this.phase,
    required this.queuePos,
    required this.queueTotal,
  });

  final String phase;
  final Object? queuePos;
  final Object? queueTotal;

  @override
  Widget build(BuildContext context) {
    final (Color color, String label) = switch (phase) {
      'prefill' => (const Color(0xFF3B82F6), 'Prefilling'),
      'decode' => (const Color(0xFF22C55E), 'Decoding'),
      'queued' => (
          const Color(0xFFF59E0B),
          queuePos != null
              ? 'Queued #$queuePos${queueTotal != null ? '/$queueTotal' : ''}'
              : 'Queued',
        ),
      'request' => (const Color(0xFFA855F7), 'Starting'),
      _ => (context.colors.onSurfaceVariant, 'Idle'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(Radii.full),
      ),
      child: Text(
        label,
        style: context.textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    required this.accent,
  });

  final String label;
  final String value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(Radii.xs),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: value == '—' ? colors.onSurfaceVariant : accent,
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveStreamCard extends StatelessWidget {
  const _LiveStreamCard({required this.live});
  final Map<String, dynamic> live;

  @override
  Widget build(BuildContext context) {
    final thought = (live['thought'] as String?)?.trim() ?? '';
    final reply = (live['reply'] as String?)?.trim() ?? '';
    final toolsRaw = live['tools'];
    final tools = toolsRaw is List
        ? [for (final t in toolsRaw) if (t is String && t.isNotEmpty) t]
        : const <String>[];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFA855F7).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(Radii.sm),
        border: Border.all(
          color: const Color(0xFFA855F7).withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.auto_awesome_rounded,
                size: 15,
                color: Color(0xFFA855F7),
              ),
              const SizedBox(width: 6),
              Text(
                'Active stream',
                style: context.textTheme.labelMedium?.copyWith(
                  color: const Color(0xFFA855F7),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          if (thought.isNotEmpty) ...[
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: SingleChildScrollView(
                reverse: true,
                child: SelectableText(
                  thought,
                  style: context.textTheme.bodySmall?.copyWith(
                    height: 1.4,
                    color: context.colors.onSurface.withValues(alpha: 0.9),
                  ),
                ),
              ),
            ),
          ],
          if (tools.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final t in tools)
              Text(
                t,
                style: context.textTheme.labelSmall?.copyWith(
                  color: const Color(0xFFF59E0B),
                ),
              ),
          ],
          if (reply.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              reply,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: context.textTheme.bodySmall?.copyWith(
                color: const Color(0xFF22C55E),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SegmentCard extends StatelessWidget {
  const _SegmentCard({
    required this.seg,
    required this.color,
    required this.kindLabel,
    required this.estTokensLabel,
    required this.relativeTime,
    required this.expanded,
    required this.onToggle,
  });

  final Map<String, dynamic> seg;
  final Color color;
  final String kindLabel;
  final String estTokensLabel;
  final String relativeTime;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final title = (seg['title'] as String?)?.trim() ?? kindLabel;
    final text = (seg['text'] as String?)?.trim() ?? '';
    final isStreaming = seg['status'] == 'streaming';

    return InkWell(
      onTap: onToggle,
      borderRadius: BorderRadius.circular(Radii.sm),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(Radii.sm),
          border: Border.all(
            color: isStreaming
                ? color.withValues(alpha: 0.55)
                : colors.outlineVariant.withValues(alpha: 0.35),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(Radii.xs),
                  ),
                  child: Text(
                    kindLabel,
                    style: context.textTheme.labelSmall?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w600,
                      fontSize: 11,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '~$estTokensLabel',
                  style: context.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                if (relativeTime.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Text(
                    relativeTime,
                    style: context.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(width: 2),
                Icon(
                  expanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
            if (text.isNotEmpty) ...[
              const SizedBox(height: 6),
              if (expanded)
                SelectableText(
                  text,
                  style: context.textTheme.bodySmall?.copyWith(
                    height: 1.4,
                    color: colors.onSurface.withValues(alpha: 0.92),
                  ),
                )
              else
                Text(
                  text,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: context.textTheme.bodySmall?.copyWith(
                    height: 1.35,
                    color: colors.onSurfaceVariant,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TextTokensView extends StatelessWidget {
  const _TextTokensView({
    required this.ctxUsed,
    required this.ctxLimit,
    required this.ctxRemaining,
    required this.ppRate,
    required this.tgRate,
    required this.phase,
    required this.segments,
  });

  final int ctxUsed;
  final int ctxLimit;
  final int ctxRemaining;
  final double? ppRate;
  final double? tgRate;
  final String phase;
  final List<Map<String, dynamic>> segments;

  String _buildPlainCopyText(String header) {
    final buf = StringBuffer()..writeln(header);
    for (final seg in segments) {
      buf.writeln();
      buf.writeln(_AgentThoughtsBody._tokenTagForSegment(seg));
      final text = (seg['text'] as String?)?.trim() ?? '';
      if (text.isNotEmpty) buf.writeln(text);
    }
    return buf.toString().trimRight();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final header =
        '# ctx ${_AgentThoughtsBody._fmtTok(ctxUsed)}/${_AgentThoughtsBody._fmtTok(ctxLimit)} '
        '(${_AgentThoughtsBody._fmtTok(ctxRemaining)} left) · '
        'pp ${_AgentThoughtsBody._fmtRate(ppRate)} · '
        'tg ${_AgentThoughtsBody._fmtRate(tgRate)} · '
        'phase:$phase';

    final spans = <TextSpan>[
      TextSpan(
        text: '$header\n',
        style: TextStyle(
          color: colors.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    ];

    for (final seg in segments) {
      final kind = (seg['kind'] as String?) ?? 'segment';
      final color = _AgentThoughtsBody._colorForKey(kind);
      final tag = _AgentThoughtsBody._tokenTagForSegment(seg);
      final text = (seg['text'] as String?)?.trim() ?? '';
      spans.add(
        TextSpan(
          text: '\n$tag\n',
          style: TextStyle(color: color, fontWeight: FontWeight.w700),
        ),
      );
      if (text.isNotEmpty) {
        spans.add(
          TextSpan(
            text: '$text\n',
            style: TextStyle(
              color: kind == 'thought'
                  ? colors.onSurface.withValues(alpha: 0.85)
                  : colors.onSurface,
            ),
          ),
        );
      }
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(Radii.sm),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Raw context tokens (${segments.length} segments)',
                style: context.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: () {
                  Clipboard.setData(
                    ClipboardData(text: _buildPlainCopyText(header)),
                  );
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Copied context tokens'),
                      duration: Duration(seconds: 1),
                    ),
                  );
                },
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 28),
                ),
                icon: const Icon(Icons.copy_rounded, size: 14),
                label: const Text('Copy'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText.rich(
            TextSpan(
              style: context.textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
                fontSize: 11.5,
                height: 1.4,
              ),
              children: spans,
            ),
          ),
        ],
      ),
    );
  }
}
