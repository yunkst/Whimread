#!/usr/bin/env python3
"""Build Whimread docs-site product assets from real release screenshots.

Expected capture names (1080x2400 screenshots from Medium_Phone_API_35):
  bookshelf.png, reader.png, companion.png, bookpage.png, findbook.png,
  game.png, night.png

The script never reads promo_covers/ or app_icons/. It only writes below
docs-site/assets/ and uses temporary files outside the repository.
"""

from __future__ import annotations

import argparse
import html.parser
import shutil
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont, ImageOps

ROOT = Path(__file__).resolve().parents[2]
DOCS_SITE = ROOT / "docs-site"
ASSETS_DIR = DOCS_SITE / "assets"
IMG_DIR = ASSETS_DIR / "img"
FONT_DIR = ASSETS_DIR / "fonts"
SOURCE_FONT_DIR = ROOT / "assets" / "fonts"

PAPER = "#F7F1E6"
PAPER_DEEP = "#EFE5D4"
INK = "#29251F"
MUTED = "#746B5F"
AMBER = "#B8843A"
AMBER_DEEP = "#8A5E24"

CAPTURES = {
    "bookshelf": "bookshelf.png",
    "reader": "reader.png",
    "companion": "companion.png",
    "bookpage": "bookpage.png",
    "findbook": "findbook.png",
    "game": "game.png",
    "night": "night.png",
}

# Output contract mirrors docs-site/index.html width/height attributes.
WEBP_SPECS = {
    "hero-bookshelf.webp": ("bookshelf", (1200, 900), (0, 220, 1080, 1030)),
    "hero-reader.webp": ("reader", (540, 1080), None),
    "scene-read.webp": ("reader", (1200, 900), (0, 180, 1080, 990)),
    "scene-rewrite.webp": ("companion", (1200, 900), (0, 930, 1080, 1740)),
    "scene-write.webp": ("bookpage", (1200, 900), (0, 250, 1080, 1060)),
    "scene-game.webp": ("game", (1200, 900), (0, 300, 1080, 1650)),
    "night-reader.webp": ("night", (1200, 1200), (0, 90, 1080, 990)),
}

BRAND_GLYPHS = (
    "随心阅读Whimread把喜欢的故事，读成你想要的样子。"
    "读喜欢的改不爽的写自己的真实产品画面原生小说阅读平台"
    "书架找书文字游戏我的伴读作品页设置日间夜间覆盖翻页默认字号"
)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--captures-dir",
        type=Path,
        required=True,
        help="Directory containing the seven release screenshots listed above.",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=ASSETS_DIR,
        help="Asset output directory (default: docs-site/assets).",
    )
    parser.add_argument(
        "--skip-fonts",
        action="store_true",
        help="Rebuild images only; leave existing subset fonts untouched.",
    )
    return parser.parse_args()


def load_captures(captures_dir: Path) -> dict[str, Image.Image]:
    images: dict[str, Image.Image] = {}
    missing: list[str] = []
    for key, filename in CAPTURES.items():
        path = captures_dir / filename
        if not path.is_file():
            missing.append(str(path))
            continue
        with Image.open(path) as opened:
            images[key] = opened.convert("RGB")
    if missing:
        raise FileNotFoundError(
            "Missing release screenshots:\n  " + "\n  ".join(missing)
        )
    return images


def crop_or_fit(
    image: Image.Image,
    size: tuple[int, int],
    crop: tuple[int, int, int, int] | None,
) -> Image.Image:
    if crop is not None:
        return image.crop(crop).resize(size, Image.Resampling.LANCZOS)
    return ImageOps.fit(image, size, Image.Resampling.LANCZOS, centering=(0.5, 0.5))


def save_webp(path: Path, image: Image.Image, target_bytes: int = 122_880) -> int:
    """Save around q80, stepping down only when the soft size budget requires it."""
    quality = 80
    while True:
        image.save(
            path,
            "WEBP",
            quality=quality,
            method=6,
            exact=True,
        )
        size = path.stat().st_size
        if size <= target_bytes or quality <= 64:
            return size
        quality -= 2


