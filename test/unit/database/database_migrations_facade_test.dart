/// DatabaseMigrations 门面 API 冒烟测试。
///
/// 迁移步骤拆分到 migrations/ 后，门面仍应暴露 currentVersion 与各升级入口。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/database/database_migrations.dart';

void main() {
  group('DatabaseMigrations 门面 API', () {
    test('currentVersion 与升级入口仍可用', () {
      expect(DatabaseMigrations.currentVersion, 59);
      expect(DatabaseMigrations.createV1Tables, isNotNull);
      expect(DatabaseMigrations.upgrade, isNotNull);
      expect(DatabaseMigrations.repair, isNotNull);
    });
  });
}
