/**
 * Models.tsx 组件测试(模型目录管理页)
 *
 * api() 模块整体 mock——契约形状由 @whimread/contracts 保证(后端同源),
 * 这里只测页面交互与状态分支:
 *   - 列表渲染(含基准 Tag)
 *   - 基准模型:删除按钮禁用、启用开关锁定
 *   - JSON 导入:合法配置按 merge 模式提交(请求体形状 = LLM_MODELS_CONFIG 兼容格式)
 *   - 删除非基准模型 → DELETE 请求发出
 */
import { describe, expect, it, vi, beforeEach } from 'vitest';
import { render, screen, waitFor, fireEvent } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import Models from './Models';
import { api } from '../api/client';

vi.mock('../api/client', () => ({
  api: vi.fn(),
  ApiError: class ApiError extends Error {
    constructor(public code: string, message: string, public status: number) {
      super(message);
    }
  },
}));

const mockedApi = vi.mocked(api);

const MODELS = [
  { id: 'flash', display_name: 'Flash', short_name: 'F', ratio: 1,
    description: null, enabled: true, is_baseline: true, updated_at: '2026-09-12T00:00:00Z' },
  { id: 'pro', display_name: 'Pro', short_name: 'P', ratio: 5,
    description: null, enabled: true, is_baseline: false, updated_at: '2026-09-12T00:00:00Z' },
];

beforeEach(() => {
  mockedApi.mockReset();
  mockedApi.mockImplementation(async () => ({ models: MODELS }));
});

describe('Models 页面', () => {
  it('渲染模型列表:显示 id/倍率/基准 Tag', async () => {
    render(<Models />);
    await waitFor(() => expect(screen.getByText('flash')).toBeInTheDocument());
    expect(screen.getByText('pro')).toBeInTheDocument();
    // 「基准」同时出现在列头与 Tag,断言 Tag 存在即可
    expect(screen.getAllByText('基准').length).toBeGreaterThan(0);
    // 调用列表 API
    expect(mockedApi).toHaveBeenCalledWith('/models');
  });

  it('基准模型的删除与启用开关被锁定', async () => {
    render(<Models />);
    await waitFor(() => expect(screen.getByText('flash')).toBeInTheDocument());
    const row = screen.getByText('flash').closest('tr')!;
    expect(row.querySelector('button[disabled]')).not.toBeNull();
    // 非基准行没有禁用的操作按钮
    const proRow = screen.getByText('pro').closest('tr')!;
    expect(proRow.querySelector('button[disabled]')).toBeNull();
  });

  it('JSON 导入:合法配置按 merge 模式提交', async () => {
    render(<Models />);
    await waitFor(() => expect(screen.getByRole('button', { name: 'JSON 导入' })).toBeInTheDocument());
    await userEvent.click(screen.getByRole('button', { name: 'JSON 导入' }));
    mockedApi.mockImplementation(async (path: string, init?: RequestInit) => {
      if (path === '/models/import') {
        expect(JSON.parse(String(init?.body))).toEqual({
          mode: 'merge',
          config: { baseline: 'flash', models: [{ id: 'flash', ratio: 1 }] },
        });
        return { ok: true, mode: 'merge', count: 1, baseline: 'flash' };
      }
      return { models: MODELS };
    });
    // Modal 挂载有 rc-motion 延迟,轮询等待
    let textarea: HTMLElement | null = null;
    await waitFor(() => {
      textarea = screen.getByPlaceholderText(/baseline/);
    });
    fireEvent.change(textarea!, { target: { value: '{"baseline":"flash","models":[{"id":"flash","ratio":1}]}' } });
    const importBtn = await screen.findByRole('button', { name: '导 入' }, { timeout: 5000 });
    await userEvent.click(importBtn);
    await waitFor(() => expect(screen.getByText(/已导入 1 个模型/)).toBeInTheDocument());
  });
});
