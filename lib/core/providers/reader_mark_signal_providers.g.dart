// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'reader_mark_signal_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

String _$readerMarkCountByChapterHash() =>
    r'5db33bdb71b192696c2d7d0bec1ecc1f674d796b';

/// Copied from Dart SDK
class _SystemHash {
  _SystemHash._();

  static int combine(int hash, int value) {
    // ignore: parameter_assignments
    hash = 0x1fffffff & (hash + value);
    // ignore: parameter_assignments
    hash = 0x1fffffff & (hash + ((0x0007ffff & hash) << 10));
    return hash ^ (hash >> 6);
  }

  static int finish(int hash) {
    // ignore: parameter_assignments
    hash = 0x1fffffff & (hash + ((0x03ffffff & hash) << 3));
    // ignore: parameter_assignments
    hash = hash ^ (hash >> 11);
    return 0x1fffffff & (hash + ((0x00003fff & hash) << 15));
  }
}

/// 每章批注数（chapterUrl → 数量；章节行角标）。
/// watch 信号：标注写路径 bump 后自动重查。
///
/// Copied from [readerMarkCountByChapter].
@ProviderFor(readerMarkCountByChapter)
const readerMarkCountByChapterProvider = ReaderMarkCountByChapterFamily();

/// 每章批注数（chapterUrl → 数量；章节行角标）。
/// watch 信号：标注写路径 bump 后自动重查。
///
/// Copied from [readerMarkCountByChapter].
class ReaderMarkCountByChapterFamily
    extends Family<AsyncValue<Map<String, int>>> {
  /// 每章批注数（chapterUrl → 数量；章节行角标）。
  /// watch 信号：标注写路径 bump 后自动重查。
  ///
  /// Copied from [readerMarkCountByChapter].
  const ReaderMarkCountByChapterFamily();

  /// 每章批注数（chapterUrl → 数量；章节行角标）。
  /// watch 信号：标注写路径 bump 后自动重查。
  ///
  /// Copied from [readerMarkCountByChapter].
  ReaderMarkCountByChapterProvider call(
    String novelUrl,
  ) {
    return ReaderMarkCountByChapterProvider(
      novelUrl,
    );
  }

  @override
  ReaderMarkCountByChapterProvider getProviderOverride(
    covariant ReaderMarkCountByChapterProvider provider,
  ) {
    return call(
      provider.novelUrl,
    );
  }

  static const Iterable<ProviderOrFamily>? _dependencies = null;

  @override
  Iterable<ProviderOrFamily>? get dependencies => _dependencies;

  static const Iterable<ProviderOrFamily>? _allTransitiveDependencies = null;

  @override
  Iterable<ProviderOrFamily>? get allTransitiveDependencies =>
      _allTransitiveDependencies;

  @override
  String? get name => r'readerMarkCountByChapterProvider';
}

/// 每章批注数（chapterUrl → 数量；章节行角标）。
/// watch 信号：标注写路径 bump 后自动重查。
///
/// Copied from [readerMarkCountByChapter].
class ReaderMarkCountByChapterProvider
    extends AutoDisposeFutureProvider<Map<String, int>> {
  /// 每章批注数（chapterUrl → 数量；章节行角标）。
  /// watch 信号：标注写路径 bump 后自动重查。
  ///
  /// Copied from [readerMarkCountByChapter].
  ReaderMarkCountByChapterProvider(
    String novelUrl,
  ) : this._internal(
          (ref) => readerMarkCountByChapter(
            ref as ReaderMarkCountByChapterRef,
            novelUrl,
          ),
          from: readerMarkCountByChapterProvider,
          name: r'readerMarkCountByChapterProvider',
          debugGetCreateSourceHash:
              const bool.fromEnvironment('dart.vm.product')
                  ? null
                  : _$readerMarkCountByChapterHash,
          dependencies: ReaderMarkCountByChapterFamily._dependencies,
          allTransitiveDependencies:
              ReaderMarkCountByChapterFamily._allTransitiveDependencies,
          novelUrl: novelUrl,
        );

  ReaderMarkCountByChapterProvider._internal(
    super._createNotifier, {
    required super.name,
    required super.dependencies,
    required super.allTransitiveDependencies,
    required super.debugGetCreateSourceHash,
    required super.from,
    required this.novelUrl,
  }) : super.internal();

  final String novelUrl;

  @override
  Override overrideWith(
    FutureOr<Map<String, int>> Function(ReaderMarkCountByChapterRef provider)
        create,
  ) {
    return ProviderOverride(
      origin: this,
      override: ReaderMarkCountByChapterProvider._internal(
        (ref) => create(ref as ReaderMarkCountByChapterRef),
        from: from,
        name: null,
        dependencies: null,
        allTransitiveDependencies: null,
        debugGetCreateSourceHash: null,
        novelUrl: novelUrl,
      ),
    );
  }

  @override
  AutoDisposeFutureProviderElement<Map<String, int>> createElement() {
    return _ReaderMarkCountByChapterProviderElement(this);
  }

  @override
  bool operator ==(Object other) {
    return other is ReaderMarkCountByChapterProvider &&
        other.novelUrl == novelUrl;
  }

  @override
  int get hashCode {
    var hash = _SystemHash.combine(0, runtimeType.hashCode);
    hash = _SystemHash.combine(hash, novelUrl.hashCode);

    return _SystemHash.finish(hash);
  }
}

