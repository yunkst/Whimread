// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'find_book_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

String _$findBookPrefsHash() => r'c15c4f74d02b05a66bcad5648133f60a459b2c72';

/// See also [findBookPrefs].
@ProviderFor(findBookPrefs)
final findBookPrefsProvider = AutoDisposeProvider<FindBookPrefs>.internal(
  findBookPrefs,
  name: r'findBookPrefsProvider',
  debugGetCreateSourceHash: const bool.fromEnvironment('dart.vm.product')
      ? null
      : _$findBookPrefsHash,
  dependencies: null,
  allTransitiveDependencies: null,
);

@Deprecated('Will be removed in 3.0. Use Ref instead')
// ignore: unused_element
typedef FindBookPrefsRef = AutoDisposeProviderRef<FindBookPrefs>;
String _$findBookSitesHash() => r'bc91164a995833741e799181fcd151bfc7a35be8';

/// 常用站点列表
///
/// Copied from [findBookSites].
@ProviderFor(findBookSites)
final findBookSitesProvider =
    AutoDisposeFutureProvider<List<FindBookSite>>.internal(
  findBookSites,
  name: r'findBookSitesProvider',
  debugGetCreateSourceHash: const bool.fromEnvironment('dart.vm.product')
      ? null
      : _$findBookSitesHash,
  dependencies: null,
  allTransitiveDependencies: null,
);

@Deprecated('Will be removed in 3.0. Use Ref instead')
// ignore: unused_element
typedef FindBookSitesRef = AutoDisposeFutureProviderRef<List<FindBookSite>>;
String _$findBookRecentHash() => r'7d91d0e6e55354cfd055a164a24104fc064d6594';

/// 最近访问列表
///
/// Copied from [findBookRecent].
@ProviderFor(findBookRecent)
final findBookRecentProvider =
    AutoDisposeFutureProvider<List<FindBookRecent>>.internal(
  findBookRecent,
  name: r'findBookRecentProvider',
  debugGetCreateSourceHash: const bool.fromEnvironment('dart.vm.product')
      ? null
      : _$findBookRecentHash,
  dependencies: null,
  allTransitiveDependencies: null,
);

@Deprecated('Will be removed in 3.0. Use Ref instead')
// ignore: unused_element
typedef FindBookRecentRef = AutoDisposeFutureProviderRef<List<FindBookRecent>>;
// ignore_for_file: type=lint
// ignore_for_file: subtype_of_sealed_class, invalid_use_of_internal_member, invalid_use_of_visible_for_testing_member, deprecated_member_use_from_same_package
