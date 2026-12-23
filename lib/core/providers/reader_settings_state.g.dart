// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'reader_settings_state.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

String _$readerSettingsStateNotifierHash() =>
    r'd980166ac8c6b6d7fd772cfa288c238ec08eab27';

/// ReaderSettingsStateNotifier Provider
///
/// 管理阅读器设置状态，自动持久化到 SharedPreferences。
/// UI 2.0 改动入口：Aa 面板 → [setForNovel]（即改即见）/
/// [resetNovel]（恢复默认）/ [saveAsDefault]（设为默认）。
///
/// Copied from [ReaderSettingsStateNotifier].
@ProviderFor(ReaderSettingsStateNotifier)
final readerSettingsStateNotifierProvider = AutoDisposeAsyncNotifierProvider<
    ReaderSettingsStateNotifier, ReaderSettingsState>.internal(
  ReaderSettingsStateNotifier.new,
  name: r'readerSettingsStateNotifierProvider',
  debugGetCreateSourceHash: const bool.fromEnvironment('dart.vm.product')
      ? null
      : _$readerSettingsStateNotifierHash,
  dependencies: null,
  allTransitiveDependencies: null,
);

typedef _$ReaderSettingsStateNotifier
    = AutoDisposeAsyncNotifier<ReaderSettingsState>;
// ignore_for_file: type=lint
// ignore_for_file: subtype_of_sealed_class, invalid_use_of_internal_member, invalid_use_of_visible_for_testing_member, deprecated_member_use_from_same_package
