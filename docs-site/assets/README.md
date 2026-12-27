# docs-site 静态素材目录

本目录存放 Whimread 官网的真实产品视觉资产。所有产品截图均来自 release 包，不使用旧 DEBUG 图，也不依赖 `promo_covers/`、`app_icons/` 等忽略目录。

## 来源与采集

- 采集日期：2026-12-26
- App：`com.example.novel_app`，`v3.4.0-preview.3+177`（模拟器 x86_64 split 包 `versionCode=4177`）
- 设备：Android Emulator，AVD `Medium_Phone_API_35`（API 35，x86_64）
- 原始截图：1080×2400 PNG
- 采集路径（本次临时目录，不提交仓库）：
  `C:/Users/KFEB4/AppData/Local/Temp/whimread-assets-20261226/captures/`

| 采集文件 | 真实界面 |
|---|---|
| `bookshelf.png` | 书架浅色 |
| `reader.png` | 阅读器浅色 |
| `companion.png` | 阅读器内伴读面板 |
| `bookpage.png` | 作品页 |
| `findbook.png` | 找书页 |
| `game.png` | 文字游戏真实回合（旁白、台词、概率判定与选项） |
| `night.png` | 阅读器夜间 |

采集完成后已将 App 恢复到书架、日间、覆盖翻页、默认字号（18）。

## 输出资产

### 产品 WebP

尺寸契约与 `docs-site/index.html` 的 `width` / `height` 属性一致，避免布局偏移。

| 文件 | 尺寸 | 说明 |
|---|---|---|
| `img/hero-bookshelf.webp` | 1200×900 | 书架首屏横版裁切 |
| `img/hero-reader.webp` | 540×1080 | 阅读器竖版，纸色留边完整保留顶栏与底栏 |
| `img/scene-read.webp` | 1200×900 | 浅色正文阅读场景 |
| `img/scene-rewrite.webp` | 1200×900 | 伴读面板与章节上下文 |
| `img/scene-write.webp` | 1200×900 | 作品页、目录与章节操作 |
| `img/scene-game.webp` | 1200×900 | 文字游戏真实页面 |
| `img/night-reader.webp` | 1200×1200 | 夜间阅读器方形裁切 |

WebP 使用 Pillow `quality=80` 起编，超出软预算时才逐步降质量；单张目标 `<120KB`。

### 拼图、分享卡与图标

| 文件 | 尺寸 | 说明 |
|---|---|---|
| `img/readme-collage.png` | 1200×900 | 纸色背景上的书架 / 阅读器 / 伴读真实产品拼图 |
| `og-cover.png` | 1200×630 | 品牌、口号「把喜欢的故事，读成你想要的样子。」与真实产品画面 |
| `favicon.png` | 192×192 | 品牌「随」字图标 |

### 字体子集

| 文件 | 来源 | 说明 |
|---|---|---|
| `fonts/noto-serif-sc-subset.woff2` | `assets/fonts/NotoSerifSC-Regular.ttf` | 思源宋体网页子集 |
| `fonts/noto-sans-sc-subset.woff2` | `assets/fonts/NotoSansSC-Regular.ttf` | 思源黑体网页子集 |

子集字符来自 `docs-site/*.html` 的实际可见文案、常用标点与品牌口号。使用 `pyftsubset` 生成 WOFF2，不复制约 10MB 的完整字体。Emoji 仍由系统字体回退，不包含在子集内。

## 当前输出体积

| 文件 | 字节 | 约 KiB |
|---|---:|---:|
| `img/hero-bookshelf.webp` | 30,038 | 29.3 |
| `img/hero-reader.webp` | 55,198 | 53.9 |
| `img/scene-read.webp` | 51,042 | 49.8 |
| `img/scene-rewrite.webp` | 32,220 | 31.5 |
| `img/scene-write.webp` | 23,774 | 23.2 |
| `img/scene-game.webp` | 40,570 | 39.6 |
| `img/night-reader.webp` | 53,452 | 52.2 |
| `img/readme-collage.png` | 392,848 | 383.6 |
| `og-cover.png` | 249,600 | 243.8 |
| `favicon.png` | 17,520 | 17.1 |
| `fonts/noto-sans-sc-subset.woff2` | 88,672 | 86.6 |
| `fonts/noto-serif-sc-subset.woff2` | 121,912 | 119.1 |

全部 WebP 均小于 120KB；拼图小于 700KB；OG 卡小于 300KB。

## 再生成

### 1. 准备截图

在 `captures/` 下放置以下 7 张 1080×2400 PNG，文件名需与「来源与采集」表一致：

```text
bookshelf.png  reader.png  companion.png  bookpage.png
findbook.png   game.png    night.png
```

Git Bash 操作 `/sdcard` 时需加 `MSYS2_ARG_CONV_EXCL='*'`，例如：

```bash
MSYS2_ARG_CONV_EXCL='*' adb -s emulator-5554 exec-out screencap -p > captures/bookshelf.png
MSYS2_ARG_CONV_EXCL='*' adb -s emulator-5554 shell uiautomator dump /sdcard/window.xml
```

### 2. 构建资产

需要 Python 3、Pillow、fontTools 与 WOFF2 支持（Brotli）。`pyftsubset` 必须位于 `PATH`。

```bash
python -I docs-site/scripts/build_assets.py \
  --captures-dir /path/to/captures \
  --output-dir docs-site/assets
```

只重建图片、保留现有字体时：

```bash
python -I docs-site/scripts/build_assets.py \
  --captures-dir /path/to/captures \
  --output-dir docs-site/assets \
  --skip-fonts
```

脚本只读取仓库字体与 `docs-site/*.html`，临时文件放在系统临时目录；不会读取或依赖被忽略的 `promo_covers/`、`app_icons/`。
