import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pdfx/pdfx.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/database.dart';
import '../../data/repository_exception.dart';
import 'study_hub_repository.dart';
import 'study_hub_screen.dart';
import 'notes_speech.dart';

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
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: 'rename', child: Text('Rename')),
                    PopupMenuItem(value: 'delete', child: Text('Delete')),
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
    final linkItems = links.value ?? const <SubjectLink>[];
    final fileItems = files.value ?? const <SubjectFile>[];

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _Header(
          'Links',
          action: TextButton.icon(
            onPressed: () => _addLink(context, ref),
            icon: const Icon(Icons.add_link),
            label: const Text('Add link'),
          ),
        ),
        if (linkItems.isEmpty) const _Empty('No links yet.'),
        for (final link in linkItems)
          _ResourceCard(
            child: ListTile(
              leading: const Icon(Icons.link),
              title: Text(link.title),
              subtitle: Text(
                link.url,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => launchUrl(
                Uri.parse(link.url),
                mode: LaunchMode.externalApplication,
              ),
              trailing: IconButton(
                tooltip: 'Remove link',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  await ref
                      .read(studyHubRepositoryProvider)
                      .deleteLink(link.id);
                  ref.invalidate(subjectLinksProvider(subjectId));
                },
              ),
            ),
          ),
        const SizedBox(height: 8),
        _Header(
          'PDFs',
          action: TextButton.icon(
            onPressed: () => _attach(context, ref),
            icon: const Icon(Icons.attach_file),
            label: const Text('Attach PDF'),
          ),
        ),
        if (fileItems.isEmpty) const _Empty('No PDFs attached.'),
        for (final file in fileItems)
          _ResourceCard(
            child: ListTile(
              leading: const Icon(Icons.picture_as_pdf_outlined),
              title: Text(file.name),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => _PdfViewerScreen(file: file),
                ),
              ),
              trailing: IconButton(
                tooltip: 'Remove PDF',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  await ref.read(studyHubRepositoryProvider).deleteFile(file);
                  ref.invalidate(subjectFilesProvider(subjectId));
                },
              ),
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
              controller: title,
              decoration: const InputDecoration(labelText: 'Title (optional)'),
            ),
            TextField(
              controller: url,
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: 'https://...'),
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
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok != true) {
      return;
    }
    try {
      await ref
          .read(studyHubRepositoryProvider)
          .addLink(subjectId, title.text, url.text);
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
    if (_listening) {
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
      try {
        await _speechService.stop();
      } catch (_) {
        if (mounted) {
          _showSpeechMessage(
            'Could not stop dictation. Check the microphone permission and try again.',
          );
        }
      }
      if (mounted) {
        setState(() => _listening = false);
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
          'Offline speech recognition is unavailable or microphone access was denied. Enable an Android speech service, install its offline language pack, and allow microphone access.',
        );
        return;
      }
      setState(() {
        _startingDictation = false;
        _listening = true;
      });
      await _speechService.listen(onResult: _onSpeechResult);
    } on PlatformException catch (error) {
      if (mounted) {
        _showSpeechMessage(_speechErrorMessage(error.message ?? error.code));
      }
    } catch (_) {
      if (mounted) {
        _showSpeechMessage(
          'Could not start offline dictation. Check microphone access and your Android speech settings.',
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
      });
    } else if (status == 'notListening' || status == 'done') {
      setState(() => _listening = false);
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
      return 'Microphone access is needed to dictate. Allow it in Android app permissions.';
    }
    if (message.contains('network') || message.contains('on-device')) {
      return 'Offline speech recognition is unavailable. Install an offline language pack and try again.';
    }
    return 'Dictation failed. Check microphone access and Android speech settings, then try again.';
  }

  void _onSpeechResult(String words) {
    final base = _dictationBaseValue;
    if (!mounted || base == null || words.trim().isEmpty) {
      return;
    }
    _controller.value = insertDictatedText(base, words);
    _onChanged(_controller.text);
  }

  void _showSpeechMessage(String message) {
    setState(() {
      _startingDictation = false;
      _listening = false;
      _speechMessage = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Center(child: CircularProgressIndicator());
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        children: [
          _DictationControl(
            starting: _startingDictation,
            listening: _listening,
            message: _speechMessage,
            onPressed: _toggleDictation,
          ),
          const SizedBox(height: 10),
          Expanded(
            child: TextField(
              controller: _controller,
              onChanged: _onChanged,
              readOnly: _listening || _startingDictation,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              decoration: const InputDecoration(
                hintText: 'Write anything. It saves automatically.',
                contentPadding: EdgeInsets.all(16),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _saving || _dirty ? 'Saving…' : 'Saved',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DictationControl extends StatelessWidget {
  const _DictationControl({
    required this.starting,
    required this.listening,
    required this.message,
    required this.onPressed,
  });

  final bool starting;
  final bool listening;
  final String? message;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final activeColor = listening ? colors.errorContainer : colors.surface;
    final description =
        message ??
        (listening
            ? 'Speak now. Your words appear in the note.'
            : 'Dictate into your note using on-device speech recognition.');

    return Card(
      color: activeColor,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              child: Icon(
                listening ? Icons.graphic_eq_rounded : Icons.mic_none_rounded,
                key: ValueKey(listening),
                color: listening ? colors.error : colors.primary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    listening
                        ? 'Listening'
                        : starting
                        ? 'Starting dictation'
                        : 'Voice dictation',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonalIcon(
              onPressed: starting ? null : onPressed,
              icon: Icon(listening ? Icons.stop_rounded : Icons.mic_rounded),
              label: Text(listening ? 'Stop' : 'Dictate'),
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

class _ResourceCard extends StatelessWidget {
  const _ResourceCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(clipBehavior: Clip.antiAlias, child: child);
  }
}

class _Header extends StatelessWidget {
  const _Header(this.label, {required this.action});

  final String label;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: Theme.of(context).textTheme.titleMedium),
          ),
          action,
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(text),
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
