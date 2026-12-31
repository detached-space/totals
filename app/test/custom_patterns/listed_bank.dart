import 'dart:convert';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:totals/database/database_helper.dart';
import 'package:totals/models/bank.dart';
import 'package:totals/services/bank_config_service.dart';
import 'package:totals/services/sms_service.dart';

/// Id of the bank [seedListedBank] puts in the list.
const int listedBankId = 14;

/// Puts a bank in Totals' bank list that it has no SMS patterns for, and
/// returns it: the Cooperative Bank of Oromia, known by its name, logo and
/// senders only. That's the kind of bank teaching is for. The tests bring
/// their own so they don't lean on what banks.json lists today.
///
/// Call it on a fresh database. If patterns for this bank are ever bundled,
/// pick another bank here.
Future<Bank> seedListedBank() async {
  final service = BankConfigService();
  // The bundled list goes into the database first: saved on its own, this
  // bank would be the whole list.
  await service.getBanks(allowRemoteFetch: false);
  final db = await DatabaseHelper.instance.database;
  await db.insert(
    'banks',
    <String, Object?>{
      'id': listedBankId,
      'name': 'Cooperative Bank of Oromia',
      'shortName': 'CBO',
      'codes': jsonEncode(['CBO', 'Coop', 'COOP', 'COOPayEBIRR']),
      'image': 'assets/images/coop.png',
      'maskPattern': 4,
      'uniformMasking': 1,
      'simBased': 0,
      'colors': jsonEncode(['#00a8e8', '#0a3d62']),
    },
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
  SmsService.invalidateBankCache();
  return (await service.getBanks(allowRemoteFetch: false))
      .singleWhere((bank) => bank.id == listedBankId);
}
