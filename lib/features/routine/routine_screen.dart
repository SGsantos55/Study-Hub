import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfx/pdfx.dart';

import '../../data/database.dart';
import 'routine_repository.dart';

class RoutineScreen extends ConsumerStatefulWidget {
  const RoutineScreen({super.key});

  @override
  ConsumerState<RoutineScreen> createState() => _RoutineScreenState();
}

class _RoutineScreenState extends ConsumerState<RoutineScreen> {
  static const _extensions = [
    'pdf',
    'jpg',
    'jpeg',
    'png',
    'webp',
    'gif',
    'bmp',
  ];

  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final documentAsync = ref.watch(routineDocumentProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Routine'),
        actions: [
          PopupMenuButton<String>(
            enabled: !_busy,
            onSelected: _onAction,
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: 'import',
                child: Text('Import image or PDF'),
              ),
              PopupMenuItem(value: 'delete', child: Text('Delete routine')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: documentAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Center(child: Text('Failed: $error')),
              data: (document) {
                if (document == null) {
                  return _EmptyState(onImport: _import);
                }
                final file = File(document.path);
                if (!file.existsSync()) {
                  return _EmptyState(onImport: _import);
                }
                switch (document.kind) {
                  case RoutineKind.image:
                    return _RoutineImageView(file: file);
                  case RoutineKind.pdf:
                    return _RoutinePdfView(path: document.path);
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _onAction(String action) async {
    switch (action) {
      case 'import':
        await _import();
      case 'delete':
        await _delete();
    }
  }

  Future<void> _import() async {
    setState(() => _busy = true);
    try {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: _extensions,
      );
      if (picked == null) {
        return;
      }
      final path = picked.path;
      if (path == null) {
        _showMessage('Could not read the selected file.');
        return;
      }
      final extension = p.extension(path).toLowerCase();
      if (!_extensions.contains(extension.replaceFirst('.', ''))) {
        _showMessage('Choose a PDF or an image file.');
        return;
      }
      final existing = await ref.read(routineRepositoryProvider).getDocument();
      if (existing != null) {
        if (!mounted) {
          return;
        }
        final replace = await _confirmReplace();
        if (!replace) {
          return;
        }
      }
      final kind = extension == '.pdf' ? RoutineKind.pdf : RoutineKind.image;
      await ref
          .read(routineRepositoryProvider)
          .saveDocument(
            sourcePath: path,
            kind: kind,
            originalName: picked.name,
          );
      ref.invalidate(routineDocumentProvider);
    } catch (error) {
      _showMessage('Import failed: $error');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<bool> _confirmReplace() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Replace routine?'),
        content: const Text(
          'A routine is already saved. The new file will replace it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Replace'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> _delete() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete routine?'),
        content: const Text('The saved routine will be removed.'),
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
    if (result != true) {
      return;
    }
    await ref.read(routineRepositoryProvider).deleteDocument();
    ref.invalidate(routineDocumentProvider);
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onImport});

  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.image_outlined, size: 64),
            const SizedBox(height: 16),
            const Text('No routine yet.'),
            const SizedBox(height: 8),
            const Text(
              'Import one image or PDF to see it here.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onImport,
              icon: const Icon(Icons.upload_file),
              label: const Text('Import image or PDF'),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoutineImageView extends StatelessWidget {
  const _RoutineImageView({required this.file});

  final File file;

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      minScale: 1,
      maxScale: 5,
      child: Center(
        child: Image.file(
          file,
          fit: BoxFit.contain,
          width: double.infinity,
          height: double.infinity,
          errorBuilder: (context, error, stack) =>
              const Center(child: Text('Could not open the image.')),
        ),
      ),
    );
  }
}

class _RoutinePdfView extends StatefulWidget {
  const _RoutinePdfView({required this.path});

  final String path;

  @override
  State<_RoutinePdfView> createState() => _RoutinePdfViewState();
}

class _RoutinePdfViewState extends State<_RoutinePdfView> {
  late final PdfControllerPinch _controller;

  @override
  void initState() {
    super.initState();
    _controller = PdfControllerPinch(
      document: PdfDocument.openFile(widget.path),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PdfViewPinch(controller: _controller);
  }
}
