/// 找书落地页（UI 2.0 P4 · design/ui-redesign-v4 屏 7「找书」）
///
/// 常用站点宫格 + URL/书名搜索 + 最近访问；网页态复用既有 WebView
/// 提取链（目录识别 / 站点脚本 / 加入书架），不另造浏览器。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers/find_book_providers.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../widgets/bookmark_panel.dart';
import '../widgets/site_script_panel.dart';
import 'webview_browser_screen.dart';

class FindBookScreen extends ConsumerStatefulWidget {
  /// 当前 Tab 是否可见（IndexedStack 会保留隐藏页；隐藏页不得拦截返回键）
  final bool active;

  const FindBookScreen({super.key, this.active = true});

  @override
  ConsumerState<FindBookScreen> createState() => _FindBookScreenState();
}

class _FindBookScreenState extends ConsumerState<FindBookScreen> {
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  String? _webUrl;

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _openUrl(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return;
    final isUrl = RegExp(r'^https?://', caseSensitive: false).hasMatch(value);
    final url =
        isUrl ? value : 'https://so.com/s?q=${Uri.encodeComponent(value)}';
    FocusScope.of(context).unfocus();
    setState(() => _webUrl = url);
  }

  void _returnToFinder() {
    setState(() => _webUrl = null);
    ref.invalidate(findBookRecentProvider);
  }

  @override
  Widget build(BuildContext context) {
    if (_webUrl != null) {
      return WebViewBrowserScreen(
        active: widget.active,
        initialUrl: _webUrl,
        onExit: _returnToFinder,
      );
    }
    final c = context.appColors;
    final sitesAsync = ref.watch(findBookSitesProvider);
    final recentAsync = ref.watch(findBookRecentProvider);
    final sites = sitesAsync.valueOrNull ?? const <FindBookSite>[];

    return Scaffold(
      backgroundColor: c.surface,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 32),
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('找书',
                          style: AppTypography.display.copyWith(color: c.ink)),
                      const SizedBox(height: 4),
                      Text('站点取书 · 自动识别目录',
                          style: TextStyle(fontSize: 12.5, color: c.inkSoft)),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '收藏夹',
                  onPressed: () => _showBookmarks(context),
                  icon: Icon(Icons.bookmark_border, color: c.ink),
                ),
                IconButton(
                  tooltip: '脚本管理',
                  onPressed: () => _showScripts(context),
                  icon: Icon(Icons.code, color: c.ink),
                ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _searchController,
              focusNode: _searchFocusNode,
              textInputAction: TextInputAction.search,
              onSubmitted: _openUrl,
              decoration: InputDecoration(
                hintText: '搜书名、作者，或粘贴网址',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  tooltip: '搜索',
                  onPressed: () => _openUrl(_searchController.text),
                  icon: const Icon(Icons.arrow_forward),
                ),
                filled: true,
                fillColor: c.surface2,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: c.line),
                ),
              ),
            ),
            const SizedBox(height: 22),
            _SectionTitle(
              title: '常用站点',
              action: '管理',
              onAction: () => _manageSites(context, sites),
            ),
            const SizedBox(height: 10),
            if (sitesAsync.isLoading)
              const Center(child: CircularProgressIndicator())
            else if (sites.isEmpty)
              _EmptyHint(
                text: '还没有站点，点「管理」添加常用书源',
                actionLabel: '添加站点',
                onAction: () => _manageSites(context, sites),
              )
            else
              GridView.count(
                crossAxisCount: 4,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 14,
                crossAxisSpacing: 10,
                children: [
                  for (final site in sites)
                    _SiteTile(
                      site: site,
                      onTap: () => _openUrl(site.url),
                    ),
                ],
              ),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: c.accent2.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: c.accent2.withValues(alpha: 0.22)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.auto_awesome, size: 18, color: c.agentAccent),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      '打开小说目录页，底部会自动出现「加入书架」。章节列表、封面、简介一次识别，命中站点脚本时无需 AI。',
                      style: TextStyle(
                          fontSize: 12, height: 1.6, color: c.inkSoft),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            _SectionTitle(
              title: '最近访问',
              action: recentAsync.valueOrNull?.isNotEmpty == true ? '清空' : null,
              onAction: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: const Text('清空最近访问'),
                    content: const Text('仅清除找书记录，不影响收藏夹。'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('清空')),
                    ],
                  ),
                );
                if (ok == true) {
                  await clearFindBookRecent(
                      ProviderScope.containerOf(context, listen: false));
                }
              },
            ),
            const SizedBox(height: 4),
            if (recentAsync.isLoading)
              const Center(child: CircularProgressIndicator())
            else if ((recentAsync.valueOrNull ?? const []).isEmpty)
              _EmptyHint(
                text: '还没有浏览记录',
                actionLabel: '去搜索',
                onAction: _searchFocusNode.requestFocus,
              )
            else
              for (final item in recentAsync.valueOrNull!)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.history, color: c.inkSoft),
                  title: Text(item.title,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(item.url,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: Icon(Icons.chevron_right, color: c.inkSoft),
                  onTap: () => _openUrl(item.url),
                ),
          ],
        ),
      ),
    );
  }

  Future<void> _showBookmarks(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => BookmarkPanel(onNavigate: _openUrl),
    );
  }

  Future<void> _showScripts(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const SiteScriptPanel(),
    );
  }

  Future<void> _manageSites(
      BuildContext context, List<FindBookSite> sites) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: _ManageSitesSheet(sites: sites),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String title;
  final String? action;
  final VoidCallback? onAction;

  const _SectionTitle({required this.title, this.action, this.onAction});

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Row(
      children: [
        Expanded(
          child: Text(title,
              style: AppTypography.novelTitle
                  .copyWith(fontSize: 17, color: c.ink)),
        ),
        if (action != null)
          TextButton(onPressed: onAction, child: Text(action!)),
      ],
    );
  }
}

