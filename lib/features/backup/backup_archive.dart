import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart' as hashes;
import 'package:path/path.dart' as p;

import '../../data/database.dart';
import '../../data/repository_exception.dart';

const backupTables = [
  'routine_entries',
  'routine_documents',
  'todo_lists',
  'todos',
  'subjects',
  'subject_links',
  'subject_files',
  'subject_photos',
];

class BackupSnapshot {
  BackupSnapshot(this.manifest, this.directory);

  final Map<String, dynamic> manifest;
  final Directory directory;

  List<Map<String, dynamic>> get files => [
    for (final file in manifest['files'] as List)
      Map<String, dynamic>.from(file as Map),
  ];

  int get revision => manifest['revision'] as int;
}

class BackupArchive {
  static const chunkSize = 256 * 1024;
  static const _maxFrame = 16 * 1024 * 1024;
  final _cipher = AesGcm.with256bits();

  static Future<SecretKey> derive(String password, List<int> salt) {
    return Pbkdf2.hmacSha256(
      iterations: 600000,
      bits: 256,
    ).deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);
  }

  Future<BackupSnapshot> capture(
    AppDatabase database,
    Directory directory,
    Directory documents,
  ) async {
    final rows = <String, dynamic>{};
    final files = <Map<String, dynamic>>[];
    late int revision;
    await database.transaction(() async {
      revision = await database.backupRevision();
      for (final table in backupTables) {
        rows[table] = [
          for (final row
              in await database
                  .customSelect('SELECT * FROM "$table" ORDER BY id')
                  .get())
            Map<String, dynamic>.from(row.data),
        ];
      }
      for (final table in [
        'routine_documents',
        'subject_files',
        'subject_photos',
      ]) {
        for (final row in rows[table] as List) {
          final source = File(row['path'] as String);
          final resolved = await source.resolveSymbolicLinks();
          final root = await documents.resolveSymbolicLinks();
          if (!p.isWithin(root, resolved)) {
            throw const RepositoryException(
              'An attachment is outside app storage. Backup was not saved.',
            );
          }
          final id = files.length;
          final target = File(p.join(directory.path, 'attachment_$id'));
          await source.copy(target.path);
          final hash = await hashes.sha256.bind(target.openRead()).first;
          files.add({
            'id': id,
            'size': await target.length(),
            'hash': base64Encode(hash.bytes),
          });
          row['path'] = 'attachment_$id';
        }
      }
    });
    return BackupSnapshot({
      'format': 1,
      'schema': database.schemaVersion,
      'created': DateTime.now().toUtc().toIso8601String(),
      'revision': revision,
      'tables': rows,
      'files': files,
    }, directory);
  }

  Future<void> encode(
    BackupSnapshot snapshot,
    File output,
    SecretKey key,
    List<int> salt,
  ) async {
    final handle = await output.open(mode: FileMode.write);
    final header = utf8.encode(
      jsonEncode({
        'format': 1,
        'salt': base64Encode(salt),
        'kdf': 'pbkdf2-sha256-600000',
      }),
    );
    var index = 0;
    Future<void> frame(List<int> bytes) async {
      if (bytes.length + 28 > _maxFrame) {
        throw const RepositoryException('Backup metadata is too large.');
      }
      final box = await _cipher.encrypt(
        bytes,
        secretKey: key,
        aad: [...header, ..._length(index++)],
      );
      final encoded = box.concatenation();
      await handle.writeFrom(_length(encoded.length));
      await handle.writeFrom(encoded);
    }

    try {
      await handle.writeFrom(_length(header.length));
      await handle.writeFrom(header);
      await frame(utf8.encode(jsonEncode(snapshot.manifest)));
      for (final file in snapshot.files) {
        final source = File(
          p.join(snapshot.directory.path, 'attachment_${file['id']}'),
        );
        final input = await source.open();
        try {
          while (true) {
            final chunk = await input.read(chunkSize);
            if (chunk.isEmpty) break;
            await frame(chunk);
          }
        } finally {
          await input.close();
        }
      }
      await frame(utf8.encode('complete'));
      await handle.flush();
    } finally {
      await handle.close();
    }
  }

  Future<BackupSnapshot> decode(
    File input,
    Directory directory, {
    SecretKey? key,
    String? password,
  }) async {
    final handle = await input.open();
    var index = 0;
    Future<Uint8List> exact(int length) async {
      final bytes = await handle.read(length);
      if (bytes.length != length) {
        throw const RepositoryException('Backup is incomplete.');
      }
      return bytes;
    }

    try {
      final headerLength = _readLength(await exact(4));
      if (headerLength < 1 || headerLength > 4096) {
        throw const RepositoryException('Not a Study Hub backup.');
      }
      final header = await exact(headerLength);
      final info = jsonDecode(utf8.decode(header)) as Map;
      if (info['format'] != 1 || info['kdf'] != 'pbkdf2-sha256-600000') {
        throw const RepositoryException('Unsupported backup version.');
      }
      final salt = base64Decode(info['salt'] as String);
      if (salt.length != 32) {
        throw const RepositoryException('Invalid backup header.');
      }
      final secret = key ?? await derive(password!, salt);
      Future<List<int>> frame() async {
        final length = _readLength(await exact(4));
        if (length < 28 || length > _maxFrame) {
          throw const RepositoryException('Invalid backup data.');
        }
        return _cipher.decrypt(
          SecretBox.fromConcatenation(
            await exact(length),
            nonceLength: 12,
            macLength: 16,
          ),
          secretKey: secret,
          aad: [...header, ..._length(index++)],
        );
      }

      final manifest = Map<String, dynamic>.from(
        jsonDecode(utf8.decode(await frame())) as Map,
      );
      if (manifest['format'] != 1 ||
          !{8, 9}.contains(manifest['schema']) ||
          manifest['tables'] is! Map ||
          manifest['files'] is! List ||
          manifest['revision'] is! int ||
          DateTime.tryParse(manifest['created'] as String) == null) {
        throw const RepositoryException('Unsupported backup contents.');
      }
      final snapshot = BackupSnapshot(manifest, directory);
      var expectedId = 0;
      for (final file in snapshot.files) {
        final id = file['id'];
        final size = file['size'];
        if (id != expectedId++ || size is! int || size < 0) {
          throw const RepositoryException('Invalid attachment metadata.');
        }
        final target = File(p.join(directory.path, 'attachment_$id'));
        final sink = await target.open(mode: FileMode.write);
        var remaining = size;
        try {
          while (remaining > 0) {
            final bytes = await frame();
            if (bytes.isEmpty ||
                bytes.length > chunkSize ||
                bytes.length > remaining) {
              throw const RepositoryException('Invalid attachment data.');
            }
            await sink.writeFrom(bytes);
            remaining -= bytes.length;
          }
        } finally {
          await sink.close();
        }
        final digest = await hashes.sha256.bind(target.openRead()).first;
        if (base64Encode(digest.bytes) != file['hash']) {
          throw const RepositoryException('Attachment verification failed.');
        }
      }
      if (utf8.decode(await frame()) != 'complete' ||
          (await handle.read(1)).isNotEmpty) {
        throw const RepositoryException('Backup is incomplete or modified.');
      }
      return snapshot;
    } on SecretBoxAuthenticationError {
      throw const RepositoryException(
        'Wrong backup password, or the backup is damaged.',
      );
    } on RepositoryException {
      rethrow;
    } catch (_) {
      throw const RepositoryException('Invalid or damaged backup.');
    } finally {
      await handle.close();
    }
  }

  Future<void> importRows(AppDatabase database, BackupSnapshot snapshot) async {
    final tables = snapshot.manifest['tables'] as Map;
    if (tables.length != backupTables.length ||
        !backupTables.every(tables.containsKey)) {
      throw const RepositoryException('Invalid backup tables.');
    }
    if (snapshot.manifest['schema'] == 8) {
      for (final row in tables['subjects'] as List) {
        if (row is Map) row['is_locked'] = 0;
      }
      for (final row in tables['subject_photos'] as List) {
        if (row is Map) row['saved_to_gallery'] = 0;
      }
    }
    final references = <String>{};
    for (final table in backupTables) {
      final columns = await database
          .customSelect('PRAGMA table_info("$table")')
          .get();
      final names = columns.map((c) => c.read<String>('name')).toSet();
      if (tables[table] is! List) {
        throw const RepositoryException('Invalid backup rows.');
      }
      for (final raw in tables[table] as List) {
        if (raw is! Map ||
            raw.length != names.length ||
            !names.every(raw.containsKey) ||
            raw['id'] is! int ||
            (raw['id'] as int) <= 0 ||
            raw.values.any((v) => v != null && v is! String && v is! int)) {
          throw const RepositoryException('Invalid backup row.');
        }
        if (table == 'todos' &&
            (!['open', 'done'].contains(raw['status']) ||
                !['none', 'pending', 'read'].contains(raw['alert_status']))) {
          throw const RepositoryException('Invalid todo state.');
        }
        if ((table == 'subjects' && !{0, 1}.contains(raw['is_locked'])) ||
            (table == 'subject_photos' &&
                !{0, 1}.contains(raw['saved_to_gallery']))) {
          throw const RepositoryException('Invalid subject state.');
        }
        if (table == 'routine_documents' &&
            !['image', 'pdf'].contains(raw['kind'])) {
          throw const RepositoryException('Invalid routine type.');
        }
        if (table == 'todo_lists' &&
            (!{0, 1}.contains(raw['is_protected']) ||
                raw['failed_attempts'] is! int ||
                (raw['failed_attempts'] as int) < 0)) {
          throw const RepositoryException('Invalid protected list state.');
        }
        if ([
          'routine_documents',
          'subject_files',
          'subject_photos',
        ].contains(table)) {
          final allowed = {
            for (final file in snapshot.files) 'attachment_${file['id']}',
          };
          if (!allowed.contains(raw['path'])) {
            throw const RepositoryException('Invalid attachment reference.');
          }
          references.add(raw['path'] as String);
        }
      }
    }
    if (references.length != snapshot.files.length) {
      throw const RepositoryException('Unreferenced attachment in backup.');
    }
    await database.transaction(() async {
      final oldIds = await database.customSelect('SELECT id FROM todos').get();
      await database.customStatement(
        'UPDATE backup_revision SET restore_alert_ids = ? WHERE id = 1',
        [jsonEncode(oldIds.map((r) => r.read<int>('id')).toList())],
      );
      for (final table in backupTables.reversed) {
        await database.customStatement('DELETE FROM "$table"');
      }
      for (final table in backupTables) {
        for (final raw in tables[table] as List) {
          final row = Map<String, dynamic>.from(raw as Map);
          if (row.containsKey('path')) {
            row['path'] = p.join(
              snapshot.directory.path,
              row['path'] as String,
            );
          }
          final columns = row.keys.map((c) => '"$c"').join(',');
          final slots = List.filled(row.length, '?').join(',');
          await database.customStatement(
            'INSERT INTO "$table" ($columns) VALUES ($slots)',
            row.values.toList(),
          );
        }
      }
      final violations = await database
          .customSelect('PRAGMA foreign_key_check')
          .get();
      if (violations.isNotEmpty) {
        throw const RepositoryException('Backup contains broken references.');
      }
    });
  }

  static Uint8List _length(int value) {
    return (ByteData(4)..setUint32(0, value)).buffer.asUint8List();
  }

  static int _readLength(Uint8List bytes) =>
      ByteData.sublistView(bytes).getUint32(0);
}
