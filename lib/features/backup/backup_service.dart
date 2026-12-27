import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/database.dart';
import '../../data/repository_exception.dart';
import 'backup_archive.dart';
import 'backup_storage.dart';

class BackupService extends ChangeNotifier {
  BackupService({
    required this.database,
    required this.storage,
    required this.preferences,
    required this.documents,
    required this.temporary,
    this.scheduleRetry,
    this.schedulePeriodic,
    this.cancelJobs,
    this.debounce = const Duration(seconds: 30),
    this.maxWait = const Duration(minutes: 2),
  });

  final AppDatabase database;
  final BackupStorage storage;
  final BackupPreferences preferences;
  final Future<Directory> Function() documents;
  final Future<Directory> Function() temporary;
  final Future<void> Function()? scheduleRetry;
  final Future<void> Function()? schedulePeriodic;
  final Future<void> Function()? cancelJobs;
  final Duration debounce;
  final Duration maxWait;
  final BackupArchive archive = BackupArchive();
  StreamSubscription? _updates;
  Timer? _settled;
  Timer? _deadline;
  Map<String, dynamic> _config = {};
  bool _disposed = false;
  bool busy = false;
  bool pending = false;
  String? error;
  String phase = '';

  bool get enabled => _config['enabled'] == true;
  String? get folder => _config['tree'] as String?;
  DateTime? get lastSuccess =>
      DateTime.tryParse(_config['lastSuccess'] as String? ?? '');
  int? get lastSize => _config['lastSize'] as int?;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _load() async {
    final saved = await preferences.read();
    _config = saved == null ? {} : Map<String, dynamic>.from(jsonDecode(saved));
    error = _config['error'] as String?;
  }

  Future<void> _save() => preferences.write(jsonEncode(_config));

  Future<void> start() async {
    try {
      await _load();
      _updates = database.tableUpdates().listen((_) {
        if (enabled) unawaited(changed());
      });
      await refresh();
      if (enabled) {
        await schedulePeriodic?.call();
        if (pending) _queue();
      }
    } catch (_) {
      error = 'Backup setup is unavailable. Open Data & Backup to retry.';
      _notify();
    }
  }

  Future<void> refresh() async {
    if (busy) return;
    try {
      await _load();
      pending =
          enabled && await database.backupRevision() != _config['revision'];
      _notify();
      if (pending) _queue();
    } catch (_) {
      error = 'Could not read backup status.';
      _notify();
    }
  }

  Future<void> changed() async {
    if (!enabled || _disposed) return;
    pending = true;
    _notify();
    _queue();
  }

  void _queue() {
    if (_disposed || !enabled || busy) return;
    _settled?.cancel();
    _settled = Timer(debounce, () => unawaited(backup()));
    _deadline ??= Timer(maxWait, () => unawaited(backup()));
    unawaited(_retry());
  }

  Future<void> _retry() async {
    try {
      await scheduleRetry?.call();
    } catch (_) {
      error = 'Background retry unavailable; backups still run while open.';
      _notify();
    }
  }

  Future<void> configure(String tree, String password) async {
    if (password.length < 8) {
      throw const RepositoryException(
        'Use a backup password with at least 8 characters.',
      );
    }
    if (busy || !await storage.acquire()) {
      throw const RepositoryException('A backup job is already running.');
    }
    busy = true;
    phase = 'Preparing encryption';
    _notify();
    try {
      await storage.list(tree);
      final salt = AesGcm.with256bits().newSecretKey();
      final saltBytes = await (await salt).extractBytes();
      final key = await BackupArchive.derive(password, saltBytes);
      _config = {
        'enabled': true,
        'tree': tree,
        'salt': base64Encode(saltBytes),
        'key': base64Encode(await key.extractBytes()),
      };
      await _save();
      pending = true;
      error = null;
    } finally {
      busy = false;
      await storage.release();
      _notify();
    }
    await schedulePeriodic?.call();
    await backup(force: true);
  }

  Future<void> changeFolder(String tree) async {
    if (busy || !await storage.acquire()) {
      throw const RepositoryException('A backup job is already running.');
    }
    try {
      await _load();
      if (_config['key'] == null) {
        throw const RepositoryException('Set up automatic backup first.');
      }
      await storage.list(tree);
      _config['tree'] = tree;
      _config['enabled'] = true;
      _config.remove('revision');
      await _save();
    } finally {
      await storage.release();
    }
    await schedulePeriodic?.call();
    await backup(force: true);
  }

  Future<void> setEnabled(bool value) async {
    if (busy || !await storage.acquire()) {
      throw const RepositoryException('A backup job is already running.');
    }
    try {
      await _load();
      if (_config['key'] == null) {
        throw const RepositoryException('Set up automatic backup first.');
      }
      _config['enabled'] = value;
      await _save();
      _settled?.cancel();
      _deadline?.cancel();
      _deadline = null;
    } finally {
      await storage.release();
    }
    if (value) {
      await schedulePeriodic?.call();
      await refresh();
    } else {
      await cancelJobs?.call();
    }
    _notify();
  }

