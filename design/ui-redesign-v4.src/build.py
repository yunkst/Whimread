"""Rebuild design/ui-redesign-v4.html from the parts in this folder.

    python build.py

The v3.3.0 "现状" screenshots are embedded as WebP data URIs so the design file stays self-contained.
They were captured once from the Android emulator; when that capture folder no longer exists, the images
already embedded in the previous build are reused, so the document can still be rebuilt from source alone.
"""
import base64, io, json, os, re, subprocess, sys

try:
    from PIL import Image
except ImportError:  # only needed to (re)encode screenshots
    Image = None

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(os.path.dirname(HERE), 'ui-redesign-v4.html')
SHOTS = os.path.join(os.environ.get('LOCALAPPDATA', os.path.expanduser('~')), 'Temp', 'uishots')  # optional
# name -> (file, embed width px)
MANIFEST = {
    'shelf-book': ('40-shelf.png', 450), 'shelf-empty': ('01-launch.png', 320),
    'reader': ('42-reader.png', 450), 'reader-immersive': ('45-reader-immersive.png', 450),
    'reader-settings': ('44-reader-settings.png', 450), 'reader-menu': ('43-reader-menu.png', 320),
    'annotation': ('46-annotation.png', 450), 'chapter-list': ('41-chapters.png', 450),
    'chapter-menu': ('22-chapter-menu.png', 320), 'chat-writing': ('gen2/18.png', 450),
    'chat-json': ('35.png', 450), 'chat-empty': ('10-chat.png', 450), 'chat-toolcard': ('12-chat-typed.png', 320),
    'chat-reader': ('47.png', 450), 'browser': ('08-browser-menu.png', 450),
    'textgame': ('04-browser.png', 450), 'settings': ('05-settings.png', 450),
}
PARTS = ['00-head.html', '20-css-app.css', '25-css-add.css', '30-doc1.html', '35-doc2.html', '50-screens.html', '95-tail.html']
SCRIPTS = ['60-data.js', '70-core.js', '80-reader.js', '90-doc.js']


def rd(n): return io.open(os.path.join(HERE, n), encoding='utf-8').read()


def syntax_ok(js):
    """Fail the build on a broken script: one bad quote silently disables a whole feature layer."""
    r = subprocess.run(['node', '--check', os.path.join(HERE, js)], capture_output=True, text=True, encoding='utf-8', errors='replace')
    if r.returncode != 0:
        sys.exit('JS syntax error in %s:\n%s' % (js, r.stderr))


def data_uri(name):
    f, w = MANIFEST[name]
    im = Image.open(os.path.join(SHOTS, f)).convert('RGB')
    im = im.resize((w, round(im.height * w / im.width)), Image.LANCZOS)
    buf = io.BytesIO(); im.save(buf, 'WEBP', quality=70, method=6)
    return 'data:image/webp;base64,' + base64.b64encode(buf.getvalue()).decode('ascii'), buf.tell()


def images_from_capture():
    if Image is None or not all(os.path.exists(os.path.join(SHOTS, f)) for f, _ in MANIFEST.values()):
        return None
    imgs, total = {}, 0
    for k in MANIFEST:
        imgs[k], n = data_uri(k); total += n
    print('images: %d from %s, %.0f KB raw' % (len(imgs), SHOTS, total / 1024))
    return imgs


def images_from_previous_build():
    if not os.path.exists(OUT):
        return None
    m = re.search(r'WR\.IMG = (\{.*?\});</script>', io.open(OUT, encoding='utf-8').read(), re.S)
    if not m:
        return None
    imgs = json.loads(m.group(1))
    print('images: %d reused from the previous build (capture folder not available)' % len(imgs))
    return imgs


def main():
    imgs = images_from_capture() or images_from_previous_build()
    if not imgs:
        sys.exit('no screenshots available: capture folder %s is missing and %s has no embedded images' % (SHOTS, OUT))
    missing = [k for k in MANIFEST if k not in imgs]
    if missing:
        sys.exit('missing screenshots: %s' % missing)
    html = ''.join(rd(p) for p in PARTS)
    html = re.sub(r'src="\{\{IMG:([a-z-]+)\}\}"', r'data-img="\1"', html)
    html = html.replace('{{IMGJS}}', json.dumps(imgs, ensure_ascii=False))
    for js in SCRIPTS:
        syntax_ok(js)
        token = '{{JS:%s}}' % js
        assert token in html, token
        html = html.replace(token, rd(js).replace('</script>', '<\\/script>'))
    assert '{{' not in html, re.findall(r'\{\{[^}]*\}\}', html)[:5]
    io.open(OUT, 'w', encoding='utf-8', newline='\n').write(html)
    print('written:', OUT, '%.0f KB' % (os.path.getsize(OUT) / 1024))


if __name__ == '__main__':
    main()