def font(path: Path, size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(str(path), size=size)


def serif(size: int, bold: bool = False) -> ImageFont.FreeTypeFont:
    name = "NotoSerifSC-Bold.ttf" if bold else "NotoSerifSC-Regular.ttf"
    return font(SOURCE_FONT_DIR / name, size)


def sans(size: int) -> ImageFont.FreeTypeFont:
    return font(SOURCE_FONT_DIR / "NotoSansSC-Regular.ttf", size)


def gradient_paper(size: tuple[int, int]) -> Image.Image:
    width, height = size
    top = (249, 245, 237)
    bottom = (239, 229, 212)
    image = Image.new("RGB", size)
    draw = ImageDraw.Draw(image)
    for y in range(height):
        t = y / max(1, height - 1)
        color = tuple(round(a + (b - a) * t) for a, b in zip(top, bottom))
        draw.line((0, y, width, y), fill=color)
    return image


def rounded_mask(size: tuple[int, int], radius: int) -> Image.Image:
    mask = Image.new("L", size, 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, size[0] - 1, size[1] - 1),
        radius=radius,
        fill=255,
    )
    return mask


def paste_card(
    canvas: Image.Image,
    source: Image.Image,
    box: tuple[int, int, int, int],
    *,
    radius: int = 26,
    crop: tuple[int, int, int, int] | None = None,
    rotation: float = 0.0,
    shadow: bool = True,
) -> None:
    """Paste a fitted screenshot card with rounded corners, shadow, and rotation."""
    x, y, width, height = box
    fitted = crop_or_fit(source, (width, height), crop).convert("RGBA")
    mask = rounded_mask((width, height), radius)
    fitted.putalpha(mask)

    if rotation:
        fitted = fitted.rotate(
            rotation,
            resample=Image.Resampling.BICUBIC,
            expand=True,
        )
        x -= (fitted.width - width) // 2
        y -= (fitted.height - height) // 2

    if shadow:
        shadow_layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
        alpha = fitted.getchannel("A").point(lambda value: int(value * 0.20))
        shadow_image = Image.new("RGBA", fitted.size, (55, 42, 24, 0))
        shadow_image.putalpha(alpha)
        shadow_layer.alpha_composite(shadow_image, (x + 8, y + 16))
        shadow_layer = shadow_layer.filter(ImageFilter.GaussianBlur(18))
        canvas.alpha_composite(shadow_layer)

    canvas.alpha_composite(fitted, (x, y))


def draw_brand_mark(
    draw: ImageDraw.ImageDraw,
    x: int,
    y: int,
    size: int,
) -> None:
    draw.rounded_rectangle(
        (x, y, x + size, y + size),
        radius=round(size * 0.23),
        fill=AMBER,
    )
    glyph = "随"
    mark_font = serif(round(size * 0.66), bold=True)
    bounds = draw.textbbox((0, 0), glyph, font=mark_font)
    glyph_w = bounds[2] - bounds[0]
    glyph_h = bounds[3] - bounds[1]
    draw.text(
        (
            x + (size - glyph_w) / 2 - bounds[0],
            y + (size - glyph_h) / 2 - bounds[1] - size * 0.02,
        ),
        glyph,
        font=mark_font,
        fill="#FFFDF8",
    )


def build_hero_reader(reader: Image.Image, output: Path) -> None:
    canvas = gradient_paper((540, 1080)).convert("RGBA")
    # Keep the complete product UI visible inside a quiet paper margin.
    app_crop = (0, 80, 1080, 2330)
    paste_card(
        canvas,
        reader,
        (24, 22, 492, 1036),
        crop=app_crop,
        radius=22,
        shadow=True,
    )
    canvas.convert("RGB").save(output, "WEBP", quality=80, method=6, exact=True)


