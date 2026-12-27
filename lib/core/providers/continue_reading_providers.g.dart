// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'continue_reading_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

String _$shelfLastReadTimesHash() =>
    r'3610afc79f81657e2c062b16dd107c0a44381b4c';

/// 全本最近阅读时间表（novelUrl → lastReadTime 毫秒）
///
/// Copied from [shelfLastReadTimes].
@ProviderFor(shelfLastReadTimes)
final shelfLastReadTimesProvider =
    AutoDisposeFutureProvider<Map<String, int>>.internal(
  shelfLastReadTimes,
  name: r'shelfLastReadTimesProvider',
  debugGetCreateSourceHash: const bool.fromEnvironment('dart.vm.product')
      ? null
      : _$shelfLastReadTimesHash,
  dependencies: null,
  allTransitiveDependencies: null,
);

@Deprecated('Will be removed in 3.0. Use Ref instead')
// ignore: unused_element
typedef ShelfLastReadTimesRef = AutoDisposeFutureProviderRef<Map<String, int>>;
String _$continueReadingInfoHash() =>
    r'7277276a0e73a8f649f616207a197d5dadd5d968';

/// 续读卡：最近阅读的一本（无阅读记录 / 书已不在架 / 章节为空 → null）
///
/// 注意：所有 `ref.watch` 必须在首个 `await` 之前完成。Riverpod 在 provider
/// 重算时会清空旧依赖订阅；若在 `await` 之后才 watch 一个 autoDispose
/// provider（此前是 `bookshelfNovelsProvider`），它在等待期间会因失去监听被
/// 销毁，随后重建成 loading → 返回 null → 完成通知又触发本 provider 重算，
/// 形成无限重启循环，导致书架续读卡占位（120dp）与空态（8dp）每帧交替、
/// 整页上下抖动（2026-12-23 预览版实证）。
///
/// 同时不走 `bookshelfNovelsProvider` / `currentBookshelfProvider`：续读卡是
/// 全书维度，不应受当前选中分架影响；并只从主线小说（`getNovels` 排除番外行）
/// 中挑选最近阅读的一本。
///
/// Copied from [continueReadingInfo].
@ProviderFor(continueReadingInfo)
final continueReadingInfoProvider =
    AutoDisposeFutureProvider<ContinueReadingInfo?>.internal(
  continueReadingInfo,
  name: r'continueReadingInfoProvider',
  debugGetCreateSourceHash: const bool.fromEnvironment('dart.vm.product')
      ? null
      : _$continueReadingInfoHash,
  dependencies: null,
  allTransitiveDependencies: null,
);

@Deprecated('Will be removed in 3.0. Use Ref instead')
// ignore: unused_element
typedef ContinueReadingInfoRef
    = AutoDisposeFutureProviderRef<ContinueReadingInfo?>;
// ignore_for_file: type=lint
// ignore_for_file: subtype_of_sealed_class, invalid_use_of_internal_member, invalid_use_of_visible_for_testing_member, deprecated_member_use_from_same_package
