import 'package:flutter_test/flutter_test.dart';
import 'package:voyza/models/location_model.dart';
import 'package:voyza/models/saved_location.dart';

SavedLocation _row({bool done = false, DateTime? doneAt}) => SavedLocation(
      id: 'row-1',
      userId: 'user-1',
      name: 'Kiyomizu-dera',
      lat: 34.995,
      lng: 135.785,
      createdAt: DateTime(2027, 4, 1),
      fingerprint: 'fp',
      isDone: done,
      doneAt: doneAt,
    );

void main() {
  group('SavedLocation.doneAt', () {
    test('sent as a UTC moment, and read back as the same moment', () {
      final at = DateTime(2027, 4, 15, 9, 34);
      final json = _row(done: true, doneAt: at).toJson();
      expect(json['done_at'], at.toUtc().toIso8601String());
      expect((json['done_at'] as String).endsWith('Z'), isTrue);
      final back = SavedLocation.fromJson(json);
      expect(back.doneAt!.isAtSameMomentAs(at), isTrue);
    });

    test('left out of the upload when this device does not know it', () {
      // The upload is an upsert: a null here would erase a time another
      // phone (or the server trigger) already wrote.
      expect(_row(done: true).toJson().containsKey('done_at'), isFalse);
      expect(_row().toJson().containsKey('done_at'), isFalse);
    });

    test('a row from the server without the column reads as unknown', () {
      final json = _row(done: true).toJson();
      expect(SavedLocation.fromJson(json).doneAt, isNull);
      expect(SavedLocation.fromJson({...json, 'done_at': null}).doneAt, isNull);
    });

    test('copyWith keeps it, null clears it, the model carries it', () {
      final row = _row(done: true, doneAt: DateTime(2027, 4, 15, 9, 34));
      expect(row.copyWith(name: 'x').doneAt, row.doneAt);
      expect(row.copyWith(doneAt: null).doneAt, isNull);
      final model = row.toLocationModel();
      expect(model.doneAt, row.doneAt);
      expect(model.copyWith(name: 'x').doneAt, row.doneAt);
      expect(model.copyWith(doneAt: null).doneAt, isNull);
      expect(LocationModel.fromJson(model.toJson()).doneAt, row.doneAt);
    });

    test('a different visit time changes the content signature', () {
      expect(
          _row(done: true, doneAt: DateTime(2027, 4, 15, 9, 34))
              .contentSignature(),
          isNot(_row(done: true, doneAt: DateTime(2027, 4, 15, 9, 35))
              .contentSignature()));
    });

    test('the server echo of this device\'s own write is no change', () {
      final mine = _row(done: true, doneAt: DateTime(2027, 4, 15, 9, 34, 12));
      final echo = SavedLocation.fromJson(mine.toJson());
      expect(echo.contentSignature(), mine.contentSignature());
    });
  });
}