@Deprecated('Will be removed in 3.0. Use Ref instead')
// ignore: unused_element
mixin ReaderMarkCountByChapterRef
    on AutoDisposeFutureProviderRef<Map<String, int>> {
  /// The parameter `novelUrl` of this provider.
  String get novelUrl;
}

class _ReaderMarkCountByChapterProviderElement
    extends AutoDisposeFutureProviderElement<Map<String, int>>
    with ReaderMarkCountByChapterRef {
  _ReaderMarkCountByChapterProviderElement(super.provider);

  @override
  String get novelUrl => (origin as ReaderMarkCountByChapterProvider).novelUrl;
}

String _$readerBookmarkCountHash() =>
    r'211b2a12f18a6f14ce8a3bd63fb4e8473a6870fb';

/// 全本书签数（作品页页签角标）。watch 书签信号自动重查。
///
/// Copied from [readerBookmarkCount].
@ProviderFor(readerBookmarkCount)
const readerBookmarkCountProvider = ReaderBookmarkCountFamily();

/// 全本书签数（作品页页签角标）。watch 书签信号自动重查。
///
/// Copied from [readerBookmarkCount].
class ReaderBookmarkCountFamily extends Family<AsyncValue<int>> {
  /// 全本书签数（作品页页签角标）。watch 书签信号自动重查。
  ///
  /// Copied from [readerBookmarkCount].
  const ReaderBookmarkCountFamily();

  /// 全本书签数（作品页页签角标）。watch 书签信号自动重查。
  ///
  /// Copied from [readerBookmarkCount].
  ReaderBookmarkCountProvider call(
    String novelUrl,
  ) {
    return ReaderBookmarkCountProvider(
      novelUrl,
    );
  }

  @override
  ReaderBookmarkCountProvider getProviderOverride(
    covariant ReaderBookmarkCountProvider provider,
  ) {
    return call(
      provider.novelUrl,
    );
  }

  static const Iterable<ProviderOrFamily>? _dependencies = null;

  @override
  Iterable<ProviderOrFamily>? get dependencies => _dependencies;

  static const Iterable<ProviderOrFamily>? _allTransitiveDependencies = null;

  @override
  Iterable<ProviderOrFamily>? get allTransitiveDependencies =>
      _allTransitiveDependencies;

  @override
  String? get name => r'readerBookmarkCountProvider';
}

/// 全本书签数（作品页页签角标）。watch 书签信号自动重查。
///
/// Copied from [readerBookmarkCount].
class ReaderBookmarkCountProvider extends AutoDisposeFutureProvider<int> {
  /// 全本书签数（作品页页签角标）。watch 书签信号自动重查。
  ///
  /// Copied from [readerBookmarkCount].
  ReaderBookmarkCountProvider(
    String novelUrl,
  ) : this._internal(
          (ref) => readerBookmarkCount(
            ref as ReaderBookmarkCountRef,
            novelUrl,
          ),
          from: readerBookmarkCountProvider,
          name: r'readerBookmarkCountProvider',
          debugGetCreateSourceHash:
              const bool.fromEnvironment('dart.vm.product')
                  ? null
                  : _$readerBookmarkCountHash,
          dependencies: ReaderBookmarkCountFamily._dependencies,
          allTransitiveDependencies:
              ReaderBookmarkCountFamily._allTransitiveDependencies,
          novelUrl: novelUrl,
        );

