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
    r'9596faaece6a56f1f4affde629a737a4f1fed76a';

/// 续读卡：最近阅读的一本（无阅读记录 / 书已不在架 / 章节为空 → null）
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
