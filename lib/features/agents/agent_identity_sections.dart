import 'dart:convert';
import 'dart:typed_data';

import 'package:buzz/shared/widgets/feedback_snackbar.dart';
import 'package:file_selector/file_selector.dart' as file_selector;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;

import '../../shared/agents/remote_agents.dart';
import '../../shared/community/community.dart';
import '../../shared/community/community_provider.dart';
import '../../shared/theme/theme.dart';
import '../../shared/widgets/app_list_card.dart';
import 'agent_instructions.dart';

const _thinkingModes = <String>[
  'default',
  'none',
  'minimal',
  'low',
  'medium',
  'high',
  'xhigh',
  'max',
];

const _outputTokenPresets = <int>[8192, 16384, 32768, 65536, 131072];

/// The agent's instructions and management information in shared Settings cards.
class AgentIdentitySections extends HookConsumerWidget {
  const AgentIdentitySections({
    required this.pubkey,
    required this.controller,
    super.key,
  });

  final String pubkey;
  final RemoteAgentController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    useListenable(controller);
    useListenable(controller.account.subjectChanges);
    final community = ref.watch(activeCommunityProvider).asData?.value;
    final unknown = agentLocationUnknown(community, controller);
    final remote = controller.agents.any(
      (agent) => agent['agent_pubkey'] == pubkey,
    );
    // Remote instructions come from the registry row, listed for the active
    // community's owner only (as the agents page decides).
    final owner = community?.pubkey;
    final row = owner != null && controller.owner == owner
        ? controller.agents
              .where((agent) => agent['agent_pubkey'] == pubkey)
              .firstOrNull
        : null;
    final canEditRemote = remote && row != null && community != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (canEditRemote)
          _EditableInstructionsCard(
            pubkey: pubkey,
            row: row,
            community: community,
            controller: controller,
          )
        else
          AppListCard(
            outlined: true,
            labelOverArtwork: true,
            label: 'Instructions',
            horizontalPadding: 0,
            children: [
              Padding(
                padding: const EdgeInsets.all(Grid.xs),
                child: SizedBox(
                  width: double.infinity,
                  child: AgentInstructions(pubkey: pubkey, registryRow: row),
                ),
              ),
            ],
          ),
        if (canEditRemote)
          _AgentGenerationCard(
            pubkey: pubkey,
            row: row,
            community: community,
            controller: controller,
          ),
        if (canEditRemote)
          _AgentFilesCard(
            pubkey: pubkey,
            row: row,
            community: community,
            controller: controller,
          ),
        if (canEditRemote)
          _AgentVolumesCard(
            pubkey: pubkey,
            row: row,
            community: community,
            controller: controller,
          ),
        AppListCard(
          outlined: true,
          labelOverArtwork: true,
          label: 'Management',
          horizontalPadding: 0,
          children: [
            Padding(
              padding: const EdgeInsets.all(Grid.xs),
              child: SizedBox(
                width: double.infinity,
                child: Text(
                  unknown && !remote && controller.busy
                      ? 'Checking whether this agent runs on Builderbot…'
                      : unknown && !remote
                      ? 'Sign in to Builderlab to see whether this agent runs on Builderbot or your desktop.'
                      : remote
                      ? 'This agent runs on Builderbot. Your desktop doesn’t need to be online for it to work.'
                      : 'This agent is managed on your desktop. Keep Buzz open and your desktop online for it to work.',
                  style: context.textTheme.bodyMedium,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _EditableInstructionsCard extends HookWidget {
  const _EditableInstructionsCard({
    required this.pubkey,
    required this.row,
    required this.community,
    required this.controller,
  });

  final String pubkey;
  final Map<String, dynamic> row;
  final Community community;
  final RemoteAgentController controller;

  @override
  Widget build(BuildContext context) {
    final serverText = (row['agent_instructions'] as String?) ?? '';
    final textController = useTextEditingController(text: serverText);
    final currentText = useValueListenable(textController).text;

    useEffect(() {
      if (textController.text != serverText) {
        textController.text = serverText;
      }
      return null;
    }, [pubkey, serverText]);

    final hasChanges = currentText != serverText;

    return AppListCard(
      outlined: true,
      labelOverArtwork: true,
      label: 'Instructions',
      horizontalPadding: 0,
      children: [
        Padding(
          padding: const EdgeInsets.all(Grid.xs),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: textController,
                enabled: !controller.busy,
                minLines: 2,
                maxLines: 8,
                decoration: const InputDecoration(
                  hintText: 'Add system instructions for this agent…',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: Grid.xxs),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: controller.busy || !hasChanges
                      ? null
                      : () async {
                          final subject = controller.currentSubject;
                          final saved = await controller.updateInstructions(
                            community: community,
                            pubkey: pubkey,
                            instructions: currentText,
                            isCurrent: () =>
                                context.mounted &&
                                controller.currentSubject == subject,
                          );
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showFeedbackSnackBar(
                              SnackBar(
                                content: Text(
                                  saved
                                      ? 'Instructions updated'
                                      : controller.failure,
                                ),
                              ),
                              kind: saved ? ToastKind.success : ToastKind.error,
                            );
                          }
                        },
                  child: const Text('Save'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AgentGenerationCard extends HookWidget {
  const _AgentGenerationCard({
    required this.pubkey,
    required this.row,
    required this.community,
    required this.controller,
  });

  final String pubkey;
  final Map<String, dynamic> row;
  final Community community;
  final RemoteAgentController controller;

  static int _parseTokens(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw) ?? 32768;
    return 32768;
  }

  static String _labelPreset(int tokens) => '${tokens ~/ 1024}k';

  @override
  Widget build(BuildContext context) {
    final serverEffort = (row['reasoning_effort'] as String?)?.trim();
    final initialEffort =
        (serverEffort != null && serverEffort.isNotEmpty)
        ? serverEffort
        : 'default';
    final serverTokens = _parseTokens(row['max_output_tokens']);

    final selectedEffort = useState<String>(initialEffort);
    final tokensController = useTextEditingController(
      text: serverTokens.toString(),
    );
    final tokensText = useValueListenable(tokensController).text;

    useEffect(() {
      selectedEffort.value = initialEffort;
      if (tokensController.text != serverTokens.toString()) {
        tokensController.text = serverTokens.toString();
      }
      return null;
    }, [pubkey, initialEffort, serverTokens]);

    final options = <String>[
      if (!_thinkingModes.contains(selectedEffort.value)) selectedEffort.value,
      ..._thinkingModes,
    ];
    final parsedTokens = int.tryParse(tokensText.trim());
    final validTokens =
        parsedTokens != null && parsedTokens >= 256 && parsedTokens <= 131072;
    final hasChanges =
        selectedEffort.value != initialEffort ||
        (validTokens && parsedTokens != serverTokens);

    return AppListCard(
      outlined: true,
      labelOverArtwork: true,
      label: 'Generation',
      horizontalPadding: 0,
      children: [
        Padding(
          padding: const EdgeInsets.all(Grid.xs),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                initialValue: selectedEffort.value,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Thinking mode',
                ),
                items: [
                  for (final mode in options)
                    DropdownMenuItem(
                      value: mode,
                      child: Text(mode == 'none' ? 'off (none)' : mode),
                    ),
                ],
                onChanged: controller.busy
                    ? null
                    : (value) {
                        if (value != null) selectedEffort.value = value;
                      },
              ),
              const SizedBox(height: Grid.xs),
              TextFormField(
                controller: tokensController,
                enabled: !controller.busy,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Max output tokens',
                  helperText: '256 – 131072',
                ),
              ),
              const SizedBox(height: Grid.xxs),
              Wrap(
                spacing: Grid.xxs,
                runSpacing: Grid.xxs,
                children: [
                  for (final preset in _outputTokenPresets)
                    ChoiceChip(
                      label: Text(_labelPreset(preset)),
                      selected: parsedTokens == preset,
                      onSelected: controller.busy
                          ? null
                          : (_) => tokensController.text = preset.toString(),
                    ),
                ],
              ),
              const SizedBox(height: Grid.xs),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: controller.busy || !hasChanges || !validTokens
                      ? null
                      : () async {
                          final subject = controller.currentSubject;
                          final saved = await controller
                              .updateGenerationSettings(
                                community: community,
                                pubkey: pubkey,
                                reasoningEffort: selectedEffort.value,
                                maxOutputTokens: parsedTokens,
                                isCurrent: () =>
                                    context.mounted &&
                                    controller.currentSubject == subject,
                              );
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showFeedbackSnackBar(
                              SnackBar(
                                content: Text(
                                  saved
                                      ? 'Generation settings updated'
                                      : controller.failure,
                                ),
                              ),
                              kind: saved ? ToastKind.success : ToastKind.error,
                            );
                          }
                        },
                  child: const Text('Save'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AgentFilesCard extends HookWidget {
  const _AgentFilesCard({
    required this.pubkey,
    required this.row,
    required this.community,
    required this.controller,
  });

  final String pubkey;
  final Map<String, dynamic> row;
  final Community community;
  final RemoteAgentController controller;

  static List<Map<String, dynamic>> _parseFiles(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  static String _guessMime(String filename) {
    switch (p.extension(filename).toLowerCase()) {
      case '.png':
        return 'image/png';
      case '.jpg':
      case '.jpeg':
        return 'image/jpeg';
      case '.gif':
        return 'image/gif';
      case '.webp':
        return 'image/webp';
      case '.heic':
        return 'image/heic';
      case '.pdf':
        return 'application/pdf';
      case '.md':
        return 'text/markdown';
      case '.json':
        return 'application/json';
      case '.csv':
        return 'text/csv';
      case '.txt':
      case '.py':
      case '.dart':
      case '.js':
      case '.ts':
      case '.yaml':
      case '.yml':
        return 'text/plain';
      default:
        return 'application/octet-stream';
    }
  }

  static String _buildThumbnailBase64(Uint8List bytes, String mime) {
    if (!mime.startsWith('image/')) return '';
    try {
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return '';
      final resized = decoded.width >= decoded.height
          ? img.copyResize(decoded, width: 96)
          : img.copyResize(decoded, height: 96);
      final jpg = img.encodeJpg(resized, quality: 75);
      return base64Encode(jpg);
    } catch (_) {
      return bytes.length <= 24 * 1024 ? base64Encode(bytes) : '';
    }
  }

  static String _formatSize(Object? raw) {
    final bytes = raw is num ? raw.toInt() : 0;
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static IconData _fileIcon(String mime) {
    if (mime.startsWith('image/')) return Icons.image_outlined;
    if (mime == 'application/pdf') return Icons.picture_as_pdf_outlined;
    if (mime.startsWith('text/') || mime == 'application/json') {
      return Icons.description_outlined;
    }
    return Icons.insert_drive_file_outlined;
  }

  Future<void> _pickAndUpload(BuildContext context) async {
    final source = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Photo or image'),
              onTap: () => Navigator.pop(ctx, 'photo'),
            ),
            ListTile(
              leading: const Icon(Icons.attach_file),
              title: const Text('File'),
              onTap: () => Navigator.pop(ctx, 'file'),
            ),
          ],
        ),
      ),
    );
    if (source == null || !context.mounted) return;

    XFile? picked;
    if (source == 'photo') {
      picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    } else {
      picked = await file_selector.openFile();
    }
    if (picked == null || !context.mounted) return;

    final bytes = await picked.readAsBytes();
    if (!context.mounted) return;
    if (bytes.length > 15 * 1024 * 1024) {
      ScaffoldMessenger.of(context).showFeedbackSnackBar(
        const SnackBar(content: Text('File too large (max 15 MB)')),
        kind: ToastKind.error,
      );
      return;
    }
    final filename = picked.name.isNotEmpty
        ? picked.name
        : p.basename(picked.path);
    final mime = (picked.mimeType != null && picked.mimeType!.isNotEmpty)
        ? picked.mimeType!
        : _guessMime(filename);
    final thumbB64 = _buildThumbnailBase64(bytes, mime);
    final subject = controller.currentSubject;
    final saved = await controller.uploadAgentFile(
      community: community,
      pubkey: pubkey,
      filename: filename,
      mime: mime,
      contentBase64: base64Encode(bytes),
      embedded: true,
      thumbnailBase64: thumbB64,
      isCurrent: () => context.mounted && controller.currentSubject == subject,
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showFeedbackSnackBar(
        SnackBar(
          content: Text(saved ? 'Attached $filename' : controller.failure),
        ),
        kind: saved ? ToastKind.success : ToastKind.error,
      );
    }
  }

  Future<void> _saveList(
    BuildContext context,
    List<Map<String, dynamic>> next,
  ) async {
    final subject = controller.currentSubject;
    final saved = await controller.updateAgentFiles(
      community: community,
      pubkey: pubkey,
      files: next,
      isCurrent: () => context.mounted && controller.currentSubject == subject,
    );
    if (!saved && context.mounted) {
      ScaffoldMessenger.of(context).showFeedbackSnackBar(
        SnackBar(content: Text(controller.failure)),
        kind: ToastKind.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final serverFiles = _parseFiles(row['attached_files']);
    final localFiles = useState<List<Map<String, dynamic>>>(serverFiles);
    final expanded = useState<bool>(true);
    final expandedRowIds = useState<Set<String>>(<String>{});

    useEffect(() {
      localFiles.value = serverFiles;
      return null;
    }, [pubkey, jsonEncode(serverFiles)]);

    final files = localFiles.value;

    return AppListCard(
      outlined: true,
      labelOverArtwork: true,
      label: 'Files',
      horizontalPadding: 0,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Grid.xxs,
            vertical: Grid.xxs,
          ),
          child: Row(
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  expanded.value ? Icons.expand_less : Icons.expand_more,
                ),
                tooltip: expanded.value ? 'Collapse files' : 'Expand files',
                onPressed: () => expanded.value = !expanded.value,
              ),
              Expanded(
                child: GestureDetector(
                  onTap: () => expanded.value = !expanded.value,
                  child: Text(
                    files.isEmpty
                        ? 'No attached files'
                        : '${files.length} attached file${files.length == 1 ? '' : 's'}',
                    style: context.textTheme.bodyMedium,
                  ),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.upload_file_outlined),
                tooltip: 'Upload file or image',
                onPressed: controller.busy
                    ? null
                    : () => _pickAndUpload(context),
              ),
            ],
          ),
        ),
        if (expanded.value && files.isNotEmpty)
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: files.length,
            onReorder: (oldIndex, newIndex) {
              if (controller.busy) return;
              final next = List<Map<String, dynamic>>.from(files);
              if (newIndex > oldIndex) newIndex -= 1;
              final item = next.removeAt(oldIndex);
              next.insert(newIndex, item);
              localFiles.value = next;
              _saveList(context, next);
            },
            itemBuilder: (context, index) {
              final f = files[index];
              final id = (f['id'] as String?) ?? '$index';
              final filename = (f['filename'] as String?) ?? 'file';
              final mime = (f['mime'] as String?) ?? 'application/octet-stream';
              final embedded = f['embedded'] == true;
              final thumbB64 = (f['thumbnail_b64'] as String?) ?? '';
              final previewText = (f['preview_text'] as String?) ?? '';
              final sandboxPath = (f['sandbox_path'] as String?) ?? '';
              final isRowExpanded = expandedRowIds.value.contains(id);

              Uint8List? thumbBytes;
              if (thumbB64.isNotEmpty) {
                try {
                  thumbBytes = base64Decode(thumbB64);
                } catch (_) {}
              }

              return Column(
                key: ValueKey(id),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Grid.xxs,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        ReorderableDragStartListener(
                          index: index,
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 4),
                            child: Icon(Icons.drag_handle, size: 20),
                          ),
                        ),
                        Transform.scale(
                          scale: 0.78,
                          child: Switch.adaptive(
                            value: embedded,
                            onChanged: controller.busy
                                ? null
                                : (val) {
                                    final next = [
                                      for (final item in files)
                                        if (item['id'] == id)
                                          {...item, 'embedded': val}
                                        else
                                          item,
                                    ];
                                    localFiles.value = next;
                                    _saveList(context, next);
                                  },
                          ),
                        ),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            width: 30,
                            height: 30,
                            color: Theme.of(
                              context,
                            ).colorScheme.surfaceContainerHighest,
                            alignment: Alignment.center,
                            child: thumbBytes != null
                                ? Image.memory(
                                    thumbBytes,
                                    width: 30,
                                    height: 30,
                                    fit: BoxFit.cover,
                                  )
                                : Icon(_fileIcon(mime), size: 18),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            filename,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.textTheme.bodyMedium,
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          icon: Icon(
                            isRowExpanded
                                ? Icons.expand_less
                                : Icons.expand_more,
                            size: 20,
                          ),
                          onPressed: () {
                            final next = Set<String>.from(expandedRowIds.value);
                            if (isRowExpanded) {
                              next.remove(id);
                            } else {
                              next.add(id);
                            }
                            expandedRowIds.value = next;
                          },
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          icon: const Icon(Icons.close, size: 18),
                          tooltip: 'Remove file',
                          onPressed: controller.busy
                              ? null
                              : () {
                                  final next = files
                                      .where((item) => item['id'] != id)
                                      .toList();
                                  localFiles.value = next;
                                  _saveList(context, next);
                                },
                        ),
                      ],
                    ),
                  ),
                  if (isRowExpanded)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        Grid.xs,
                        0,
                        Grid.xs,
                        Grid.xxs,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${embedded ? 'Always embedded in context' : 'Mapped on demand'} • $mime • ${_formatSize(f['size'])}',
                            style: context.textTheme.bodySmall,
                          ),
                          if (sandboxPath.isNotEmpty)
                            Text(
                              sandboxPath,
                              style: context.textTheme.bodySmall?.copyWith(
                                fontFamily: 'GeistMono',
                              ),
                            ),
                          if (thumbBytes != null) ...[
                            const SizedBox(height: 6),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.memory(
                                thumbBytes,
                                height: 96,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ] else if (previewText.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              previewText,
                              maxLines: 5,
                              overflow: TextOverflow.ellipsis,
                              style: context.textTheme.bodySmall?.copyWith(
                                fontFamily: 'GeistMono',
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}


class _AgentVolumesCard extends HookWidget {
  const _AgentVolumesCard({
    required this.pubkey,
    required this.row,
    required this.community,
    required this.controller,
  });

  final String pubkey;
  final Map<String, dynamic> row;
  final Community community;
  final RemoteAgentController controller;

  static List<Map<String, dynamic>> _parseList(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  Future<void> _saveList(
    BuildContext context,
    List<Map<String, dynamic>> next,
  ) async {
    final subject = controller.currentSubject;
    final saved = await controller.updateAgentSharedVolumes(
      community: community,
      pubkey: pubkey,
      volumes: next,
      isCurrent: () => context.mounted && controller.currentSubject == subject,
    );
    if (!saved && context.mounted) {
      ScaffoldMessenger.of(context).showFeedbackSnackBar(
        SnackBar(content: Text(controller.failure)),
        kind: ToastKind.error,
      );
    }
  }

  Future<void> _attachVolume(
    BuildContext context, {
    required String name,
    String mode = 'rw',
  }) async {
    final subject = controller.currentSubject;
    final saved = await controller.attachSharedVolume(
      community: community,
      pubkey: pubkey,
      name: name,
      mode: mode,
      enabled: true,
      isCurrent: () => context.mounted && controller.currentSubject == subject,
    );
    if (context.mounted) {
      ScaffoldMessenger.of(context).showFeedbackSnackBar(
        SnackBar(
          content: Text(
            saved ? 'Attached volume $name' : controller.failure,
          ),
        ),
        kind: saved ? ToastKind.success : ToastKind.error,
      );
    }
  }

  Future<void> _promptCreateVolume(BuildContext context) async {
    final nameController = TextEditingController();
    var selectedMode = 'rw';
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('New shared volume'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: nameController,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Volume name',
                  hintText: 'e.g. research or workspace',
                  border: OutlineInputBorder(),
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9._-]')),
                ],
              ),
              const SizedBox(height: Grid.xs),
              Wrap(
                spacing: Grid.xxs,
                children: [
                  ChoiceChip(
                    label: const Text('Read-write'),
                    selected: selectedMode == 'rw',
                    onSelected: (_) => setState(() => selectedMode = 'rw'),
                  ),
                  ChoiceChip(
                    label: const Text('Read-only'),
                    selected: selectedMode == 'ro',
                    onSelected: (_) => setState(() => selectedMode = 'ro'),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final name = nameController.text.trim();
                if (name.isEmpty) return;
                Navigator.pop(ctx, (name, selectedMode));
              },
              child: const Text('Create & attach'),
            ),
          ],
        ),
      ),
    );
    nameController.dispose();
    if (result == null || !context.mounted) return;
    await _attachVolume(context, name: result.$1, mode: result.$2);
  }

  Future<void> _pickOrCreateVolume(
    BuildContext context,
    List<Map<String, dynamic>> attached,
    List<Map<String, dynamic>> available,
  ) async {
    final attachedNames = {
      for (final v in attached)
        if (v['name'] is String) v['name'] as String,
    };
    final unattached = [
      for (final v in available)
        if (v['name'] is String && !attachedNames.contains(v['name'])) v,
    ];

    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.create_new_folder_outlined),
              title: const Text('Create new shared volume'),
              onTap: () => Navigator.pop(ctx, '__create__'),
            ),
            if (unattached.isNotEmpty) const Divider(height: 1),
            for (final v in unattached)
              ListTile(
                leading: const Icon(Icons.folder_shared_outlined),
                title: Text((v['name'] as String?) ?? ''),
                subtitle: Text(
                  '${v['item_count'] ?? 0} item${(v['item_count'] ?? 0) == 1 ? '' : 's'} • ${(v['sandbox_path'] as String?) ?? ''}',
                ),
                onTap: () => Navigator.pop(ctx, v['name'] as String),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !context.mounted) return;
    if (picked == '__create__') {
      await _promptCreateVolume(context);
    } else {
      await _attachVolume(context, name: picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final serverVolumes = _parseList(row['shared_volumes']);
    final availableVolumes = _parseList(row['available_shared_volumes']);
    final localVolumes = useState<List<Map<String, dynamic>>>(serverVolumes);
    final expanded = useState<bool>(true);
    final expandedRowNames = useState<Set<String>>(<String>{});

    useEffect(() {
      localVolumes.value = serverVolumes;
      return null;
    }, [pubkey, jsonEncode(serverVolumes)]);

    final volumes = localVolumes.value;

    return AppListCard(
      outlined: true,
      labelOverArtwork: true,
      label: 'Shared volumes',
      horizontalPadding: 0,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Grid.xxs,
            vertical: Grid.xxs,
          ),
          child: Row(
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  expanded.value ? Icons.expand_less : Icons.expand_more,
                ),
                tooltip: expanded.value
                    ? 'Collapse shared volumes'
                    : 'Expand shared volumes',
                onPressed: () => expanded.value = !expanded.value,
              ),
              Expanded(
                child: GestureDetector(
                  onTap: () => expanded.value = !expanded.value,
                  child: Text(
                    volumes.isEmpty
                        ? 'No shared volumes'
                        : '${volumes.length} shared volume${volumes.length == 1 ? '' : 's'}',
                    style: context.textTheme.bodyMedium,
                  ),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.create_new_folder_outlined),
                tooltip: 'Attach or create shared volume',
                onPressed: controller.busy
                    ? null
                    : () => _pickOrCreateVolume(
                        context,
                        volumes,
                        availableVolumes,
                      ),
              ),
            ],
          ),
        ),
        if (expanded.value && volumes.isNotEmpty)
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: volumes.length,
            onReorder: (oldIndex, newIndex) {
              if (controller.busy) return;
              final next = List<Map<String, dynamic>>.from(volumes);
              if (newIndex > oldIndex) newIndex -= 1;
              final item = next.removeAt(oldIndex);
              next.insert(newIndex, item);
              localVolumes.value = next;
              _saveList(context, next);
            },
            itemBuilder: (context, index) {
              final v = volumes[index];
              final name = (v['name'] as String?) ?? 'volume-$index';
              final enabled = v['enabled'] == true;
              final isReadOnly = v['mode'] == 'ro';
              final sandboxPath =
                  (v['sandbox_path'] as String?) ?? '/home/user/shared/$name';
              final isRowExpanded = expandedRowNames.value.contains(name);

              return Column(
                key: ValueKey(name),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Grid.xxs,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        ReorderableDragStartListener(
                          index: index,
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 4),
                            child: Icon(Icons.drag_handle, size: 20),
                          ),
                        ),
                        Transform.scale(
                          scale: 0.78,
                          child: Switch.adaptive(
                            value: enabled,
                            onChanged: controller.busy
                                ? null
                                : (val) {
                                    final next = [
                                      for (final item in volumes)
                                        if (item['name'] == name)
                                          {...item, 'enabled': val}
                                        else
                                          item,
                                    ];
                                    localVolumes.value = next;
                                    _saveList(context, next);
                                  },
                          ),
                        ),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            width: 30,
                            height: 30,
                            color: Theme.of(
                              context,
                            ).colorScheme.surfaceContainerHighest,
                            alignment: Alignment.center,
                            child: Icon(
                              isReadOnly
                                  ? Icons.folder_outlined
                                  : Icons.folder_shared_outlined,
                              size: 18,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.textTheme.bodyMedium,
                          ),
                        ),
                        Text(
                          isReadOnly ? 'RO' : 'RW',
                          style: context.textTheme.bodySmall,
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          icon: Icon(
                            isRowExpanded
                                ? Icons.expand_less
                                : Icons.expand_more,
                            size: 20,
                          ),
                          onPressed: () {
                            final next = Set<String>.from(
                              expandedRowNames.value,
                            );
                            if (isRowExpanded) {
                              next.remove(name);
                            } else {
                              next.add(name);
                            }
                            expandedRowNames.value = next;
                          },
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          icon: const Icon(Icons.close, size: 18),
                          tooltip: 'Detach shared volume',
                          onPressed: controller.busy
                              ? null
                              : () {
                                  final next = volumes
                                      .where((item) => item['name'] != name)
                                      .toList();
                                  localVolumes.value = next;
                                  _saveList(context, next);
                                },
                        ),
                      ],
                    ),
                  ),
                  if (isRowExpanded)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        Grid.xs,
                        0,
                        Grid.xs,
                        Grid.xxs,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            enabled
                                ? (isReadOnly
                                      ? 'Mounted read-only in sandbox'
                                      : 'Mounted read-write in sandbox')
                                : 'Disabled (not mounted in sandbox)',
                            style: context.textTheme.bodySmall,
                          ),
                          Text(
                            sandboxPath,
                            style: context.textTheme.bodySmall?.copyWith(
                              fontFamily: 'GeistMono',
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: Grid.xxs,
                            children: [
                              ChoiceChip(
                                label: const Text('Read-write'),
                                selected: !isReadOnly,
                                onSelected: controller.busy || !isReadOnly
                                    ? null
                                    : (_) {
                                        final next = [
                                          for (final item in volumes)
                                            if (item['name'] == name)
                                              {...item, 'mode': 'rw'}
                                            else
                                              item,
                                        ];
                                        localVolumes.value = next;
                                        _saveList(context, next);
                                      },
                              ),
                              ChoiceChip(
                                label: const Text('Read-only'),
                                selected: isReadOnly,
                                onSelected: controller.busy || isReadOnly
                                    ? null
                                    : (_) {
                                        final next = [
                                          for (final item in volumes)
                                            if (item['name'] == name)
                                              {...item, 'mode': 'ro'}
                                            else
                                              item,
                                        ];
                                        localVolumes.value = next;
                                        _saveList(context, next);
                                      },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}
