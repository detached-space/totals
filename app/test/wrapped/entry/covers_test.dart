import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_home.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_payment_time.dart';
import 'package:totals/_redesign/wrapped/data/wrapped_year.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_covers.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_library.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_payments.dart';
import 'package:totals/_redesign/wrapped/entry/wrapped_thumbnail.dart';
import 'package:totals/models/category.dart';
import 'package:totals/models/transaction.dart';
import 'package:totals/providers/transaction_provider.dart';

import '../film/long_year.dart';
import '../player/fixture.dart';
import 'fixture.dart';

class _Payments extends Fake implements TransactionProvider {
  @override
  WrappedHome? wrappedHome;
  @override
  int get dataVersion => 1;
  @override
  bool get isLoading => false;
  @override
  List<Category> get categories => const [];
  @override
  final allTransactions = <Transaction>[];
  double returned = 0;
  int reads = 0;
  @override
  double netExpenseAmountForTransaction(Transaction transaction) {
    reads++;
    return transaction.amount - returned;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  late TestSource source;
  late int token;
  late int profile;
  WrappedLibrary start({Future<Directory> Function()? directory}) {
    final fixture = source.library();
    return WrappedLibrary(
      covers: WrappedCovers(directory: directory ?? () async => folder),
      source: source,
      prepare: fixture.prepare,
      season: fixture.season,
      profile: () async => profile,
      payments: (_, year) async =>
          (stamp: token, load: () => source.load(year)),
    );
  }

  Future<WrappedCoverSlot> read(WrappedLibrary library,
      [int year = 2026]) async {
    final slot = library.covers.slot(profile, year);
    await slot.restore();
    await library.check(slot, () => true);
    return slot;
  }

  setUp(() async {
    final root = Directory('../output/wrapped-in-app/build/screens');
    await root.create(recursive: true);
    folder = await root.createTemp('cache-test-');
    profile = 4;
    token = 810;
    source = TestSource(year: tinyYear());
  });

  tearDown(() => folder.delete(recursive: true));

  if (Platform.environment['WRAPPED_BENCH'] != null) {
    test('measure how long drawing the cover holds the UI isolate', () async {
      final year = longYear();
      final times = <int>[];
      for (var i = 0; i < 25; i++) {
        final watch = Stopwatch()..start();
        final painting = wrappedThumbnail(year);
        times.add(watch.elapsedMicroseconds);
        (await painting).dispose();
      }
      final cold = times.removeAt(0);
      times.sort();
      stdout.writeln('RESULT cover until first yield cold=${cold}us '
          'p50=${times[times.length ~/ 2]}us max=${times.last}us');
    });
  }

  test(
      'first visit writes one private picture, warm start never reads or prepares a year',
      () async {
    final year = source.year = longYear();
    final first = start();
    final slot = await read(first);
    expect(slot.value!.width, thumbnailSize);
    expect(source.loads, 1);
    final files = folder.listSync(recursive: true).whereType<File>();
    expect(files, hasLength(1));
    final bytes = await files.single.readAsBytes();
    expect(bytes.length, lessThan(250000));
    expect(ByteData.sublistView(bytes).getUint32(8), 0x89504e47);
    final next = start();
    final kept = await read(next);
    expect(kept.value, isNotNull);
    expect(kept.stamp, token);
    expect(source.loads, 1);
    expect(source.prepared, isEmpty);
    expect(source.questions, 0);
    final renamed = WrappedYear(
        year: year.year,
        days: year.days,
        person: WrappedPerson(name: 'Another', paid: year.person!.paid),
        paydays: year.paydays,
        loans: year.loans);
    final anonymous = await wrappedThumbnail(renamed);
    Future<Uint8List> pixels(ui.Image image) async =>
        Uint8List.sublistView((await image.toByteData())!);
    expect(
        listEquals(await pixels(anonymous), await pixels(kept.value!)), isTrue);
    anonymous.dispose();
    token++;
    source.year = tinyYear();
    final revised = await read(start());
    expect(revised.stamp, token);
    expect(source.loads, 2);
    expect(listEquals(await files.single.readAsBytes(), bytes), isFalse);
    token++;
    source.year = null;
    final gone = await read(start());
    expect(gone.value, isNull);
    expect(folder.listSync(recursive: true).whereType<File>(), isEmpty);
    expect(source.prepared, isEmpty);
  });

  test('a missing, truncated or unreadable picture is regenerated', () async {
    await read(start());
    final file = folder.listSync(recursive: true).whereType<File>().single;
    for (final damage in ['missing', 'short', 'broken']) {
      final data = await file.readAsBytes();
      final original = Uint8List.fromList(data);
      switch (damage) {
        case 'missing':
          await file.delete();
        case 'short':
          await file.writeAsBytes(data.take(10).toList());
        case 'broken':
          data.fillRange(32, data.length - 12, 0);
          await file.writeAsBytes(data);
      }
      expect((await read(start())).value, isNotNull);
      expect(listEquals(await file.readAsBytes(), original), isTrue);
    }
    expect(source.loads, 4);
    expect(source.prepared, isEmpty);
  });

  test('deletion invalidates live slots and clears only the requested files',
      () async {
    final library = start();
    final a = await read(library);
    final b = await read(library, 2027);
    profile = 7;
    final other = await read(library);
    await library.covers.clear(4);
    expect([a.value, b.value], everyElement(isNull));
    expect(other.value, isNotNull);
    expect(folder.listSync(recursive: true).whereType<File>(), hasLength(1));
    await a.replace(await wrappedThumbnail(tinyYear()), 13);
    expect(a.value, isNull);
    final write = other.replace(await wrappedThumbnail(tinyYear()), 42);
    await library.covers.clear();
    await write;
    expect(other.value, isNull);
    expect(folder.listSync(recursive: true).whereType<File>(), isEmpty);
  });

  test('a storage failure leaves a usable memory-only picture', () async {
    final library = start(
        directory: () async => throw const FileSystemException('disk full'));
    final card = await read(library);
    expect(card.value, isNotNull);
    expect(await library.open(card), same(source.year));
    expect(source.prepared, isEmpty);
  });

  test('Home and the film use the same day for ISO and numeric imports', () {
    final home = WrappedHome(profile: 4, year: 2026, today: DateTime(2027));
    final when = DateTime(2026, 3, 1, 12);
    final millis = when.millisecondsSinceEpoch;
    for (final value in [
      when.toIso8601String(),
      when.toUtc().toIso8601String(),
      '${millis ~/ 1000}',
      '$millis',
    ]) {
      final tx = Transaction(
          profileId: 4,
          type: 'DEBIT',
          reference: 'import',
          amount: 18,
          time: value);
      final date = home.paymentTime(tx, DateTime.tryParse(value)?.toLocal());
      expect(date, when, reason: value);
      expect(date, wrappedPaymentTime(value));
    }
    expect(home.deferredDates, isEmpty);
  });

  for (final days in [59, 60]) {
    test('only unfinished dates are read when Home knows $days days', () async {
      final today = DateTime(2027);
      final home = WrappedHome(profile: 4, year: 2026, today: today);
      final payments = _Payments()..wrappedHome = home;
      for (var i = 1; i <= days; i++) {
        final date = DateTime(2026, 1, i);
        home.record(date, spent: 12);
        payments.allTransactions.add(Transaction(
            profileId: 4,
            reference: 'ref$i',
            time: date.toIso8601String(),
            type: 'DEBIT',
            amount: 12));
      }
      final legacy = Transaction(
          profileId: 4,
          type: 'DEBIT',
          reference: 'old',
          amount: 28,
          time: '2026/03/02 11:00');
      expect(home.paymentTime(legacy, null), isNull);
      payments.allTransactions.add(legacy);
      expect(home.available, days == 60 ? true : null);
      final finished = await wrappedPayments(payments, 4, 2026, today);
      expect(payments.reads, 1);
      expect(finished.cover!.spent, days * 12 + 28);
      expect(finished.cover!.leaves, days + 1);
      expect(home.available, days == 60 ? true : null);
      payments.wrappedHome = null;
      final fromScratch = await wrappedPayments(payments, 4, 2026, today);
      expect(finished.stamp, fromScratch.stamp);
    });
  }

  test(
      'the payment token survives reorder and catches edits with the same count and date',
      () async {
    final payments = _Payments();
    Transaction tx(int id, double amount, {int owner = 4}) => Transaction(
        profileId: owner,
        type: 'DEBIT',
        reference: 'ref$id',
        amount: amount,
        time: DateTime(2026, 1, id, 11, 30).toIso8601String());
    final rows = payments.allTransactions
      ..addAll([
        tx(1, 12),
        tx(2, 24),
        for (int day = 3; day <= 60; day++) tx(day, 8),
      ]);
    Future<int> stamp() async =>
        (await wrappedPayments(payments, 4, 2026, DateTime(2027, 1, 2))).stamp;
    final original = await stamp();
    rows.insert(1, rows.removeAt(0));
    rows.add(tx(3, 14, owner: 8));
    expect(await stamp(), original);
    rows[0] = tx(2, 25);
    rows[1] = tx(1, 11);
    expect(await stamp(), isNot(original));
    rows[0] = tx(2, 24);
    rows[1] = tx(1, 12);
    payments.returned = 2;
    expect(await stamp(), isNot(original));
    payments.returned = 0;
    rows.add(tx(3, 14));
    expect(await stamp(), isNot(original));
  });
}
