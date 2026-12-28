import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/database/database_migrations.dart';

import '../../helpers/test_database_setup.dart' as test_db;

void main() {
  test('repair 缺 v1 核心基线表时明确失败且不写库、不补空表', () async {
    final db = await test_db.TestDatabaseSetup.createInMemoryDatabase();
    addTearDown(db.close);
    await db.execute('DROP TABLE characters');
    final before = await db.query('sqlite_master', orderBy: 'name');

    await expectLater(
      DatabaseMigrations.repair(db),
      throwsA(isA<StateError>().having(
        (e) => e.message,
        'message',
        allOf(contains('v1'), contains('characters')),
      )),
    );

    expect(await db.query('sqlite_master', orderBy: 'name'), before);
    final names = (await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    ))
        .map((row) => row['name'])
        .toSet();
    expect(names, isNot(contains('characters')));
    expect(names, isNot(contains('scene_illustrations')));
  });
}