  ReaderBookmarkCountProvider._internal(
    super._createNotifier, {
    required super.name,
    required super.dependencies,
    required super.allTransitiveDependencies,
    required super.debugGetCreateSourceHash,
    required super.from,
    required this.novelUrl,
  }) : super.internal();

  final String novelUrl;

  @override
  Override overrideWith(
    FutureOr<int> Function(ReaderBookmarkCountRef provider) create,
  ) {
    return ProviderOverride(
      origin: this,
      override: ReaderBookmarkCountProvider._internal(
        (ref) => create(ref as ReaderBookmarkCountRef),
        from: from,
        name: null,
        dependencies: null,
        allTransitiveDependencies: null,
        debugGetCreateSourceHash: null,
        novelUrl: novelUrl,
      ),
    );
  }

  @override
  AutoDisposeFutureProviderElement<int> createElement() {
    return _ReaderBookmarkCountProviderElement(this);
  }

  @override
  bool operator ==(Object other) {
    return other is ReaderBookmarkCountProvider && other.novelUrl == novelUrl;
  }

  @override
  int get hashCode {
    var hash = _SystemHash.combine(0, runtimeType.hashCode);
    hash = _SystemHash.combine(hash, novelUrl.hashCode);

    return _SystemHash.finish(hash);
  }
}

@Deprecated('Will be removed in 3.0. Use Ref instead')
// ignore: unused_element
mixin ReaderBookmarkCountRef on AutoDisposeFutureProviderRef<int> {
  /// The parameter `novelUrl` of this provider.
  String get novelUrl;
}

class _ReaderBookmarkCountProviderElement
    extends AutoDisposeFutureProviderElement<int> with ReaderBookmarkCountRef {
  _ReaderBookmarkCountProviderElement(super.provider);

  @override
  String get novelUrl => (origin as ReaderBookmarkCountProvider).novelUrl;
}

String _$readerMarkSignalHash() => r'd4602359b29a9ab48670ef031284f181b771ec55';

abstract class _$ReaderMarkSignal extends BuildlessAutoDisposeNotifier<int> {
  late final String novelUrl;

  int build(
    String novelUrl,
  );
}

/// 划词标注写路径刷新信号（family by novelUrl，bump 自增）
///
/// Copied from [ReaderMarkSignal].
@ProviderFor(ReaderMarkSignal)
const readerMarkSignalProvider = ReaderMarkSignalFamily();

/// 划词标注写路径刷新信号（family by novelUrl，bump 自增）
///
/// Copied from [ReaderMarkSignal].
class ReaderMarkSignalFamily extends Family<int> {
  /// 划词标注写路径刷新信号（family by novelUrl，bump 自增）
  ///
  /// Copied from [ReaderMarkSignal].
  const ReaderMarkSignalFamily();

  /// 划词标注写路径刷新信号（family by novelUrl，bump 自增）
  ///
  /// Copied from [ReaderMarkSignal].
  ReaderMarkSignalProvider call(
    String novelUrl,
  ) {
    return ReaderMarkSignalProvider(
      novelUrl,
    );
  }

  @override
  ReaderMarkSignalProvider getProviderOverride(
    covariant ReaderMarkSignalProvider provider,
  ) {
    return call(
      provider.novelUrl,
    );
  }

  static const Iterable<ProviderOrFamily>? _dependencies = null;

  @override
  Iterable<ProviderOrFamily>? get dependencies => _dependencies;

  static const Iterable<ProviderOrFamily>? _allTransitiveDependencies = null;

  @override
  Iterable<ProviderOrFamily>? get allTransitiveDependencies =>
      _allTransitiveDependencies;

