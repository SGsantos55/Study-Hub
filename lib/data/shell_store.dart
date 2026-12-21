import 'package:flutter_riverpod/flutter_riverpod.dart';

class ShellStore extends Notifier<List<String>> {
  @override
  List<String> build() => <String>[];

  void add(String value) {
    state = [...state, value];
  }
}

final shellStoreProvider = NotifierProvider<ShellStore, List<String>>(
  ShellStore.new,
);
