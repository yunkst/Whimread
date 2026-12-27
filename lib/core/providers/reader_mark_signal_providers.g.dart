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
// ignore_for_file: type=lint
// ignore_for_file: subtype_of_sealed_class, invalid_use_of_internal_member, invalid_use_of_visible_for_testing_member, deprecated_member_use_from_same_package