class _SiteTile extends StatelessWidget {
  final FindBookSite site;
  final VoidCallback onTap;

  const _SiteTile({required this.site, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Column(
        children: [
          Container(
            width: 52,
            height: 52,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [c.accent2, c.agentAccent]),
              borderRadius: BorderRadius.circular(16),
              boxShadow: const [
                BoxShadow(
                    color: Color(0x22000000),
                    blurRadius: 14,
                    offset: Offset(0, 4)),
              ],
            ),
            child: Text(site.displayBadge,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w700)),
          ),
          const SizedBox(height: 6),
          Text(site.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, color: c.inkSoft)),
        ],
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _EmptyHint({
    required this.text,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12.5, color: c.inkSoft)),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 8),
            TextButton(onPressed: onAction, child: Text(actionLabel!)),
          ],
        ],
      ),
    );
  }
}

class _ManageSitesSheet extends ConsumerStatefulWidget {
  final List<FindBookSite> sites;

  const _ManageSitesSheet({required this.sites});

  @override
  ConsumerState<_ManageSitesSheet> createState() => _ManageSitesSheetState();
}

class _ManageSitesSheetState extends ConsumerState<_ManageSitesSheet> {
  final _nameController = TextEditingController();
  final _urlController = TextEditingController();

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final sites = ref.watch(findBookSitesProvider).valueOrNull ?? widget.sites;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      builder: (context, scrollController) => Container(
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: ListView(
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                    color: c.line2, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 12),
            Text('管理常用站点',
                style: AppTypography.novelTitle.copyWith(fontSize: 19)),
            const SizedBox(height: 12),
            for (final site in sites)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(site.name),
                subtitle: Text(site.url,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  tooltip: '删除 ${site.name}',
                  icon: Icon(Icons.delete_outline, color: c.error),
                  onPressed: () => writeFindBookSites(
                      ProviderScope.containerOf(context, listen: false),
                      sites.where((s) => s.url != site.url).toList()),
                ),
              ),
            const Divider(height: 24),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(labelText: '站点名称'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _urlController,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(labelText: '站点网址（https://）'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                TextButton(
                  onPressed: () => writeFindBookSites(
                      ProviderScope.containerOf(context, listen: false),
                      kDefaultFindBookSites),
                  child: const Text('恢复默认'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () {
                    final name = _nameController.text.trim();
                    final url = _urlController.text.trim();
                    if (name.isEmpty ||
                        !RegExp(r'^https?://', caseSensitive: false)
                            .hasMatch(url)) {
                      return;
                    }
                    writeFindBookSites(
                        ProviderScope.containerOf(context, listen: false), [
                      ...sites,
                      FindBookSite(name: name, url: url),
                    ]);
                    _nameController.clear();
                    _urlController.clear();
                  },
                  child: const Text('添加'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