  @override
  String? get name => r'readerMarkSignalProvider';
}

/// 划词标注写路径刷新信号（family by novelUrl，bump 自增）
///
/// Copied from [ReaderMarkSignal].
class ReaderMarkSignalProvider
    extends AutoDisposeNotifierProviderImpl<ReaderMarkSignal, int> {
  /// 划词标注写路径刷新信号（family by novelUrl，bump 自增）
  ///
  /// Copied from [ReaderMarkSignal].
  ReaderMarkSignalProvider(
    String novelUrl,
  ) : this._internal(
          () => ReaderMarkSignal()..novelUrl = novelUrl,
          from: readerMarkSignalProvider,
          name: r'readerMarkSignalProvider',
          debugGetCreateSourceHash:
              const bool.fromEnvironment('dart.vm.product')
                  ? null
                  : _$readerMarkSignalHash,
          dependencies: ReaderMarkSignalFamily._dependencies,
          allTransitiveDependencies:
              ReaderMarkSignalFamily._allTransitiveDependencies,
          novelUrl: novelUrl,
        );

  ReaderMarkSignalProvider._internal(
    super._createNotifier, {
    required super.name,
    required super.dependencies,
    required super.allTransitiveDependencies,
    required super.debugGetCreateSourceHash,
    required super.from,
    required this.novelUrl,
  }) : super.internal();

  final String novelUrl;

  @override
  int runNotifierBuild(
    covariant ReaderMarkSignal notifier,
  ) {
    return notifier.build(
      novelUrl,
    );
  }

  @override
  Override overrideWith(ReaderMarkSignal Function() create) {
    return ProviderOverride(
      origin: this,
      override: ReaderMarkSignalProvider._internal(
        () => create()..novelUrl = novelUrl,
        from: from,
        name: null,
        dependencies: null,
        allTransitiveDependencies: null,
        debugGetCreateSourceHash: null,
        novelUrl: novelUrl,
      ),
    );
  }

  @override
  AutoDisposeNotifierProviderElement<ReaderMarkSignal, int> createElement() {
    return _ReaderMarkSignalProviderElement(this);
  }

  @override
  bool operator ==(Object other) {
    return other is ReaderMarkSignalProvider && other.novelUrl == novelUrl;
  }

  @override
  int get hashCode {
    var hash = _SystemHash.combine(0, runtimeType.hashCode);
    hash = _SystemHash.combine(hash, novelUrl.hashCode);

    return _SystemHash.finish(hash);
  }
}

@Deprecated('Will be removed in 3.0. Use Ref instead')
// ignore: unused_element
mixin ReaderMarkSignalRef on AutoDisposeNotifierProviderRef<int> {
  /// The parameter `novelUrl` of this provider.
  String get novelUrl;
}

class _ReaderMarkSignalProviderElement
    extends AutoDisposeNotifierProviderElement<ReaderMarkSignal, int>
    with ReaderMarkSignalRef {
  _ReaderMarkSignalProviderElement(super.provider);

  @override
  String get novelUrl => (origin as ReaderMarkSignalProvider).novelUrl;
}

String _$readerBookmarkSignalHash() =>
    r'63a91d152dd0a4bef2e3e1062f141eaeead9d3e6';

abstract class _$ReaderBookmarkSignal
    extends BuildlessAutoDisposeNotifier<int> {
  late final String novelUrl;

  int build(
    String novelUrl,
  );
}

/// 阅读书签写路径刷新信号（family by novelUrl）
///
/// Copied from [ReaderBookmarkSignal].
@ProviderFor(ReaderBookmarkSignal)
const readerBookmarkSignalProvider = ReaderBookmarkSignalFamily();

/// 阅读书签写路径刷新信号（family by novelUrl）
///
/// Copied from [ReaderBookmarkSignal].
class ReaderBookmarkSignalFamily extends Family<int> {
  /// 阅读书签写路径刷新信号（family by novelUrl）
  ///
  /// Copied from [ReaderBookmarkSignal].
  const ReaderBookmarkSignalFamily();

