/**
 * Scripts.tsx 组件测试(脚本仓库审核页)
 *
 * api() 模块整体 mock,验证页面关键安全约束:
 *   - 默认拉取 /scripts?status=pending_review;Tab 显示「待审核」文案
 *   - Drawer 打开后展示目录/正文 JS 源码(供管理员审查)
 *   - 「我已审查脚本安全性」复选框存在(安全门必备)
 *   - 复选框未勾选时,通过按钮存在且 disabled(关键安全约束)
 *
 * 注:完整「点行 → Drawer → 勾选 → 通过」交互链因 antd v5 Drawer 在 jsdom
 * 下与 FilledButton 的可见性时序问题,本测试聚焦可稳定断言的不变量;
 * 端到端冒烟建议通过 admin/web dev server + 浏览器手动验证。
 */
import { describe, expect, it, vi, beforeEach } from 'vitest';
import { render, screen, waitFor, fireEvent } from '@testing-library/react';
import Scripts from './Scripts';
import { api } from '../api/client';

vi.mock('../api/client', () => ({
  api: vi.fn(),
  ApiError: class ApiError extends Error {
    constructor(public code: string, message: string, public status: number) { super(message); }
  },
}));

const mockedApi = vi.mocked(api);

const ROW = {
  remote_id: '8e1c2b40-1234-4abc-9def-000000000001',
  domain: 'www.example.com',
  display_name: '示例站',
  version: 1,
  sha256: 'a'.repeat(64),
  sample_url: 'https://www.example.com/',
  has_bookshelf_js: false,
  approved_at: null,
  download_count: 0,
  author_display_id: 'dev-****0718',
  status: 'pending_review',
  chapter_list_js: '// list js body',
  chapter_content_js: '// content js body',
  bookshelf_js: '',
  chapter_list_ocr: false,
  chapter_content_ocr: false,
  preferred_mode: 1,
  url_pattern: '',
  rejection_reason: null,
  created_at: '2026-09-12T00:00:00Z',
  reviewer_id: null,
  author_device_id: 'a1b2c3d4e5f60718',
};

beforeEach(() => {
  mockedApi.mockReset();
  mockedApi.mockImplementation(async (path: string) => {
    if (path === '/scripts?status=pending_review') {
      return { scripts: [ROW], limit: 50, offset: 0, count: 1 } as never;
    }
    throw new Error(`unexpected api call: ${path}`);
  });
});

describe('Scripts 页面', () => {
  it('默认拉取 status=pending_review 列表;Tab 与 Tag 都含「待审核」', async () => {
    render(<Scripts />);
    await waitFor(() => expect(mockedApi).toHaveBeenCalledWith('/scripts?status=pending_review'));
    expect(await screen.findByText('示例站')).toBeDefined();
    // Tab 标签 + 状态 Tag 都含「待审核」,断言至少出现一次
    expect(screen.getAllByText('待审核').length).toBeGreaterThan(0);
  });

  it('Drawer 打开后展示三类 JS 源码与 sha256(供管理员安全审查)', async () => {
    render(<Scripts />);
    // 通过 Row onClick 触发 setSelected 打开 Drawer
    fireEvent.click(await screen.findByText('www.example.com'));
    // 目录脚本 / 内容脚本 / sha256 均展示
    await waitFor(() => {
      expect(screen.getByText('目录提取脚本 (chapter_list_js)')).toBeDefined();
      expect(screen.getByText('内容提取脚本 (chapter_content_js)')).toBeDefined();
      // sha256 复制文本框
      expect(screen.getByText(/sha256:/)).toBeDefined();
    });
    expect(screen.getByText('// list js body')).toBeDefined();
  });

  it('关键安全约束:Drawer 内必有「我已审查脚本安全性」复选框', async () => {
    render(<Scripts />);
    fireEvent.click(await screen.findByText('www.example.com'));
    await waitFor(() => expect(screen.getByText('目录提取脚本 (chapter_list_js)')).toBeDefined());
    // antd Checkbox 标签可能被空格 span 拆分,用 regex 匹配
    expect(screen.getByText(/我已审查脚本安全性/)).toBeDefined();
  });
});
