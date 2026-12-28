import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/models/bookshelf.dart';

void main() {
  group('[Bookshelf] - 模型', () {
    test('tabShelves 生成全部/原创 + 按站点拆分的联网书架', () {
      final shelves = Bookshelf.tabShelves([
        'www.example.com',
        'm.qidian.com',
      ]);
      expect(shelves, hasLength(4));
      expect(shelves[0].kind, BookshelfKind.all);
      expect(shelves[0].domain, isNull);
      expect(shelves[1].kind, BookshelfKind.original);
      expect(shelves[2].kind, BookshelfKind.online);
      expect(shelves[2].domain, 'www.example.com');
      expect(shelves[2].name, 'example.com'); // www. 前缀剥除
      expect(shelves[3].domain, 'm.qidian.com');
      expect(shelves[3].isSiteShelf, isTrue);
    });

    test('tabShelves 无站点时只有全部/原创', () {
      expect(Bookshelf.tabShelves([]), hasLength(2));
    });

    test('tabShelves 有登记名时优先用站点显示名，未登记回退 host', () {
      final shelves = Bookshelf.tabShelves(
        [
          'www.qidian.com',
          'm.example.com',
        ],
        displayNames: {'www.qidian.com': '起点中文网'},
      );
      expect(shelves[2].domain, 'www.qidian.com');
      expect(shelves[2].name, '起点中文网'); // 登记名优先
      expect(shelves[3].domain, 'm.example.com');
      expect(shelves[3].name, 'm.example.com'); // 未登记回退 host
    });

    test('相等性按 kind + domain 判定', () {
      const a = Bookshelf(
        kind: BookshelfKind.online,
        name: 'example.com',
        domain: 'www.example.com',
      );
      const b = Bookshelf(
        kind: BookshelfKind.online,
        name: '别的显示名',
        domain: 'www.example.com',
      );
      const c = Bookshelf(
        kind: BookshelfKind.online,
        name: 'qidian.com',
        domain: 'm.qidian.com',
      );
      expect(a, equals(b)); // 显示名不参与相等性
      expect(a, isNot(equals(c)));
      expect(a.hashCode, b.hashCode);
    });

    test('siteDisplayName 剥除 www. 前缀', () {
      expect(Bookshelf.siteDisplayName('www.qidian.com'), 'qidian.com');
      expect(Bookshelf.siteDisplayName('m.qidian.com'), 'm.qidian.com');
    });
  });
}
