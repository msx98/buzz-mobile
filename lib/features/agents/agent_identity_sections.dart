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
    this.includeActivity = true,
    super.key,
  });

  final String pubkey;
  final RemoteAgentController controller;
  final bool includeActivity;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    useListenable(controller);
    useListenable(controller.account.subjectChanges);
    final community = ref.watch(activeCommunityProvider).asData?.value;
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
        if (canEditRemote && includeActivity)
          AgentActivityCard(
            pubkey: pubkey,
            row: row,
            community: community,
            controller: controller,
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

const _periodicIntervalPresets = <int, String>{
  300: '5 minutes',
  900: '15 minutes',
  1800: '30 minutes',
  3600: '1 hour',
  14400: '4 hours',
};

const _dutyCycleWindowPresets = <int, String>{
  900: '15 minutes',
  3600: '1 hour',
  14400: '4 hours',
  86400: '24 hours',
};

const _priorityPresets = <(String, int)>[
  ('Low', 0),
  ('Normal', 50),
  ('High', 100),
];

class AgentActivityCard extends HookWidget {
  const AgentActivityCard({
    required this.pubkey,
    required this.row,
    required this.community,
    required this.controller,
  });

  final String pubkey;
  final Map<String, dynamic> row;
  final Community community;
  final RemoteAgentController controller;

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

  static String _formatDurationSummary(double dutyCycle, int windowSec) {
    final activeSec = (dutyCycle * windowSec).round();
    final activeMin = (activeSec / 60).round();
    final windowMin = (windowSec / 60).round();
    if (windowSec >= 14400 && windowSec % 3600 == 0 && activeMin >= 60 && activeMin % 60 == 0) {
      final ah = activeMin ~/ 60;
      final wh = windowSec ~/ 3600;
      return '$ah ${ah == 1 ? 'hour' : 'hours'} of activity per $wh hours.';
    }
    return '$activeMin ${activeMin == 1 ? 'minute' : 'minutes'} of activity per $windowMin minutes.';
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

  static bool _isPresetPriority(int p) => p == 0 || p == 50 || p == 100;

  @override
  Widget build(BuildContext context) {
    final rawActivity = row['activity'] is Map
        ? Map<String, dynamic>.from(row['activity'] as Map)
        : const <String, dynamic>{};
    final rawState = row['activity_state'] is Map
        ? Map<String, dynamic>.from(row['activity_state'] as Map)
        : const <String, dynamic>{};

    final serverMode = (rawActivity['mode'] as String?)?.trim().toLowerCase() ?? 'continuous';
    final initialMode = const {'on_demand', 'periodic', 'duty_cycle', 'continuous'}.contains(serverMode)
        ? serverMode
        : 'continuous';
    final serverInterval = _asInt(rawActivity['interval_sec'], 1800).clamp(60, 86400);
    final serverDuty = _asDouble(rawActivity['duty_cycle'], 0.25).clamp(0.05, 1.0);
    final serverWindow = _asInt(rawActivity['window_sec'], 3600).clamp(300, 86400);
    final serverPriority = _asInt(rawActivity['priority'], 50).clamp(-1000, 10000);

    final selectedMode = useState<String>(initialMode);
    final selectedInterval = useState<int>(serverInterval);
    final selectedDuty = useState<double>((serverDuty * 20).round() / 20.0);
    final selectedWindow = useState<int>(serverWindow);
    final isCustomPriority = useState<bool>(!_isPresetPriority(serverPriority));
    final selectedPriority = useState<int>(serverPriority);
    final customPriorityController = useTextEditingController(
      text: serverPriority.toString(),
    );
    final customPriorityText = useValueListenable(customPriorityController).text;

    useEffect(() {
      selectedMode.value = initialMode;
      selectedInterval.value = serverInterval;
      selectedDuty.value = (serverDuty * 20).round() / 20.0;
      selectedWindow.value = serverWindow;
      selectedPriority.value = serverPriority;
      isCustomPriority.value = !_isPresetPriority(serverPriority);
      if (customPriorityController.text != serverPriority.toString()) {
        customPriorityController.text = serverPriority.toString();
      }
      return null;
    }, [pubkey, initialMode, serverInterval, serverDuty, serverWindow, serverPriority]);

    final parsedCustomPriority = int.tryParse(customPriorityText.trim());
    final effectivePriority = isCustomPriority.value
        ? parsedCustomPriority
        : selectedPriority.value;
    final validPriority =
        effectivePriority != null &&
        effectivePriority >= -1000 &&
        effectivePriority <= 10000;

    final hasChanges =
        selectedMode.value != initialMode ||
        selectedInterval.value != serverInterval ||
        (selectedDuty.value - serverDuty).abs() > 0.009 ||
        selectedWindow.value != serverWindow ||
        (validPriority && effectivePriority != serverPriority);

    final intervalOptions = <int, String>{
      if (!_periodicIntervalPresets.containsKey(selectedInterval.value))
        selectedInterval.value: '${(selectedInterval.value / 60).round()} minutes',
      ..._periodicIntervalPresets,
    };
    final windowOptions = <int, String>{
      if (!_dutyCycleWindowPresets.containsKey(selectedWindow.value))
        selectedWindow.value: '${(selectedWindow.value / 60).round()} minutes',
      ..._dutyCycleWindowPresets,
    };

    final liveState = (rawState['state'] as String?)?.toLowerCase() ?? 'idle';
    final liveSummary = (rawState['summary'] as String?)?.trim() ?? '';
    final liveStartedAt = _asInt(rawState['started_at'], 0);
    final bucketSec = _asDouble(rawState['bucket_sec'], 0);
    final bucketCap = _asDouble(rawState['bucket_capacity_sec'], 0);
    final recentRaw = rawState['recent_activity'];
    final recentEntries = recentRaw is List
        ? [
            for (final item in recentRaw.take(5))
              if (item is Map) Map<String, dynamic>.from(item),
          ]
        : const <Map<String, dynamic>>[];

    final (Color dotColor, String stateLabel) = switch (liveState) {
      'working' => (const Color(0xFF22C55E), 'Working'),
      'queued' => (const Color(0xFFF59E0B), 'Queued'),
      'resting' => (context.colors.onSurfaceVariant, 'Resting'),
      _ => (context.colors.outline, 'Idle'),
    };

    final dutyPct = (selectedDuty.value * 100).round();

    Widget modeOption(String value, String label) {
      final selected = selectedMode.value == value;
      return InkWell(
        borderRadius: BorderRadius.circular(Radii.sm),
        onTap: controller.busy ? null : () => selectedMode.value = value,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
          child: Row(
            children: [
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected
                        ? context.colors.onSurface
                        : context.colors.outlineVariant,
                    width: selected ? 6 : 1.5,
                  ),
                ),
              ),
              const SizedBox(width: Grid.twelve),
              Text(
                label,
                style: context.textTheme.bodyLarge?.copyWith(
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      );
    }

    Widget priorityPill({
      required String label,
      required bool selected,
      required VoidCallback? onTap,
    }) {
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.sm),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
            decoration: BoxDecoration(
              color: selected
                  ? context.colors.surfaceContainerHighest
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(Radii.sm),
            ),
            alignment: Alignment.center,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.textTheme.labelLarge?.copyWith(
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected
                    ? context.colors.onSurface
                    : context.colors.onSurfaceVariant,
              ),
            ),
          ),
        ),
      );
    }

    return AppListCard(
      outlined: true,
      labelOverArtwork: true,
      label: 'Agent activity',
      horizontalPadding: 0,
      children: [
        Padding(
          padding: const EdgeInsets.all(Grid.xs),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Live status bar
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: Grid.twelve,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: context.colors.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(Radii.sm),
                  border: Border.all(
                    color: context.colors.outlineVariant.withValues(alpha: 0.4),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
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
                        const SizedBox(width: 8),
                        Text(
                          stateLabel,
                          style: context.textTheme.labelLarge?.copyWith(
                            color: liveState == 'working'
                                ? const Color(0xFF22C55E)
                                : context.colors.onSurface,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Spacer(),
                        if (selectedMode.value == 'duty_cycle' && bucketCap > 0)
                          Text(
                            'Budget ${(bucketSec / 60).toStringAsFixed(1)} / ${(bucketCap / 60).round()}m',
                            style: context.textTheme.labelSmall?.copyWith(
                              color: context.colors.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                    if (liveSummary.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        liveSummary,
                        style: context.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (liveStartedAt > 0) ...[
                        const SizedBox(height: 2),
                        Text(
                          _formatElapsed(liveStartedAt),
                          style: context.textTheme.bodySmall?.copyWith(
                            color: context.colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              const SizedBox(height: Grid.xs),

              // 4 activity modes
              modeOption('on_demand', 'On demand'),
              modeOption('periodic', 'Periodic'),
              modeOption('duty_cycle', 'Duty cycle'),
              modeOption('continuous', 'Continuous'),

              const SizedBox(height: Grid.xs),

              // Mode-specific configuration
              if (selectedMode.value == 'on_demand')
                Text(
                  'Only execute in response to messages, tasks or explicit triggers.',
                  style: context.textTheme.bodySmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),

              if (selectedMode.value == 'periodic') ...[
                Text(
                  'Wake up every',
                  style: context.textTheme.bodySmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                DropdownButtonFormField<int>(
                  initialValue: selectedInterval.value,
                  isExpanded: true,
                  items: [
                    for (final entry in intervalOptions.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                  ],
                  onChanged: controller.busy
                      ? null
                      : (value) {
                          if (value != null) selectedInterval.value = value;
                        },
                ),
                const SizedBox(height: 8),
                Text(
                  'Each wake-up opens the internal monologue to decide where to work.',
                  style: context.textTheme.bodySmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
              ],

              if (selectedMode.value == 'duty_cycle') ...[
                Divider(
                  color: context.colors.outlineVariant.withValues(alpha: 0.4),
                  height: Grid.md,
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Target activity',
                      style: context.textTheme.bodyMedium?.copyWith(
                        color: context.colors.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      '$dutyPct%',
                      style: context.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: selectedDuty.value.clamp(0.05, 1.0),
                  min: 0.05,
                  max: 1.0,
                  divisions: 19,
                  onChanged: controller.busy
                      ? null
                      : (v) => selectedDuty.value = (v * 20).round() / 20.0,
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '5%',
                      style: context.textTheme.labelSmall?.copyWith(
                        color: context.colors.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      '50%',
                      style: context.textTheme.labelSmall?.copyWith(
                        color: context.colors.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      '100%',
                      style: context.textTheme.labelSmall?.copyWith(
                        color: context.colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Grid.xs),
                Text(
                  'Accounting window',
                  style: context.textTheme.bodySmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                DropdownButtonFormField<int>(
                  initialValue: selectedWindow.value,
                  isExpanded: true,
                  items: [
                    for (final entry in windowOptions.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                  ],
                  onChanged: controller.busy
                      ? null
                      : (value) {
                          if (value != null) selectedWindow.value = value;
                        },
                ),
                const SizedBox(height: Grid.xs),
                // 4-segment visual duty-cycle distribution box
                Container(
                  padding: const EdgeInsets.all(Grid.twelve),
                  decoration: BoxDecoration(
                    color: context.colors.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(Radii.sm),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          for (var i = 0; i < 4; i++) ...[
                            if (i > 0) const SizedBox(width: 6),
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(4),
                                child: SizedBox(
                                  height: 18,
                                  child: Row(
                                    children: [
                                      Expanded(
                                        flex: dutyPct.clamp(1, 100),
                                        child: Container(
                                          color: const Color(0xFF22C55E),
                                        ),
                                      ),
                                      if (dutyPct < 100)
                                        Expanded(
                                          flex: (100 - dutyPct).clamp(1, 100),
                                          child: Container(
                                            color: context.colors.surfaceContainerHigh,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: Color(0xFF22C55E),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Active',
                            style: context.textTheme.labelSmall?.copyWith(
                              color: context.colors.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: context.colors.outline,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Resting',
                            style: context.textTheme.labelSmall?.copyWith(
                              color: context.colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _formatDurationSummary(selectedDuty.value, selectedWindow.value),
                        style: context.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Illustrative distribution of activity.',
                        style: context.textTheme.bodySmall?.copyWith(
                          color: context.colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              if (selectedMode.value == 'continuous')
                Text(
                  'Remain eligible for execution whenever actionable work exists.',
                  style: context.textTheme.bodySmall?.copyWith(
                    color: context.colors.onSurfaceVariant,
                  ),
                ),

              Divider(
                color: context.colors.outlineVariant.withValues(alpha: 0.4),
                height: Grid.lg,
              ),

              // Scheduling priority (Low=0 / Normal=50 / High=100 / Custom)
              Text(
                'Scheduling priority',
                style: context.textTheme.bodyMedium?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: context.colors.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(Radii.sm),
                ),
                child: Row(
                  children: [
                    for (final (label, value) in _priorityPresets)
                      priorityPill(
                        label: label,
                        selected: !isCustomPriority.value && selectedPriority.value == value,
                        onTap: controller.busy
                            ? null
                            : () {
                                isCustomPriority.value = false;
                                selectedPriority.value = value;
                                customPriorityController.text = value.toString();
                              },
                      ),
                    priorityPill(
                      label: 'Custom',
                      selected: isCustomPriority.value,
                      onTap: controller.busy
                          ? null
                          : () {
                              isCustomPriority.value = true;
                            },
                    ),
                  ],
                ),
              ),
              if (isCustomPriority.value) ...[
                const SizedBox(height: Grid.xs),
                TextFormField(
                  controller: customPriorityController,
                  enabled: !controller.busy,
                  keyboardType: const TextInputType.numberWithOptions(signed: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'^-?\d*')),
                  ],
                  decoration: const InputDecoration(
                    labelText: 'Custom priority value',
                    helperText: 'Low = 0, Normal = 50, High = 100 (-1000 to 10000)',
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                'Interactive requests always preempt background activity.',
                style: context.textTheme.bodySmall?.copyWith(
                  color: context.colors.onSurfaceVariant,
                ),
              ),

              const SizedBox(height: Grid.xs),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: controller.busy || !hasChanges || !validPriority
                      ? null
                      : () async {
                          final subject = controller.currentSubject;
                          final saved = await controller.updateAgentActivity(
                            community: community,
                            pubkey: pubkey,
                            mode: selectedMode.value,
                            intervalSec: selectedInterval.value,
                            dutyCycle: selectedDuty.value,
                            windowSec: selectedWindow.value,
                            priority: effectivePriority,
                            isCurrent: () =>
                                context.mounted &&
                                controller.currentSubject == subject,
                          );
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showFeedbackSnackBar(
                              SnackBar(
                                content: Text(
                                  saved
                                      ? 'Activity settings saved.'
                                      : controller.error ??
                                          'Could not save activity settings.',
                                ),
                              ),
                            );
                          }
                        },
                  child: const Text('Save'),
                ),
              ),

              if (recentEntries.isNotEmpty) ...[
                Divider(
                  color: context.colors.outlineVariant.withValues(alpha: 0.4),
                  height: Grid.lg,
                ),
                Text(
                  'Recent activity',
                  style: context.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                for (final entry in recentEntries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(
                            (entry['kind'] == 'switch' ||
                                    entry['kind'] == 'monologue_switch')
                                ? Icons.swap_horiz_rounded
                                : (entry['kind'] == 'yield' ||
                                      entry['kind'] == 'monologue_yield')
                                ? Icons.bedtime_outlined
                                : Icons.show_chart_rounded,
                            size: 16,
                            color: context.colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                (entry['summary'] as String?) ?? '',
                                style: context.textTheme.bodySmall,
                              ),
                              Text(
                                _formatRelativeTime(_asInt(entry['ts'], 0)),
                                style: context.textTheme.labelSmall?.copyWith(
                                  color: context.colors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
