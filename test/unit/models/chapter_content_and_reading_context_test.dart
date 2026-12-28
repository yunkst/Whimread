import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/models/chapter_content_result.dart';
import 'package:novel_app/core/providers/reading_context_providers.dart';

/// ChapterContentResult 和 ReadingContext 单元测试
///
/// 测试核心模型的功能：
/// - ChapterContentResult: 构造、默认值
/// - ReadingContext: hasContext、none
void main() {
  group('ChapterContentResult - 模型测试', () {
    test('应该正确创建带 fromCache=true 的结果', () {
      final result = ChapterContentResult(
        content: '章节内容',
        fromCache: true,
      );

      expect(result.content, '章节内容');
      expect(result.fromCache, true);
    });

    test('应该正确创建带 fromCache=false 的结果', () {
      final result = ChapterContentResult(
        content: '章节内容',
        fromCache: false,
      );

      expect(result.content, '章节内容');
      expect(result.fromCache, false);
    });

    test('fromCache 默认值应该为 false', () {
      final result = ChapterContentResult(content: '章节内容');

      expect(result.fromCache, false);
    });

    test('应该支持空内容', () {
      final result = ChapterContentResult(content: '');

      expect(result.content, '');
      expect(result.fromCache, false);
    });
  });

  group('ReadingContext - 上下文模型测试', () {
    test('hasContext 应该为 true 当 novelTitle 不为空', () {
      const context = ReadingContext(novelTitle: '斗破苍穹');

      expect(context.hasContext, true);
    });

    test('hasContext 应该为 false 当 novelTitle 为空', () {
      const context = ReadingContext();

      expect(context.hasContext, false);
    });

    test('hasContext 应该为 false 当只有 chapterTitle 没有 novelTitle', () {
      const context = ReadingContext(chapterTitle: '第一章');

      expect(context.hasContext, false);
    });

    test('none 应该是空上下文', () {
      expect(ReadingContext.none.hasContext, false);
      expect(ReadingContext.none.novelTitle, isNull);
      expect(ReadingContext.none.chapterTitle, isNull);
      expect(ReadingContext.none.novelUrl, isNull);
    });

    test('应该正确存储 novelUrl', () {
      const context = ReadingContext(
        novelTitle: '斗破苍穹',
        novelUrl: 'https://example.com/novel/1',
      );

      expect(context.novelUrl, 'https://example.com/novel/1');
    });
  });
}
