const { test, expect } = require('@playwright/test');
const AxeBuilder = require('@axe-core/playwright').default;

const primaryDownload =
  'https://github.com/yunkst/Whimread/releases/latest/download/app-arm64-v8a-release.apk';

test('首页主行动直接下载稳定版 Android APK', async ({ page }) => {
  await page.goto('/');
  const cta = page.locator('main a[data-testid="primary-download"]').first();
  await expect(cta).toBeVisible();
  await expect(cta).toHaveAttribute('href', primaryDownload);
  await expect(page.getByRole('heading', { level: 1 })).toHaveCount(1);
  await expect(page.locator('main')).toHaveCount(1);
});

test('页面无控制台错误、本地请求失败或外部字体请求', async ({ page }) => {
  const errors = [];
  const failed = [];
  const externalFonts = [];
  page.on('console', (message) => {
    if (message.type() === 'error') errors.push(message.text());
  });
  page.on('requestfailed', (request) => failed.push(request.url()));
  page.on('request', (request) => {
    if (/fonts\.(googleapis|gstatic)\.com/.test(request.url())) {
      externalFonts.push(request.url());
    }
  });

  await page.goto('/');
  await page.evaluate(async () => {
    for (let y = 0; y < document.body.scrollHeight; y += window.innerHeight) {
      window.scrollTo(0, y);
      await new Promise((resolve) => setTimeout(resolve, 30));
    }
  });
  await page.waitForLoadState('networkidle');

  expect(errors).toEqual([]);
  expect(failed).toEqual([]);
  expect(externalFonts).toEqual([]);
});

test('首页通过自动无障碍检查', async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' });
  await page.goto('/');
  const results = await new AxeBuilder({ page })
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'])
    .analyze();
  const violations = results.violations.map((violation) => ({
    id: violation.id,
    impact: violation.impact,
    nodes: violation.nodes.map((node) => node.target.join(' ')),
  }));
  expect(violations).toEqual([]);
});

test('场景 Tab 支持键盘方向键与 aria 状态', async ({ page }) => {
  await page.goto('/');
  const tabs = page.getByRole('tab');
  await expect(tabs).toHaveCount(4);
  const first = tabs.nth(0);
  const second = tabs.nth(1);
  await first.focus();
  await page.keyboard.press('ArrowRight');
  await expect(second).toBeFocused();
  await expect(second).toHaveAttribute('aria-selected', 'true');
  await expect(first).toHaveAttribute('aria-selected', 'false');
  const panelId = await second.getAttribute('aria-controls');
  await expect(page.locator(`#${panelId}`)).toBeVisible();
});

test('多尺寸窄屏与 200% 文字缩放不产生横向溢出', async ({ page }) => {
  await page.setViewportSize({ width: 320, height: 800 });
  await page.goto('/');
  await page.evaluate(() => {
    document.documentElement.style.fontSize = '200%';
  });
  for (const width of [320, 390, 768, 1024, 1440]) {
    await page.setViewportSize({ width, height: 900 });
    const overflow = await page.evaluate(
      () => document.documentElement.scrollWidth - window.innerWidth,
    );
    expect(overflow <= 1, `horizontal overflow at ${width}px: ${overflow}px`).toBe(true);
  }
});

test('减少动态效果模式下不运行持续 CSS 动画', async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' });
  await page.goto('/');
  const running = await page.evaluate(() =>
    [...document.querySelectorAll('*')].filter((element) => {
      const style = getComputedStyle(element);
      const duration = style.animationDuration
        .split(',')
        .reduce((max, value) => Math.max(max, parseFloat(value) || 0), 0);
      return style.animationName !== 'none' && duration > 0.01;
    }).length,
  );
  expect(running).toBe(0);
});

test('夜读章节具备独立暗色视觉与真实阅读画面', async ({ page }) => {
  await page.goto('/');
  const night = page.locator('#night');
  await expect(night).toBeVisible();
  await night.scrollIntoViewIfNeeded();
  const background = await night.evaluate(
    (element) => getComputedStyle(element).backgroundColor,
  );
  const channels = background.match(/\d+/g).map(Number);
  expect(channels.slice(0, 3).reduce((sum, value) => sum + value, 0)).toBeLessThan(
    240,
  );
  await expect(night.locator('img')).toHaveCount(1);
});

test('所有产品图片可加载且具有替代文本', async ({ page }) => {
  await page.goto('/');
  const images = page.locator('main img:visible');
  const count = await images.count();
  expect(count >= 4).toBe(true);
  for (let index = 0; index < count; index += 1) {
    const image = images.nth(index);
    await image.scrollIntoViewIfNeeded();
    await expect(image).toHaveAttribute('alt', /.+/);
    await expect
      .poll(() => image.evaluate((node) => node.complete && node.naturalWidth > 0))
      .toBe(true);
  }
});

test('移动菜单可展开、关闭并同步 aria-expanded', async ({ page }, testInfo) => {
  test.skip(testInfo.project.name !== 'mobile', 'mobile-only navigation');
  await page.goto('/');
  const toggle = page.locator('#menuToggle');
  const menu = page.locator('#navMenu');
  await expect(toggle).toBeVisible();
  await expect(toggle).toHaveAttribute('aria-expanded', 'false');
  await toggle.click();
  await expect(toggle).toHaveAttribute('aria-expanded', 'true');
  await expect(menu).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(toggle).toHaveAttribute('aria-expanded', 'false');
  await expect(menu).toBeHidden();
});
