import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_todo/features/routine/routine_parser.dart';

void main() {
  const parser = RoutineParser();

  test('accepts the sample CSV', () {
    final content = File('sample/routine_sample.csv').readAsStringSync();

    final entries = parser.parse(content);

    expect(entries.length, 6);
    expect(entries.first.weekday, DateTime.monday);
    expect(entries.first.start, '09:00');
    expect(entries.first.end, '10:00');
    expect(entries.first.title, 'Mathematics');
    expect(entries.first.note, 'Room 201');
    expect(entries[2].note, isNull);
    expect(entries.last.weekday, DateTime.sunday);
  });

  test('accepts the same rows as JSON and ignores extra fields', () {
    final content = jsonEncode([
      {
        'day': 'Monday',
        'start': '09:00',
        'end': '10:00',
        'title': 'Mathematics',
        'note': 'Room 201',
        'room': 'ignored',
      },
      {
        'day': 'Monday',
        'start': '10:15',
        'end': '11:15',
        'title': 'Physics',
        'note': 'Lab',
      },
      {
        'day': 'Tuesday',
        'start': '09:00',
        'end': '10:00',
        'title': 'Chemistry',
      },
    ]);

    final entries = parser.parse(content);

    expect(entries.length, 3);
    expect(entries.first.title, 'Mathematics');
    expect(entries.first.note, 'Room 201');
    expect(entries[2].note, isNull);
  });

  test('rejects a bad time', () {
    const content =
        'day,start,end,title,note\n'
        'Monday,25:00,26:00,Math,Room\n';
    expect(() => parser.parse(content), throwsA(isA<RoutineParseException>()));
  });

  test('rejects end before start', () {
    const content =
        'day,start,end,title,note\n'
        'Monday,10:00,09:00,Math,Room\n';
    expect(() => parser.parse(content), throwsA(isA<RoutineParseException>()));
  });

  test('rejects an abbreviated weekday', () {
    const content =
        'day,start,end,title,note\n'
        'Mon,09:00,10:00,Math,Room\n';
    expect(() => parser.parse(content), throwsA(isA<RoutineParseException>()));
  });

  test('rejects a missing title', () {
    const content =
        'day,start,end,title,note\n'
        'Monday,09:00,10:00,,Room\n';
    expect(() => parser.parse(content), throwsA(isA<RoutineParseException>()));
  });

  test('rejects the whole file when the second row is bad', () {
    const content =
        'day,start,end,title,note\n'
        'Monday,09:00,10:00,Math,Room\n'
        'Tuesday,09:00,10:00,,Room\n';
    expect(() => parser.parse(content), throwsA(isA<RoutineParseException>()));
  });

  test('rejects JSON that is not an array', () {
    expect(
      () => parser.parse('{"day":"Monday"}'),
      throwsA(isA<RoutineParseException>()),
    );
  });
}
