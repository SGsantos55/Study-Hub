import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:gal/gal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfx/pdfx.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/database.dart';
import '../../data/repository_exception.dart';
import 'study_hub_repository.dart';
import 'study_hub_screen.dart';
import 'notes_speech.dart';

final photoGallerySaverProvider = Provider<Future<void> Function(String)>(
  (ref) =>
      (path) => Gal.putImage(path, album: 'Study Hub'),
);

const _galleryChannel = MethodChannel('mobile_todo/gallery');

final photoInGalleryProvider = Provider<Future<bool> Function(String)>(
  (ref) => (path) async {
    try {
      final found = await _galleryChannel.invokeMethod<bool>('imageExists', {
        'baseName': p.basenameWithoutExtension(path),
      });
      return found ?? false;
    } catch (_) {
      return false;
    }
  },
);

class SubjectDetailScreen extends ConsumerWidget {
  const SubjectDetailScreen({super.key, required this.subjectId});

  final int subjectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final subject = ref.watch(subjectProvider(subjectId));
    return subject.when(
      loading: () =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
      error: (error, _) => Scaffold(
        appBar: AppBar(),
        body: Center(child: Text('Failed: $error')),
      ),
      data: (value) {
        if (value == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(child: Text('Subject not found.')),
          );
        }
        return DefaultTabController(
          length: 3,
          child: Scaffold(
            appBar: AppBar(
              title: Text(value.name),
              leading: BackButton(onPressed: () => context.go('/study')),
              actions: [
                PopupMenuButton<String>(
                  onSelected: (action) =>
                      _onAction(context, ref, value, action),
                  itemBuilder: (context) => [
                    const PopupMenuItem(value: 'rename', child: Text('Rename')),
                    PopupMenuItem(
                      value: 'lock',
                      child: Text(
                        value.isLocked
                            ? 'Remove fingerprint lock'
                            : 'Lock with fingerprint',
                      ),
                    ),
                    const PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              ],
              bottom: const TabBar(
                tabs: [
                  Tab(text: 'Resources'),
                  Tab(text: 'Photos'),
                  Tab(text: 'Notes'),
                ],
              ),
            ),
            body: TabBarView(
              children: [
                _ResourcesTab(subjectId: subjectId),
                _PhotosTab(subjectId: subjectId),
                _NotesTab(subjectId: subjectId),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _onAction(
    BuildContext context,
    WidgetRef ref,
    Subject subject,
    String action,
  ) async {
    final repository = ref.read(studyHubRepositoryProvider);
    if (action == 'lock') {
      final enabling = !subject.isLocked;
      if (!await authenticateWithFingerprint(
        context,
        ref,
        enabling ? 'Lock ${subject.name}' : 'Unlock ${subject.name}',
      )) {
        return;
      }
      await repository.setSubjectLocked(subject.id, enabling);
      ref.invalidate(subjectProvider(subject.id));
      ref.invalidate(subjectsProvider);
      return;
    }
    if (action == 'rename') {
      final name = await askText(
        context,
        title: 'Rename subject',
        initial: subject.name,
      );
      if (name == null) {
        return;
      }
      try {
        await repository.renameSubject(subject.id, name);
        ref.invalidate(subjectProvider(subject.id));
        ref.invalidate(subjectsProvider);
      } on RepositoryException catch (error) {
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(error.message)));
        }
      }
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete subject?'),
        content: const Text('Its links, PDFs, and notes will be removed.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    await repository.deleteSubject(subject.id);
    ref.invalidate(subjectsProvider);
    if (context.mounted) {
      context.go('/study');
    }
  }
}

class _ResourcesTab extends ConsumerWidget {
  const _ResourcesTab({required this.subjectId});

  final int subjectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final links = ref.watch(subjectLinksProvider(subjectId));
    final files = ref.watch(subjectFilesProvider(subjectId));

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
      children: [
        _ResourceSectionHeader(
          'Links',
          count: links.value?.length,
          action: TextButton.icon(
            onPressed: () => _addLink(context, ref),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Add link'),
          ),
        ),
        const SizedBox(height: 10),
        links.when(
          data: (items) => items.isEmpty
              ? const _ResourceEmpty(
                  icon: Icons.link_rounded,
                  label: 'No links yet',
                )
              : _ResourceGroup(
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      if (i > 0) const Divider(height: 1, indent: 68),
                      _ResourceRow(
                        icon: Icons.link_rounded,
                        title: items[i].title,
                        subtitle: items[i].url,
                        onTap: () => launchUrl(
                          Uri.parse(items[i].url),
                          mode: LaunchMode.externalApplication,
                        ),
                        onRemove: () async {
                          await ref
                              .read(studyHubRepositoryProvider)
                              .deleteLink(items[i].id);
                          ref.invalidate(subjectLinksProvider(subjectId));
                        },
                      ),
                    ],
                  ],
                ),
          loading: () => const _ResourceLoading(),
          error: (error, _) => _ResourceError(
            onRetry: () => ref.invalidate(subjectLinksProvider(subjectId)),
          ),
        ),
        const SizedBox(height: 24),
        const Divider(height: 1),
        const SizedBox(height: 20),
        _ResourceSectionHeader(
          'PDFs',
          count: files.value?.length,
          action: TextButton.icon(
            onPressed: () => _attach(context, ref),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Add PDF'),
          ),
        ),
        const SizedBox(height: 10),
        files.when(
          data: (items) => items.isEmpty
              ? const _ResourceEmpty(
                  icon: Icons.picture_as_pdf_outlined,
                  label: 'No PDFs yet',
                )
              : _ResourceGroup(
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      if (i > 0) const Divider(height: 1, indent: 68),
                      _ResourceRow(
                        icon: Icons.picture_as_pdf_outlined,
                        isPdf: true,
                        title: items[i].name,
                        subtitle: 'PDF',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => _PdfViewerScreen(file: items[i]),
                          ),
                        ),
                        onRemove: () async {
                          await ref
                              .read(studyHubRepositoryProvider)
                              .deleteFile(items[i]);
                          ref.invalidate(subjectFilesProvider(subjectId));
                        },
                      ),
                    ],
                  ],
                ),
          loading: () => const _ResourceLoading(),
          error: (error, _) => _ResourceError(
            onRetry: () => ref.invalidate(subjectFilesProvider(subjectId)),
          ),
        ),
      ],
    );
  }

  Future<void> _addLink(BuildContext context, WidgetRef ref) async {
    final title = TextEditingController();
    final url = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add link'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: url,
              autofocus: true,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Link',
                hintText: 'Paste link',
                prefixIcon: Icon(Icons.link_rounded),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: title,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText: 'Title (optional)',
                prefixIcon: Icon(Icons.title_rounded),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    final titleText = title.text;
    final urlText = url.text;
    title.dispose();
    url.dispose();
    if (ok != true) {
      return;
    }
    try {
      await ref
          .read(studyHubRepositoryProvider)
          .addLink(subjectId, titleText, urlText);
      ref.invalidate(subjectLinksProvider(subjectId));
    } on RepositoryException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  Future<void> _attach(BuildContext context, WidgetRef ref) async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    final path = picked?.path;
    if (picked == null || path == null) {
      return;
    }
    await ref
        .read(studyHubRepositoryProvider)
        .attachFile(subjectId, sourcePath: path, name: picked.name);
    ref.invalidate(subjectFilesProvider(subjectId));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('PDF added to this subject')),
      );
    }
  }
}

