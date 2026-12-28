// The singleton requires a sqflite factory subtype that the FFI facade omits.
// ignore: depend_on_referenced_packages
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Redirect the app singleton while keeping its production schema and migrations.
class WrappedMemoryFactory implements SqfliteDatabaseFactoryLogger {
  @override
  Future<String> getDatabasesPath() async => '.';

  @override
  Future<Database> openDatabase(String path, {OpenDatabaseOptions? options}) =>
      databaseFactoryFfiNoIsolate.openDatabase(inMemoryDatabasePath,
          options: options);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