def build_collage(images: dict[str, Image.Image], output: Path) -> None:
    canvas = gradient_paper((1200, 900)).convert("RGBA")
    draw = ImageDraw.Draw(canvas)

    draw_brand_mark(draw, 64, 48, 58)
    draw.text((140, 45), "随心阅读", font=serif(42, bold=True), fill=INK)
    draw.text((142, 98), "Whimread", font=sans(19), fill=MUTED)
    draw.text(
        (64, 142),
        "读喜欢的 · 改不爽的 · 写自己的",
        font=sans(22),
        fill=MUTED,
    )
    draw.line((64, 194, 1136, 194), fill="#D8C8AE", width=1)

    app_crop = (0, 80, 1080, 2330)
    paste_card(
        canvas,
        images["bookshelf"],
        (70, 250, 270, 600),
        crop=app_crop,
        radius=24,
        rotation=3.0,
    )
    paste_card(
        canvas,
        images["reader"],
        (345, 218, 330, 735),
        crop=app_crop,
        radius=28,
        rotation=0.0,
    )
    paste_card(
        canvas,
        images["companion"],
        (745, 250, 285, 633),
        crop=(0, 900, 1080, 2330),
        radius=24,
        rotation=-3.0,
    )

    draw.text(
        (64, 842),
        "真实产品画面 · v3.4.0-preview.3",
        font=sans(16),
        fill=MUTED,
    )
    draw.text(
        (1136, 842),
        "Whimread",
        font=serif(18, bold=True),
        fill=AMBER_DEEP,
        anchor="ra",
    )

    rgb = canvas.convert("RGB")
    rgb.save(output, "PNG", optimize=True)
    if output.stat().st_size >= 700 * 1024:
        rgb.quantize(colors=256, method=Image.Quantize.MEDIANCUT).save(
            output,
            "PNG",
            optimize=True,
        )


def build_og_cover(images: dict[str, Image.Image], output: Path) -> None:
    canvas = gradient_paper((1200, 630)).convert("RGBA")
    draw = ImageDraw.Draw(canvas)

    draw_brand_mark(draw, 70, 62, 64)
    draw.text((154, 58), "随心阅读", font=serif(40, bold=True), fill=INK)
    draw.text((156, 112), "Whimread", font=sans(20), fill=MUTED)

    draw.line((70, 184, 132, 184), fill=AMBER, width=5)
    draw.text((70, 220), "把喜欢的故事，", font=serif(48, bold=True), fill=INK)
    draw.text((70, 286), "读成你想要的样子。", font=serif(48, bold=True), fill=INK)
    draw.text(
        (72, 382),
        "AI 原生小说阅读平台",
        font=sans(23),
        fill=MUTED,
    )
    draw.text(
        (72, 426),
        "读喜欢的 · 改不爽的 · 写自己的",
        font=sans(18),
        fill=AMBER_DEEP,
    )

    app_crop = (0, 80, 1080, 2330)
    paste_card(
        canvas,
        images["bookshelf"],
        (700, 142, 250, 556),
        crop=app_crop,
        radius=22,
        rotation=2.5,
    )
    paste_card(
        canvas,
        images["reader"],
        (930, 46, 222, 494),
        crop=app_crop,
        radius=22,
        rotation=-2.5,
    )

    draw.text(
        (70, 556),
        "真实产品画面 · v3.4.0-preview.3",
        font=sans(15),
        fill=MUTED,
    )

    rgb = canvas.convert("RGB")
    rgb.save(output, "PNG", optimize=True)
    if output.stat().st_size >= 300 * 1024:
        rgb.quantize(
            colors=256,
            method=Image.Quantize.MEDIANCUT,
            dither=Image.Dither.FLOYDSTEINBERG,
        ).save(output, "PNG", optimize=True)


