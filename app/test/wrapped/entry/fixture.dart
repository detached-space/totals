import 'package:totals/_redesign/wrapped/data/wrapped_season.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_story_source.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_door.dart';
import 'package:totals/_redesign/wrapped/film/wrapped_film.dart';
import '../player/fixture.dart';

/// Supplies a new payment after each transfer correction.
class TestSource implements WrappedStorySource {
  TestSource({this.year});
  WrappedYear? year;
  int loads = 0;
  int questions = 0;
  bool hasQuestion = true;
  final answers = <bool>[];
  final prepared = <WrappedYear>[];
  @override
  Future<WrappedYear?> load(int edition) async {
    loads++;
    return year;
  }

  @override
  Future<WrappedQuestion?> question(WrappedYear year) async {
    questions++;
    return !hasQuestion
        ? null
        : WrappedQuestion(
            reference: 'q$questions',
            date: DateTime(2026, 3, 14),
            birr: 38500,
            to: 'Dawit');
  }

  @override
  Future<void> answer(WrappedQuestion question,
      {required bool wasSpending}) async {
    answers.add(wasSpending);
    if (!wasSpending && year != null) year = tinyYear();
  }

  WrappedLibrary library({int month = 1, WrappedFilmPlan? plan}) =>
      WrappedLibrary(
        source: this,
        profile: () async => 4,
        prepare: (year) async {
          prepared.add(year);
          return plan ?? TestPlan(year);
        },
        season: WrappedSeason(today: DateTime(2027, month)),
        soundtrack: (_) async => TestAudio(),
      );
}