class _NotesTab extends ConsumerStatefulWidget {
  const _NotesTab({required this.subjectId});

  final int subjectId;

  @override
  ConsumerState<_NotesTab> createState() => _NotesTabState();
}

class _NotesTabState extends ConsumerState<_NotesTab> {
  final TextEditingController _controller = TextEditingController();
  late final StudyHubRepository _repository;
  late final NotesSpeechService _speechService;
  Timer? _debounce;
  TextEditingValue? _dictationBaseValue;
  bool _loaded = false;
  bool _dirty = false;
  bool _saving = false;
  bool _startingDictation = false;
  bool _listening = false;
  bool _finishingDictation = false;
  String? _speechMessage;

  @override
  void initState() {
    super.initState();
    _repository = ref.read(studyHubRepositoryProvider);
    _speechService = ref.read(notesSpeechServiceProvider);
    _load();
  }

  Future<void> _load() async {
    final subject = await _repository.subject(widget.subjectId);
    if (!mounted) {
      return;
    }
    setState(() {
      _controller.text = subject?.notes ?? '';
      _loaded = true;
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    if (_listening || _finishingDictation) {
      unawaited(_speechService.cancel());
    }
    if (_dirty) {
      unawaited(_repository.saveNotes(widget.subjectId, _controller.text));
    }
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String _) {
    _dirty = true;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _save);
  }

  Future<void> _save() async {
    _dirty = false;
    if (mounted) {
      setState(() => _saving = true);
    }
    await _repository.saveNotes(widget.subjectId, _controller.text);
    if (mounted) {
      setState(() => _saving = false);
    }
  }

  Future<void> _toggleDictation() async {
    if (_listening) {
      setState(() {
        _listening = false;
        _finishingDictation = true;
      });
      try {
        await _speechService.stop();
      } catch (_) {
        if (mounted) {
          _showSpeechMessage('Could not stop dictation. Try again.');
        }
      }
      return;
    }
    if (_startingDictation) {
      return;
    }

    setState(() {
      _startingDictation = true;
      _speechMessage = null;
      _dictationBaseValue = _controller.value;
    });
    try {
      final available = await _speechService.initialize(
        onStatus: _onSpeechStatus,
        onError: _onSpeechError,
      );
      if (!mounted) {
        return;
      }
      if (!available) {
        _showSpeechMessage(
          'Offline dictation is unavailable. Check microphone permission and Android offline speech settings.',
        );
        return;
      }
      setState(() {
        _startingDictation = false;
        _listening = true;
        _finishingDictation = false;
      });
      await _speechService.listen(onResult: _onSpeechResult);
    } on PlatformException catch (error) {
      if (mounted) {
        _showSpeechMessage(_speechErrorMessage(error.message ?? error.code));
      }
    } catch (_) {
      if (mounted) {
        _showSpeechMessage(
          'Could not start dictation. Check microphone access and Android speech settings.',
        );
      }
    } finally {
      if (mounted && _startingDictation) {
        setState(() => _startingDictation = false);
      }
    }
  }

  void _onSpeechStatus(String status) {
    if (!mounted) {
      return;
    }
    if (status == 'listening') {
      setState(() {
        _startingDictation = false;
        _listening = true;
        _finishingDictation = false;
      });
    } else if (status == 'notListening' &&
        (_listening || _finishingDictation)) {
      setState(() {
        _listening = false;
        _finishingDictation = true;
      });
    } else if (status == 'done') {
      setState(() {
        _startingDictation = false;
        _listening = false;
        _finishingDictation = false;
      });
    }
  }

  void _onSpeechError(String error) {
    if (mounted) {
      _showSpeechMessage(_speechErrorMessage(error));
    }
  }

  String _speechErrorMessage(String error) {
    final message = error.toLowerCase();
    if (message.contains('permission') || message.contains('audio')) {
      return 'Microphone permission is required. Allow it, then retry.';
    }
    if (message.contains('no_match') || message.contains('no match')) {
      return 'No speech detected. Try again.';
    }
    if (message.contains('network') || message.contains('on-device')) {
      return 'Offline recognition is unavailable. Check the Android speech service and language pack.';
    }
    return 'Dictation failed. Check microphone access and try again.';
  }

  void _onSpeechResult(String words, bool isFinal) {
    final base = _dictationBaseValue;
    if (!mounted) {
      return;
    }
    if (base != null && words.trim().isNotEmpty) {
      _controller.value = insertDictatedText(base, words);
      _onChanged(_controller.text);
    }
    if (isFinal) {
      setState(() {
        _listening = false;
        _finishingDictation = false;
      });
    }
  }

  void _showSpeechMessage(String message) {
    setState(() {
      _startingDictation = false;
      _listening = false;
      _finishingDictation = false;
      _speechMessage = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Center(child: CircularProgressIndicator());
    }
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Container(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border.all(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          children: [
            _DictationToolbar(
              starting: _startingDictation,
              listening: _listening,
              finishing: _finishingDictation,
              saving: _saving || _dirty,
              onPressed: _toggleDictation,
            ),
            if (_speechMessage != null)
              _SpeechErrorBanner(
                message: _speechMessage!,
                onDismiss: () => setState(() => _speechMessage = null),
              ),
            Divider(height: 1, color: colors.outlineVariant),
            Expanded(
              child: TextField(
                controller: _controller,
                onChanged: _onChanged,
                readOnly:
                    _listening || _startingDictation || _finishingDictation,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                decoration: const InputDecoration(
                  hintText: 'Write your notes here…',
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.fromLTRB(16, 14, 16, 16),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DictationToolbar extends StatelessWidget {
  const _DictationToolbar({
    required this.starting,
    required this.listening,
    required this.finishing,
    required this.saving,
    required this.onPressed,
  });

  final bool starting;
  final bool listening;
  final bool finishing;
  final bool saving;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 360;
        final busy = starting || finishing;
        final actionLabel = starting
            ? 'Starting dictation'
            : finishing
            ? 'Finishing dictation'
            : listening
            ? 'Stop dictation'
            : 'Dictate note';
        final actionIcon = busy
            ? SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.primary,
                ),
              )
            : Icon(listening ? Icons.stop_rounded : Icons.mic_rounded);

        return Padding(
          padding: EdgeInsets.fromLTRB(compact ? 12 : 16, 8, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Notes',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (listening)
                const _ListeningIndicator()
              else
                _SaveIndicator(saving: saving, compact: compact),
              SizedBox(width: compact ? 4 : 8),
              if (compact)
                IconButton.filledTonal(
                  onPressed: busy ? null : onPressed,
                  tooltip: actionLabel,
                  icon: actionIcon,
                )
              else if (busy)
                FilledButton.tonalIcon(
                  onPressed: null,
                  icon: actionIcon,
                  label: Text(starting ? 'Starting' : 'Finishing'),
                )
              else if (listening)
                FilledButton.icon(
                  onPressed: onPressed,
                  icon: actionIcon,
                  label: const Text('Stop'),
                )
              else
                FilledButton.tonalIcon(
                  onPressed: onPressed,
                  icon: actionIcon,
                  label: const Text('Dictate'),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _ListeningIndicator extends StatelessWidget {
  const _ListeningIndicator();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      label: 'Listening to speech',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: Icon(
              Icons.circle,
              key: const ValueKey('listening'),
              size: 9,
              color: colors.error,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            'Listening',
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: colors.error, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _SaveIndicator extends StatelessWidget {
  const _SaveIndicator({required this.saving, required this.compact});

  final bool saving;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final icon = Icon(
      saving ? Icons.sync_rounded : Icons.check_circle_outline_rounded,
      size: 16,
      color: saving ? colors.onSurfaceVariant : colors.primary,
    );
    if (compact) {
      return Tooltip(
        message: saving ? 'Saving notes' : 'Notes saved',
        child: icon,
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        icon,
        const SizedBox(width: 4),
        Text(
          saving ? 'Saving' : 'Saved',
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ],
    );
  }
}

class _SpeechErrorBanner extends StatelessWidget {
  const _SpeechErrorBanner({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Container(
        decoration: BoxDecoration(
          color: colors.errorContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        padding: const EdgeInsets.only(left: 10, top: 6, bottom: 6, right: 4),
        child: Row(
          children: [
            Icon(
              Icons.info_outline_rounded,
              size: 18,
              color: colors.onErrorContainer,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.onErrorContainer),
              ),
            ),
            IconButton(
              tooltip: 'Dismiss message',
              visualDensity: VisualDensity.compact,
              onPressed: onDismiss,
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}

class _PhotosTab extends ConsumerWidget {
  const _PhotosTab({required this.subjectId});

  final int subjectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photos =
        ref.watch(subjectPhotosProvider(subjectId)).value ??
        const <SubjectPhoto>[];
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FloatingActionButton.small(
            heroTag: 'import_photo',
            tooltip: 'Import from phone',
            onPressed: () => _import(context, ref),
            child: const Icon(Icons.photo_library_outlined),
          ),
          const SizedBox(height: 12),
          FloatingActionButton.extended(
            heroTag: 'capture_photo',
            onPressed: () => _capture(context, ref),
            icon: const Icon(Icons.photo_camera_outlined),
            label: const Text('Capture'),
          ),
        ],
      ),
      body: photos.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'No photos yet. Capture the whiteboard or import photos from your phone.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : GridView.builder(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
              ),
              itemCount: photos.length,
              itemBuilder: (context, index) {
                final photo = photos[index];
                return GestureDetector(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => _PhotoViewerScreen(
                        photo: photo,
                        subjectId: subjectId,
                      ),
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.file(
                          File(photo.path),
                          fit: BoxFit.cover,
                          cacheWidth: 400,
                          errorBuilder: (context, error, stack) =>
                              const Icon(Icons.broken_image_outlined),
                        ),
                        if (photo.name != null)
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              width: double.infinity,
                              color: Colors.black54,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 3,
                              ),
                              child: Text(
                                photo.name!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }

  Future<void> _import(BuildContext context, WidgetRef ref) async {
    final picked = await ImagePicker().pickMultiImage();
    if (picked.isEmpty) {
      return;
    }
    final repository = ref.read(studyHubRepositoryProvider);
    for (final image in picked) {
      await repository.addPhoto(subjectId, sourcePath: image.path);
    }
    ref.invalidate(subjectPhotosProvider(subjectId));
  }

  Future<void> _capture(BuildContext context, WidgetRef ref) async {
    final shot = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 92,
    );
    if (shot == null) {
      return;
    }
    await ref
        .read(studyHubRepositoryProvider)
        .addPhoto(subjectId, sourcePath: shot.path);
    ref.invalidate(subjectPhotosProvider(subjectId));
  }
}

class _PhotoViewerScreen extends ConsumerStatefulWidget {
  const _PhotoViewerScreen({required this.photo, required this.subjectId});

  final SubjectPhoto photo;
  final int subjectId;

  @override
  ConsumerState<_PhotoViewerScreen> createState() => _PhotoViewerScreenState();
}

class _PhotoViewerScreenState extends ConsumerState<_PhotoViewerScreen> {
  late String? _name = widget.photo.name;

  Future<void> _rename() async {
    final value = await askText(
      context,
      title: 'Rename photo',
      initial: _name,
      label: 'Photo name',
    );
    if (value == null) {
      return;
    }
    await ref
        .read(studyHubRepositoryProvider)
        .renamePhoto(widget.photo.id, value);
    ref.invalidate(subjectPhotosProvider(widget.subjectId));
    if (mounted) {
      setState(() => _name = value.trim().isEmpty ? null : value.trim());
    }
  }

  bool _saved = false;

  @override
  void initState() {
    super.initState();
    _refreshSaved();
  }

  Future<bool> _refreshSaved() async {
    final inGallery = await ref.read(photoInGalleryProvider)(widget.photo.path);
    if (mounted) {
      setState(() => _saved = inGallery);
    }
    return inGallery;
  }

  Future<void> _saveToPhone() async {
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    if (await _refreshSaved()) {
      messenger.showSnackBar(const SnackBar(content: Text('Already saved')));
      return;
    }
    try {
      await ref.read(photoGallerySaverProvider)(widget.photo.path);
      if (mounted) {
        setState(() => _saved = true);
      }
      messenger.showSnackBar(
        const SnackBar(content: Text('Saved to your gallery')),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not save. Check photo access.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final photo = widget.photo;
    final subjectId = widget.subjectId;
    final taken = DateTime.tryParse(photo.takenAt);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _name ??
              (taken == null
                  ? 'Photo'
                  : '${taken.year}-${taken.month.toString().padLeft(2, '0')}-'
                        '${taken.day.toString().padLeft(2, '0')} '
                        '${taken.hour.toString().padLeft(2, '0')}:'
                        '${taken.minute.toString().padLeft(2, '0')}'),
        ),
        actions: [
          IconButton(
            tooltip: 'Save to phone',
            icon: Icon(
              _saved ? Icons.download_done_rounded : Icons.download_rounded,
            ),
            onPressed: _saveToPhone,
          ),
          IconButton(
            tooltip: 'Rename photo',
            icon: const Icon(Icons.edit_outlined),
            onPressed: _rename,
          ),
          IconButton(
            tooltip: 'Delete photo',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Delete photo?'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      child: const Text('Delete'),
                    ),
                  ],
                ),
              );
              if (ok != true) {
                return;
              }
              await ref.read(studyHubRepositoryProvider).deletePhoto(photo);
              ref.invalidate(subjectPhotosProvider(subjectId));
              if (context.mounted) {
                Navigator.of(context).pop();
              }
            },
          ),
        ],
      ),
      body: InteractiveViewer(
        maxScale: 6,
        child: Center(child: Image.file(File(photo.path))),
      ),
    );
  }
}

class _ResourceGroup extends StatelessWidget {
  const _ResourceGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

class _ResourceRow extends StatelessWidget {
  const _ResourceRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    required this.onRemove,
    this.isPdf = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Future<void> Function() onRemove;
  final bool isPdf;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 14, right: 4),
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: isPdf
            ? colors.errorContainer
            : colors.primaryContainer,
        foregroundColor: isPdf
            ? colors.onErrorContainer
            : colors.onPrimaryContainer,
        child: Icon(icon, size: 20),
      ),
      title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: onTap,
      trailing: PopupMenuButton<String>(
        tooltip: 'More options',
        onSelected: (_) => onRemove(),
        itemBuilder: (context) => const [
          PopupMenuItem(value: 'remove', child: Text('Remove')),
        ],
      ),
    );
  }
}

class _ResourceSectionHeader extends StatelessWidget {
  const _ResourceSectionHeader(
    this.label, {
    required this.count,
    required this.action,
  });

  final String label;
  final int? count;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            (count ?? 0) > 0 ? '$label · $count' : label,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        action,
      ],
    );
  }
}

class _ResourceEmpty extends StatelessWidget {
  const _ResourceEmpty({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Text(label, style: TextStyle(color: color)),
        ],
      ),
    );
  }
}

class _ResourceLoading extends StatelessWidget {
  const _ResourceLoading();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 28),
      child: Center(child: CircularProgressIndicator()),
    );
  }
}

class _ResourceError extends StatelessWidget {
  const _ResourceError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: const Icon(Icons.error_outline),
        title: const Text('Could not load resources'),
        trailing: TextButton(onPressed: onRetry, child: const Text('Retry')),
      ),
    );
  }
}

class _PdfViewerScreen extends StatefulWidget {
  const _PdfViewerScreen({required this.file});

  final SubjectFile file;

  @override
  State<_PdfViewerScreen> createState() => _PdfViewerScreenState();
}

class _PdfViewerScreenState extends State<_PdfViewerScreen> {
  late final PdfControllerPinch _controller = PdfControllerPinch(
    document: PdfDocument.openFile(widget.file.path),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.file.name)),
      body: PdfViewPinch(controller: _controller),
    );
  }
}