def build_favicon(output: Path) -> None:
    scale = 4
    size = 192 * scale
    image = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    draw.rounded_rectangle(
        (0, 0, size - 1, size - 1),
        radius=round(size * 0.23),
        fill=AMBER,
    )
    draw.rounded_rectangle(
        (round(size * 0.055), round(size * 0.055), round(size * 0.945), round(size * 0.945)),
        radius=round(size * 0.19),
        outline="#E8C98F",
        width=round(size * 0.012),
    )
    glyph = "随"
    glyph_font = serif(round(size * 0.62), bold=True)
    bounds = draw.textbbox((0, 0), glyph, font=glyph_font)
    glyph_w = bounds[2] - bounds[0]
    glyph_h = bounds[3] - bounds[1]
    draw.text(
        (
            (size - glyph_w) / 2 - bounds[0],
            (size - glyph_h) / 2 - bounds[1] - size * 0.015,
        ),
        glyph,
        font=glyph_font,
        fill="#FFFDF8",
    )
    image.resize((192, 192), Image.Resampling.LANCZOS).save(
        output,
        "PNG",
        optimize=True,
    )


class SiteTextParser(html.parser.HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.characters: set[str] = set()

    def handle_data(self, data: str) -> None:
        self.characters.update(data)

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        for name, value in attrs:
            if value and name in {"content", "title", "placeholder", "aria-label", "alt"}:
                self.characters.update(value)


def collect_site_characters() -> str:
    characters: set[str] = set(BRAND_GLYPHS)
    characters.update(chr(code) for code in range(0x20, 0x7F))
    characters.update("，。！？；：、（）《》「」『』—…·×✓★⭐")
    for path in sorted(DOCS_SITE.glob("*.html")):
        parser = SiteTextParser()
        parser.feed(path.read_text(encoding="utf-8"))
        characters.update(parser.characters)
    return "".join(sorted(characters, key=ord))


def find_pyftsubset() -> str | None:
    return shutil.which("pyftsubset") or shutil.which("pyftsubset.exe")


def subset_fonts(output_dir: Path) -> None:
    executable = find_pyftsubset()
    if not executable:
        raise RuntimeError(
            "pyftsubset not found. Install fonttools[woff] and rerun; "
            "full 10MB source fonts will not be copied."
        )

    output_dir.mkdir(parents=True, exist_ok=True)
    characters = collect_site_characters()
    with tempfile.TemporaryDirectory(prefix="whimread-font-subset-") as temp:
        text_file = Path(temp) / "characters.txt"
        text_file.write_text(characters, encoding="utf-8")
        for source_name, output_name in (
            ("NotoSerifSC-Regular.ttf", "noto-serif-sc-subset.woff2"),
            ("NotoSansSC-Regular.ttf", "noto-sans-sc-subset.woff2"),
        ):
            source = SOURCE_FONT_DIR / source_name
            if not source.is_file():
                raise FileNotFoundError(source)
            subprocess.run(
                [
                    executable,
                    str(source),
                    f"--text-file={text_file}",
                    "--flavor=woff2",
                    f"--output-file={output_dir / output_name}",
                    "--layout-features=*",
                    "--no-hinting",
                    "--drop-tables+=DSIG",
                ],
                check=True,
            )


def main() -> None:
    args = parse_args()
    img_dir = args.output_dir / "img"
    font_dir = args.output_dir / "fonts"
    img_dir.mkdir(parents=True, exist_ok=True)

    images = load_captures(args.captures_dir)

    for output_name, (capture_key, size, crop) in WEBP_SPECS.items():
        if output_name == "hero-reader.webp":
            build_hero_reader(images[capture_key], img_dir / output_name)
            continue
        image = crop_or_fit(images[capture_key], size, crop)
        save_webp(img_dir / output_name, image)

    build_collage(images, img_dir / "readme-collage.png")
    build_og_cover(images, args.output_dir / "og-cover.png")
    build_favicon(args.output_dir / "favicon.png")

    if not args.skip_fonts:
        subset_fonts(font_dir)

    print("Built assets:")
    for path in sorted(args.output_dir.rglob("*")):
        if path.is_file() and path.name != "README.md":
            print(f"  {path.relative_to(args.output_dir)}  {path.stat().st_size} bytes")


if __name__ == "__main__":
    main()
