import 'dart:convert';

class RoutineParseException implements Exception {
  const RoutineParseException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ParsedRoutineEntry {
  const ParsedRoutineEntry({
    required this.weekday,
    required this.start,
    required this.end,
    required this.title,
    this.note,
  });

  final int weekday;
  final String start;
  final String end;
  final String title;
  final String? note;
}

const Map<String, int> _weekdayByName = {
  'monday': DateTime.monday,
  'tuesday': DateTime.tuesday,
  'wednesday': DateTime.wednesday,
  'thursday': DateTime.thursday,
  'friday': DateTime.friday,
  'saturday': DateTime.saturday,
  'sunday': DateTime.sunday,
};

final RegExp _timePattern = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$');

class RoutineParser {
  const RoutineParser();

  List<ParsedRoutineEntry> parse(String content) {
    final trimmed = content.trim();
    if (trimmed.isEmpty) {
      throw const RoutineParseException('Routine file is empty.');
    }
    if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
      return _parseJson(trimmed);
    }
    return _parseCsv(trimmed);
  }

  List<ParsedRoutineEntry> _parseCsv(String content) {
    final lines = content
        .split(RegExp(r'\r?\n'))
        .where((line) => line.trim().isNotEmpty)
        .toList();
    if (lines.length < 2) {
      throw const RoutineParseException(
        'Routine file needs a header and at least one row.',
      );
    }

    final header = _splitCsvLine(lines.first)
        .map((value) => value.trim().toLowerCase())
        .toList();
    const required = ['day', 'start', 'end', 'title', 'note'];
    for (final column in required) {
      if (!header.contains(column)) {
        throw RoutineParseException(
          'Missing column "$column" in the routine header.',
        );
      }
    }
    final index = <String, int>{
      for (var i = 0; i < header.length; i++) header[i]: i,
    };

    final entries = <ParsedRoutineEntry>[];
    for (var lineIndex = 1; lineIndex < lines.length; lineIndex++) {
      final fields = _splitCsvLine(lines[lineIndex]);
      if (fields.length > header.length) {
        throw RoutineParseException(
          'Row ${lineIndex + 1} has too many columns.',
        );
      }
      String field(String name) {
        final position = index[name]!;
        return position < fields.length ? fields[position].trim() : '';
      }

      entries.add(
        _buildEntry(
          day: field('day'),
          start: field('start'),
          end: field('end'),
          title: field('title'),
          note: field('note'),
          rowLabel: 'Row ${lineIndex + 1}',
        ),
      );
    }
    return entries;
  }

  List<ParsedRoutineEntry> _parseJson(String content) {
    dynamic decoded;
    try {
      decoded = jsonDecode(content);
    } on FormatException catch (error) {
      throw RoutineParseException('Invalid JSON: ${error.message}');
    }
    if (decoded is! List) {
      throw const RoutineParseException(
        'Routine JSON must be an array of objects.',
      );
    }
    if (decoded.isEmpty) {
      throw const RoutineParseException('Routine JSON has no rows.');
    }

    final entries = <ParsedRoutineEntry>[];
    for (var i = 0; i < decoded.length; i++) {
      final item = decoded[i];
      if (item is! Map) {
        throw RoutineParseException('JSON row ${i + 1} is not an object.');
      }
      String read(String key) {
        final value = item[key];
        if (value is! String) {
          throw RoutineParseException(
            'JSON row ${i + 1} is missing a text "$key".',
          );
        }
        return value;
      }

      entries.add(
        _buildEntry(
          day: read('day'),
          start: read('start'),
          end: read('end'),
          title: read('title'),
          note: item['note'] is String ? item['note'] as String : '',
          rowLabel: 'JSON row ${i + 1}',
        ),
      );
    }
    return entries;
  }

  ParsedRoutineEntry _buildEntry({
    required String day,
    required String start,
    required String end,
    required String title,
    required String note,
    required String rowLabel,
  }) {
    final weekday = _weekdayByName[day.trim().toLowerCase()];
    if (weekday == null) {
      throw RoutineParseException(
        '$rowLabel has an invalid weekday "$day". Use a full day name.',
      );
    }

    final startTrimmed = start.trim();
    final endTrimmed = end.trim();
    final startMatch = _timePattern.firstMatch(startTrimmed);
    final endMatch = _timePattern.firstMatch(endTrimmed);
    if (startMatch == null || endMatch == null) {
      throw RoutineParseException('$rowLabel has an invalid time. Use HH:MM.');
    }
    final startMinutes =
        int.parse(startMatch.group(1)!) * 60 + int.parse(startMatch.group(2)!);
    final endMinutes =
        int.parse(endMatch.group(1)!) * 60 + int.parse(endMatch.group(2)!);
    if (endMinutes <= startMinutes) {
      throw RoutineParseException(
        '$rowLabel end time must be after the start time.',
      );
    }

    final titleTrimmed = title.trim();
    if (titleTrimmed.isEmpty) {
      throw RoutineParseException('$rowLabel is missing a title.');
    }

    final noteTrimmed = note.trim();
    return ParsedRoutineEntry(
      weekday: weekday,
      start: startTrimmed,
      end: endTrimmed,
      title: titleTrimmed,
      note: noteTrimmed.isEmpty ? null : noteTrimmed,
    );
  }

  List<String> _splitCsvLine(String line) {
    final fields = <String>[];
    final buffer = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < line.length; i++) {
      final char = line[i];
      if (inQuotes) {
        if (char == '"') {
          if (i + 1 < line.length && line[i + 1] == '"') {
            buffer.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          buffer.write(char);
        }
      } else if (char == '"') {
        inQuotes = true;
      } else if (char == ',') {
        fields.add(buffer.toString());
        buffer.clear();
      } else {
        buffer.write(char);
      }
    }
    if (inQuotes) {
      throw const RoutineParseException('Unterminated quote in a CSV row.');
    }
    fields.add(buffer.toString());
    return fields;
  }
}
