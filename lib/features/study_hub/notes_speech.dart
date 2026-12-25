import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart';

typedef NotesSpeechResult = void Function(String words, bool isFinal);

abstract interface class NotesSpeechService {
  Future<bool> initialize({
    required ValueChanged<String> onStatus,
    required ValueChanged<String> onError,
  });

  Future<void> listen({required NotesSpeechResult onResult});

  Future<void> stop();

  Future<void> cancel();

  void dispose();
}

class PlatformNotesSpeechService implements NotesSpeechService {
  final SpeechToText _speech = SpeechToText();
  ValueChanged<String>? _onStatus;
  ValueChanged<String>? _onError;
  bool? _available;

  @override
  Future<bool> initialize({
    required ValueChanged<String> onStatus,
    required ValueChanged<String> onError,
  }) async {
    _onStatus = onStatus;
    _onError = onError;
    return _available ??= await _speech.initialize(
      onStatus: (status) => _onStatus?.call(status),
      onError: (error) => _onError?.call(error.errorMsg),
    );
  }

  @override
  Future<void> listen({required NotesSpeechResult onResult}) {
    return _speech.listen(
      onResult: (result) =>
          onResult(result.recognizedWords, result.finalResult),
      listenOptions: SpeechListenOptions(
        onDevice: true,
        listenMode: ListenMode.dictation,
        partialResults: true,
      ),
    );
  }

  @override
  Future<void> stop() => _speech.stop();

  @override
  Future<void> cancel() => _speech.cancel();

  @override
  void dispose() {
    if (_speech.isListening) {
      unawaited(_speech.cancel());
    }
  }
}

final notesSpeechServiceProvider = Provider<NotesSpeechService>((ref) {
  final service = PlatformNotesSpeechService();
  ref.onDispose(service.dispose);
  return service;
});

TextEditingValue insertDictatedText(
  TextEditingValue source,
  String recognizedText,
) {
  final words = recognizedText.trim();
  if (words.isEmpty) {
    return source;
  }

  final text = source.text;
  final selection = source.selection;
  final start = selection.isValid
      ? selection.start.clamp(0, text.length)
      : text.length;
  final end = selection.isValid
      ? selection.end.clamp(start, text.length)
      : start;
  final prefix = text.substring(0, start);
  final suffix = text.substring(end);
  final addBefore = prefix.isNotEmpty && !RegExp(r'\s$').hasMatch(prefix);
  final addAfter = suffix.isEmpty || !RegExp(r'^\s').hasMatch(suffix);
  final inserted = '${addBefore ? ' ' : ''}$words${addAfter ? ' ' : ''}';
  final updatedText = '$prefix$inserted$suffix';

  return TextEditingValue(
    text: updatedText,
    selection: TextSelection.collapsed(offset: prefix.length + inserted.length),
  );
}
