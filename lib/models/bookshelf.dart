/// 书架分类（按"小说来源"派生）
///
/// ## 设计变更
///
/// 旧设计：用户在 UI 中增删改书架（`bookshelves` + `novel_bookshelves` 多对多）。
/// 新设计：书架仅由"小说来源"派生——
///
/// - [BookshelfKind.all]：全部小说（不过滤 URL）。
/// - [BookshelfKind.original]：原创（`custom://` 前缀，AI Agent/手动创建）。
/// - [BookshelfKind.online]：联网，**按来源网站（URL host）再拆分**，
///   每个有藏书的站点一个书架（[Bookshelf.domain] 持有站点 host）。
///
/// UI Tab 列表由 [Bookshelf.tabShelves] 动态生成（全部/原创固定 + 各来源站点），
/// 用户不可手动调整分类，也不能把小说从 A 书架"移动"到 B 书架
/// （分类由 URL 决定，无法手动改）。
///
/// ## 数据表
///
/// 旧的 `bookshelves` / `novel_bookshelves` 数据表保留在 schema 中以避免破坏性
/// migration（其内残留数据无副作用，运行时不再读写）。如未来确认无用户依赖，
/// 可在下个 schema 大版本里 DROP。
class Bookshelf {
  /// 书架分类（内存枚举值，不对应数据库主键）。
  final BookshelfKind kind;

  /// 书架显示名（站点书架为去掉 `www.` 前缀的 host，见 [siteDisplayName]）
  final String name;

  /// 站点书架的来源网站 host（小写，如 `www.example.com`）。
  ///
  /// 仅 [BookshelfKind.online] 的按站点拆分书架非空；与站点提取脚本
  /// 体系（`site_scripts.domain`）同源：`Uri.tryParse(url)?.host`。
  final String? domain;

  const Bookshelf({
    required this.kind,
    required this.name,
    this.domain,
  });

  /// UI Tab 书架列表：全部/原创固定 + 按来源站点拆分的联网书架。
  ///
  /// [siteDomains] 为有藏书的站点 host 列表（由仓库按最近活跃排序），
  /// 顺序即 Tab 顺序。
  ///
  /// [displayNames] 为 `domain -> 站点显示名`（来自 `site_scripts.display_name`，
  /// 如 `www.qidian.com -> 起点中文网`）；未命中的站点回退 host
  /// （见 [siteDisplayName]）。
  static List<Bookshelf> tabShelves(
    List<String> siteDomains, {
    Map<String, String> displayNames = const {},
  }) {
    return [
      const Bookshelf(kind: BookshelfKind.all, name: '全部'),
      const Bookshelf(kind: BookshelfKind.original, name: '原创'),
      for (final domain in siteDomains)
        Bookshelf(
          kind: BookshelfKind.online,
          name: displayNames[domain.toLowerCase()] ?? siteDisplayName(domain),
          domain: domain,
        ),
    ];
  }

  /// 站点书架默认显示名：去掉 `www.` 前缀的 host（如 `www.qidian.com` →
  /// `qidian.com`）。站点在 `site_scripts.display_name` 登记过名字时，
  /// 展示方优先用登记名，本方法仅作回退。
  static String siteDisplayName(String host) {
    return host.startsWith('www.') ? host.substring('www.'.length) : host;
  }

  /// 是否为按站点拆分的联网书架
  bool get isSiteShelf => kind == BookshelfKind.online && domain != null;

  @override
  String toString() => 'Bookshelf(kind: $kind, name: $name, domain: $domain)';

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Bookshelf && other.kind == kind && other.domain == domain;
  }

  @override
  int get hashCode => Object.hash(kind, domain);
}

/// 书架分类（按来源派生）
enum BookshelfKind {
  /// 全部小说（不过滤 URL）
  all,

  /// 原创（`custom://` 前缀，由 Agent 工具或独立入口创建的小说）
  original,

  /// 联网（非 `custom://` 的 URL，浏览器加入或书源抓取）。
  ///
  /// 书架页按来源网站（URL host）拆分展示；host 持有在
  /// [Bookshelf.domain]，裸 kind 仅为聚合语义（旧"联网"Tab、统计查询）。
  online,
}
