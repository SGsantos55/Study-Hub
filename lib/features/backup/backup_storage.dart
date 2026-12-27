import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class BackupDocument {
  const BackupDocument(this.uri, this.name, this.size);

  final String uri;
  final String name;
  final int size;
}

abstract class BackupStorage {
  Future<String?> pickFolder();
  Future<List<BackupDocument>> list(String tree);
  Future<String> write(String tree, String name, File file);
  Future<void> read(String uri, File target);
  Future<void> delete(String uri);
  Future<String> commit(String uri, String name);
  Future<bool> acquire();
  Future<void> release();
}

class AndroidBackupStorage implements BackupStorage {
  static const _channel = MethodChannel('studyhub/backup_storage');

  @override
  Future<String?> pickFolder() => _channel.invokeMethod<String>('pick');

  @override
  Future<List<BackupDocument>> list(String tree) async {
    final values = await _channel.invokeListMethod<Map>('list', {'tree': tree});
    return [
      for (final value in values ?? [])
        BackupDocument(
          value['uri'] as String,
          value['name'] as String,
          value['size'] as int,
        ),
    ];
  }

  @override
  Future<String> write(String tree, String name, File file) async {
    return (await _channel.invokeMethod<String>('write', {
      'tree': tree,
      'name': name,
      'path': file.path,
    }))!;
  }

  @override
  Future<void> read(String uri, File target) =>
      _channel.invokeMethod<void>('read', {'uri': uri, 'path': target.path});

  @override
  Future<void> delete(String uri) =>
      _channel.invokeMethod<void>('delete', {'uri': uri});

  @override
  Future<String> commit(String uri, String name) async => (await _channel
      .invokeMethod<String>('commit', {'uri': uri, 'name': name}))!;

  @override
  Future<bool> acquire() async =>
      await _channel.invokeMethod<bool>('acquire') ?? false;

  @override
  Future<void> release() => _channel.invokeMethod<void>('release');
}

abstract class BackupPreferences {
  Future<String?> read();
  Future<void> write(String value);
}

class SecureBackupPreferences implements BackupPreferences {
  final _storage = const FlutterSecureStorage();

  @override
  Future<String?> read() => _storage.read(key: 'studyhub.backup');

  @override
  Future<void> write(String value) =>
      _storage.write(key: 'studyhub.backup', value: value);
}