  /// 阅读书签写路径刷新信号（family by novelUrl）
  ///
  /// Copied from [ReaderBookmarkSignal].
  ReaderBookmarkSignalProvider call(
    String novelUrl,
  ) {
    return ReaderBookmarkSignalProvider(
      novelUrl,
    );
  }

  @override
  ReaderBookmarkSignalProvider getProviderOverride(
    covariant ReaderBookmarkSignalProvider provider,
  ) {
    return call(
      provider.novelUrl,
    );
  }

  static const Iterable<ProviderOrFamily>? _dependencies = null;

  @override
  Iterable<ProviderOrFamily>? get dependencies => _dependencies;

  static const Iterable<ProviderOrFamily>? _allTransitiveDependencies = null;

  @override
  Iterable<ProviderOrFamily>? get allTransitiveDependencies =>
      _allTransitiveDependencies;

  @override
  String? get name => r'readerBookmarkSignalProvider';
}

/// 阅读书签写路径刷新信号（family by novelUrl）
///
/// Copied from [ReaderBookmarkSignal].
class ReaderBookmarkSignalProvider
    extends AutoDisposeNotifierProviderImpl<ReaderBookmarkSignal, int> {
  /// 阅读书签写路径刷新信号（family by novelUrl）
  ///
  /// Copied from [ReaderBookmarkSignal].
  ReaderBookmarkSignalProvider(
    String novelUrl,
  ) : this._internal(
          () => ReaderBookmarkSignal()..novelUrl = novelUrl,
          from: readerBookmarkSignalProvider,
          name: r'readerBookmarkSignalProvider',
          debugGetCreateSourceHash:
              const bool.fromEnvironment('dart.vm.product')
                  ? null
                  : _$readerBookmarkSignalHash,
          dependencies: ReaderBookmarkSignalFamily._dependencies,
          allTransitiveDependencies:
              ReaderBookmarkSignalFamily._allTransitiveDependencies,
          novelUrl: novelUrl,
        );

  ReaderBookmarkSignalProvider._internal(
    super._createNotifier, {
    required super.name,
    required super.dependencies,
    required super.allTransitiveDependencies,
    required super.debugGetCreateSourceHash,
    required super.from,
    required this.novelUrl,
  }) : super.internal();

  final String novelUrl;

  @override
  int runNotifierBuild(
    covariant ReaderBookmarkSignal notifier,
  ) {
    return notifier.build(
      novelUrl,
    );
  }

  @override
  Override overrideWith(ReaderBookmarkSignal Function() create) {
    return ProviderOverride(
      origin: this,
      override: ReaderBookmarkSignalProvider._internal(
        () => create()..novelUrl = novelUrl,
        from: from,
        name: null,
        dependencies: null,
        allTransitiveDependencies: null,
        debugGetCreateSourceHash: null,
        novelUrl: novelUrl,
      ),
    );
  }

  @override
  AutoDisposeNotifierProviderElement<ReaderBookmarkSignal, int>
      createElement() {
    return _ReaderBookmarkSignalProviderElement(this);
  }

  @override
  bool operator ==(Object other) {
    return other is ReaderBookmarkSignalProvider && other.novelUrl == novelUrl;
  }

  @override
  int get hashCode {
    var hash = _SystemHash.combine(0, runtimeType.hashCode);
    hash = _SystemHash.combine(hash, novelUrl.hashCode);

    return _SystemHash.finish(hash);
  }
}

@Deprecated('Will be removed in 3.0. Use Ref instead')
// ignore: unused_element
mixin ReaderBookmarkSignalRef on AutoDisposeNotifierProviderRef<int> {
  /// The parameter `novelUrl` of this provider.
  String get novelUrl;
}

class _ReaderBookmarkSignalProviderElement
    extends AutoDisposeNotifierProviderElement<ReaderBookmarkSignal, int>
    with ReaderBookmarkSignalRef {
  _ReaderBookmarkSignalProviderElement(super.provider);

  @override
  String get novelUrl => (origin as ReaderBookmarkSignalProvider).novelUrl;
}
// ignore_for_file: type=lint
// ignore_for_file: subtype_of_sealed_class, invalid_use_of_internal_member, invalid_use_of_visible_for_testing_member, deprecated_member_use_from_same_package