  Future<bool> backup({bool force = false}) async {
    if (busy || _disposed) return false;
    _settled?.cancel();
    _deadline?.cancel();
    _deadline = null;
    Directory? staging;
    var locked = false;
    try {
      locked = await storage.acquire();
      if (!locked) {
        if (enabled) _queue();
        return false;
      }
      await _load();
      if (!enabled && !force) return true;
      if (!force && await database.backupRevision() == _config['revision']) {
        pending = false;
        _notify();
        return true;
      }
      busy = true;
      error = null;
      phase = 'Capturing data and attachments';
      _notify();
      staging = await (await temporary()).createTemp('studyhub_backup_');
      final snapshot = await archive.capture(
        database,
        staging,
        await documents(),
      );
      final key = SecretKey(base64Decode(_config['key'] as String));
      final output = File(p.join(staging.path, 'backup'));
      phase = 'Encrypting backup';
      _notify();
      await archive.encode(
        snapshot,
        output,
        key,
        base64Decode(_config['salt'] as String),
      );
      phase = 'Saving to backup folder';
      _notify();
      final name =
          'studyhub_${DateTime.now().toUtc().microsecondsSinceEpoch}'
          '.studyhub-backup';
      final uri = await storage.write(folder!, '$name.pending', output);
      final check = await staging.createTemp('verify_');
      final readback = File(p.join(staging.path, 'readback'));
      await storage.read(uri, readback);
      await archive.decode(readback, check, key: key);
      await storage.commit(uri, name);
      _config['lastSuccess'] = snapshot.manifest['created'];
      _config['lastSize'] = await output.length();
      _config['revision'] = snapshot.revision;
      _config.remove('error');
      await _save();
      pending = enabled && await database.backupRevision() != snapshot.revision;
      try {
        await prune(await storage.list(folder!));
      } catch (_) {
        error = 'Backup saved; older copies could not be removed.';
      }
      return true;
    } catch (_) {
      error =
          'Backup failed. Check folder access and free storage. '
          'Your previous backups are unchanged.';
      pending = true;
      if (locked) {
        _config['error'] = error;
        try {
          await _save();
        } catch (_) {
          // The persistent database revision still records pending changes.
        }
      }
      return false;
    } finally {
      if (staging != null) await staging.delete(recursive: true);
      if (locked) await storage.release();
      if (locked) {
        busy = false;
        phase = '';
      }
      _notify();
      if (!busy && enabled && pending) _queue();
    }
  }

  static DateTime? documentDate(BackupDocument document) {
    final match = RegExp(r'^studyhub_(\d+)\.studyhub-backup$')
        .firstMatch(document.name);
    final value = int.tryParse(match?.group(1) ?? '');
    if (value == null || value > 8640000000000000000) return null;
    return DateTime.fromMicrosecondsSinceEpoch(value, isUtc: true);
  }

  static List<BackupDocument> retention(List<BackupDocument> documents) {
    final sorted = documents.where((d) => documentDate(d) != null).toList()
      ..sort((a, b) => documentDate(b)!.compareTo(documentDate(a)!));
    final keep = sorted.take(5).map((d) => d.uri).toSet();
    final days = <String>{};
    for (final document in sorted) {
      final date = documentDate(document)!.toIso8601String().substring(0, 10);
      if (days.contains(date)) continue;
      if (days.length == 7) break;
      days.add(date);
      keep.add(document.uri);
    }
    return sorted.where((d) => !keep.contains(d.uri)).toList();
  }

  Future<void> prune(List<BackupDocument> documents) async {
    // Only verified backups are renamed from .pending to this namespace.
    for (final document in retention(documents)) {
      await storage.delete(document.uri);
    }
  }

  Future<BackupSnapshot> preview(String uri, String password) async {
    final directory = await (await temporary()).createTemp('studyhub_restore_');
    try {
      final input = File(p.join(directory.path, 'backup'));
      await storage.read(uri, input);
      final snapshot = await archive.decode(
        input,
        directory,
        password: password,
      );
      final validation = AppDatabase.forTesting(NativeDatabase.memory());
      try {
        await archive.importRows(validation, snapshot);
      } finally {
        await validation.close();
      }
      return snapshot;
    } catch (_) {
      await directory.delete(recursive: true);
      rethrow;
    }
  }

  Future<void> restore(BackupSnapshot snapshot) async {
    if (busy || !await storage.acquire()) {
      throw const RepositoryException('A backup job is already running.');
    }
    busy = true;
    phase = 'Restoring data';
    _notify();
    Directory? target;
    var committed = false;
    try {
      final root = await documents();
      final oldPaths = <String>{};
      for (final table in [
        'routine_documents',
        'subject_files',
        'subject_photos',
      ]) {
        final rows = await database
            .customSelect('SELECT path FROM "$table"')
            .get();
        oldPaths.addAll(rows.map((r) => r.read<String>('path')));
      }
      target = await root.createTemp('restored_');
      for (final file in snapshot.files) {
        final name = 'attachment_${file['id']}';
        await File(p.join(snapshot.directory.path, name))
            .copy(p.join(target.path, name));
      }
      final restored = BackupSnapshot(snapshot.manifest, target);
      await archive.importRows(database, restored);
      committed = true;
      for (final path in oldPaths) {
        if (!p.isWithin(root.path, path) || p.isWithin(target.path, path)) {
          continue;
        }
        try {
          final file = File(path);
          if (await file.exists()) await file.delete();
        } catch (_) {
          // Restored rows are committed; leftover old files are not referenced.
        }
      }
      error = null;
      try {
        await _load();
        _config.remove('revision');
        await _save();
      } catch (_) {
        error = 'Data restored; backup status could not be refreshed.';
      }
      pending = enabled;
    } finally {
      if (!committed && target != null) await target.delete(recursive: true);
      busy = false;
      phase = '';
      await storage.release();
      _notify();
      if (enabled && pending) _queue();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _settled?.cancel();
    _deadline?.cancel();
    _updates?.cancel();
    super.dispose();
  }
}

BackupService platformBackupService(AppDatabase database) => BackupService(
  database: database,
  storage: AndroidBackupStorage(),
  preferences: SecureBackupPreferences(),
  documents: getApplicationDocumentsDirectory,
  temporary: getTemporaryDirectory,
);
