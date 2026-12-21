import 'dart:ui' show PathMetric;

import 'package:flutter/material.dart';

import '../../shared/theme/theme.dart';

/// Reads the reasoning trace stored in a message's `buzz:thought` tag, or null.
String? messageThoughtFromTags(List<List<String>> tags) {
  for (final tag in tags) {
    if (tag.length >= 2 && tag[0] == 'buzz:thought') {
      final text = tag[1].trim();
      if (text.isNotEmpty) return text;
    }
  }
  return null;
}

/// Container with a dashed rounded outline and a dimmed translucent fill.
class DashedRoundedBox extends StatelessWidget {
  const DashedRoundedBox({
    super.key,
    required this.child,
    this.borderRadius = 14,
    this.strokeWidth = 1.1,
    this.dashWidth = 5,
    this.dashGap = 4,
    this.borderColor,
    this.backgroundColor,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final double borderRadius;
  final double strokeWidth;
  final double dashWidth;
  final double dashGap;
  final Color? borderColor;
  final Color? backgroundColor;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final resolvedBorder =
        borderColor ?? colors.outline.withValues(alpha: 0.45);
    final resolvedBg =
        backgroundColor ??
        colors.surfaceContainerHighest.withValues(alpha: 0.35);

    return CustomPaint(
      painter: _DashedBorderPainter(
        color: resolvedBorder,
        strokeWidth: strokeWidth,
        borderRadius: borderRadius,
        dashWidth: dashWidth,
        dashGap: dashGap,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: resolvedBg,
          borderRadius: BorderRadius.circular(borderRadius),
        ),
        padding: padding,
        child: child,
      ),
    );
  }
}

class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter({
    required this.color,
    required this.strokeWidth,
    required this.borderRadius,
    required this.dashWidth,
    required this.dashGap,
  });

  final Color color;
  final double strokeWidth;
  final double borderRadius;
  final double dashWidth;
  final double dashGap;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(strokeWidth / 2),
      Radius.circular(borderRadius),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;

    for (final PathMetric metric in path.computeMetrics()) {
      double distance = 0;
      while (distance < metric.length) {
        final next = (distance + dashWidth).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance += dashWidth + dashGap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.dashWidth != dashWidth ||
      oldDelegate.dashGap != dashGap;
}

/// Compact collapsible thinking bubble attached to a completed message.
class MessageThinkingBubble extends StatefulWidget {
  const MessageThinkingBubble({
    super.key,
    required this.thought,
  });

  final String thought;

  @override
  State<MessageThinkingBubble> createState() => _MessageThinkingBubbleState();
}

class _MessageThinkingBubbleState extends State<MessageThinkingBubble> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: Grid.xxs),
      child: DashedRoundedBox(
        borderRadius: 12,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              borderRadius: BorderRadius.circular(8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.psychology_outlined,
                    size: 14,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'Thinking',
                    style: context.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 15,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
            if (_expanded) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: SingleChildScrollView(
                  child: SelectableText(
                    widget.thought,
                    style: context.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontSize: 12,
                      height: 1.38,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One agent's live thinking entry for [LiveThinkingContainer].
class LiveAgentThought {
  const LiveAgentThought({
    required this.pubkey,
    required this.displayName,
    required this.thought,
    required this.avatar,
  });

  final String pubkey;
  final String displayName;
  final String thought;
  final Widget avatar;
}

/// Collapsible container showing every currently thinking agent's live
/// reasoning bubble in alphabetical order with dashed outlines and dimmed fill.
class LiveThinkingContainer extends StatefulWidget {
  const LiveThinkingContainer({
    super.key,
    required this.items,
  });

  final List<LiveAgentThought> items;

  @override
  State<LiveThinkingContainer> createState() => _LiveThinkingContainerState();
}

class _LiveThinkingContainerState extends State<LiveThinkingContainer> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final sorted = [...widget.items]
      ..sort(
        (a, b) => a.displayName.toLowerCase().compareTo(
          b.displayName.toLowerCase(),
        ),
      );
    final count = sorted.length;
    final headerLabel = count == 1
        ? '${sorted.first.displayName} is thinking…'
        : '$count agents thinking…';

    return DashedRoundedBox(
      borderRadius: 16,
      backgroundColor: colors.surfaceContainerHighest.withValues(alpha: 0.28),
      borderColor: colors.outline.withValues(alpha: 0.5),
      padding: const EdgeInsets.all(10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                children: [
                  Icon(
                    Icons.psychology_outlined,
                    size: 16,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      headerLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.textTheme.labelMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            const SizedBox(height: 8),
            for (var i = 0; i < sorted.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _LiveThoughtBubble(item: sorted[i]),
            ],
          ],
        ],
      ),
    );
  }
}

class _LiveThoughtBubble extends StatelessWidget {
  const _LiveThoughtBubble({required this.item});

  final LiveAgentThought item;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DashedRoundedBox(
      borderRadius: 12,
      backgroundColor: colors.surface.withValues(alpha: 0.45),
      borderColor: colors.outline.withValues(alpha: 0.38),
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(width: 20, height: 20, child: FittedBox(child: item.avatar)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  item.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.textTheme.labelSmall?.copyWith(
                    color: colors.onSurface.withValues(alpha: 0.85),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 140),
            child: SingleChildScrollView(
              reverse: true,
              child: Text(
                item.thought,
                style: context.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontSize: 12,
                  height: 1.38,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
