/// 脚本试运行验证编排（site_script_panel._ScriptCard 的业务管线抽出）
///
/// 承载「执行脚本 → 执行日志 → PUA 实测判定 → 字体校验 → OCR 还原 →
/// 指标计算」的业务编排；对话框 / 加载框 / SnackBar 等交互全部留在
/// 调用方（Widget 层）。此前整条管线内联在卡片 Widget 里，UI 与业务
/// 零分层、验证流程无法单测。
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../models/site_script.dart';
import '../services/ocr/ocr_predictor.dart';
import '../services/logger_service.dart';
import '../services/novel_agent/scenarios/webview_js_executor.dart';
import '../services/ocr_pua_renderer.dart';
import '../services/ocr_restore_service.dart';

/// 验证结果：给 UI 的纯数据（成功判定见 [success] / [ocrSuccess]）。
class VerifyOutcome {
  /// 脚本返回值的 JSON 字符串（执行失败时为 null）
  final String? resultStr;

  /// 执行错误诊断（超时 / JS 异常；null = 执行成功）
  final String? errorMsg;

  /// 返回文本含 PUA 码点（字体反爬）
  final bool needsOcr;

  /// OCR 还原后的文本（未触发 OCR 时为 null）
  final String? ocrRestoredText;

  final double? readableRatio;
  final double? decodedRatio;

  /// OCR 环节的警告 / 失败原因（不影响脚本执行成败判定）
  final String? ocrError;

  const VerifyOutcome({
    required this.resultStr,
    required this.errorMsg,
    this.needsOcr = false,
    this.ocrRestoredText,
    this.readableRatio,
    this.decodedRatio,
    this.ocrError,
  });

  /// 脚本执行成功
  bool get success => errorMsg == null && resultStr != null;

  /// OCR 整体成功：标记 OCR 的脚本，还原文本非空且无 OCR 错误
  bool get ocrSuccess => needsOcr && ocrRestoredText != null && ocrError == null;
}

class ScriptVerificationController {
  ScriptVerificationController({required Future<OcrPredictor> Function() resolvePredictor})
      : _resolvePredictor = resolvePredictor;

  /// 取 OCR 识别器（注入而非持有 Ref：调用方是 Widget，持 WidgetRef；
  /// 识别器来自 ocrPredictorProvider，测试可注入 fake）
  final Future<OcrPredictor> Function() _resolvePredictor;

  /// 执行一次试运行验证。
  ///
  /// [controller] 为浏览器 WebView controller（调用方保证非空）；
  /// [scriptType] 为 `'chapter_list_js'` / `'chapter_content_js'`；
  /// [scriptCode] 为对应类型的脚本源码（调用方按类型取出，空串守卫留 UI）。
  Future<VerifyOutcome> verify({
    required InAppWebViewController controller,
    required SiteScript script,
    required String scriptType,
    required String testUrl,
    required String scriptCode,
  }) async {
    // 一次式执行管线：{{URL}} 替换 → 函数体拆解 → 执行（120s 超时）→
    // 字符串化；超时 / JS 错误在 error 里返回，平台层空返回走 stringify 兜底。
    final pipeline =
        await WebViewJsExecutor.runExtractScript(controller, scriptCode, testUrl);
    final resultStr = pipeline.resultStr;
    final errorMsg = pipeline.error;

    // 记录执行日志（供 AI 通过 get_script_logs 查询，定位脚本面板试运行的失败）
    if (errorMsg != null) {
      LoggerService.instance.w(
        '脚本面板验证失败: domain=${script.domain} scriptType=$scriptType url=$testUrl error=$errorMsg',
        category: LogCategory.crawler,
        tags: ['headless-webview', 'script-panel-verify', 'failed'],
      );
    } else {
      LoggerService.instance.i(
        '脚本面板验证成功: domain=${script.domain} scriptType=$scriptType url=$testUrl resultLen=${resultStr?.length ?? 0}',
        category: LogCategory.crawler,
        tags: ['headless-webview', 'script-panel-verify', 'success'],
      );
    }

    // OCR 判断与还原（v48 起与正式提取路径一致：按返回文本 PUA 实测触发，
    // 不读落库的 ocr 标志——标志降级为保存时的实测记录，可能过时）
    String? ocrRestoredText;
    double? readableRatio;
    double? decodedRatio;
    String? ocrError;
    var needsOcr = false;

    if (resultStr != null && errorMsg == null) {
      try {
        final jsResult = jsonDecode(resultStr);
        final targetText = _extractOcrTargetText(jsResult, scriptType);
        needsOcr = targetText.runes.any(isPua);
        if (needsOcr) {
          final fontFamily = _extractFontFamily(jsResult);
          if (fontFamily.isEmpty) {
            ocrError = '检测到 PUA 反爬文本，但返回结果中缺少 font_family 字段（旧版脚本，建议重新生成）';
          } else {
            final restoreService = OcrRestoreService.forTesting(
              renderPua: (cp, ff) =>
                  renderPuaViaController(controller, cp, ff),
              recognizeImageFn: (b64) async =>
                  (await _resolvePredictor()).recognizeImage(b64),
            );
            // 验证字体有效性
            final fontValid = await restoreService.verifyFontFamily(fontFamily);
            if (!fontValid) {
              ocrError = '字体家族 "$fontFamily" 验证失败（PUA 渲染无差异）';
            } else {
              // 提取目标文本并还原
              final restored = await restoreService.restorePuaInText(
                targetText,
                fontFamily,
              );
              ocrRestoredText = restored.text;
              readableRatio = restoreService.readableRatio(restored.text);
              decodedRatio = restored.decodedRatio;
              if (restored.totalPuaCount == 0) {
                ocrError = '未检测到 PUA 码点（无需 OCR）';
              }
            }
          }
        }
      } on TimeoutException {
        ocrError = 'OCR 验证超时（>30秒）';
      } catch (e) {
        ocrError = 'OCR 处理异常: $e';
      }
    }

    return VerifyOutcome(
      resultStr: resultStr,
      errorMsg: errorMsg,
      needsOcr: needsOcr,
      ocrRestoredText: ocrRestoredText,
      readableRatio: readableRatio,
      decodedRatio: decodedRatio,
      ocrError: ocrError,
    );
  }

  /// 从 jsResult 提取反爬字体家族（font_family / fontFamily，trim 后空串为缺省）
  static String _extractFontFamily(dynamic data) {
    if (data is! Map) return '';
    final v = data['font_family'] ?? data['fontFamily'];
    if (v is! String) return '';
    return v.trim();
  }

  /// 从 jsResult 提取 OCR 目标文本。
  /// - chapter_content: 直接取 content
  /// - chapter_list: 拼接 title + 所有 chapters[].title
  static String _extractOcrTargetText(dynamic jsResult, String scriptType) {
    if (jsResult is! Map) return '';
    if (scriptType == 'chapter_content_js') {
      return ((jsResult['content'] as String?) ?? '');
    }
    final title = (jsResult['title'] as String?) ?? '';
    final chapters = jsResult['chapters'];
    final chapterTitles = chapters is List
        ? chapters
            .whereType<Map>()
            .map((c) => (c['title'] as String?) ?? '')
            .join(' ')
        : '';
    return '$title $chapterTitles';
  }
}
