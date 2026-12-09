/**
 * Feedback.tsx 组件测试(反馈工单管理页)
 *
 * api() 模块整体 mock——契约形状由 @whimread/contracts 保证,这里只测页面交互:
 *   - 列表渲染(状态 Tag 文案)
 *   - 点行打开详情抽屉
 *   - 抽屉内切换处理状态 → POST /feedback/:id/status,body = { status }
 *   - 切换成功后重新拉列表(筛选项仍指向旧状态时行会消失,属预期)
 */
import { describe, expect, it, vi, beforeEach } from 'vitest';
import { render, screen, waitFor, fireEvent, within } from '@testing-library/react';
import Feedback from './Feedback';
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

const ROW = {
  id: 7, device_id: 'a1b2c3d4e5f60718', kind: 'user_report', category: 'bug',
  title: '打开就闪退', app_version: '3.0.0+12', log_count: 3, status: 'open',
  created_at: '2026-09-12T00:00:00Z',
};
const DETAIL = {
  report: { ...ROW, description: '一点开就崩', steps: null, contact: null,
            device_model: 'Pixel 8', platform: 'android' },
  logs: [],
};

beforeEach(() => {
  mockedApi.mockReset();
  mockedApi.mockImplementation(async (path: string, init?: RequestInit) => {
    if (path.startsWith('/feedback?')) return { items: [ROW], total: 1 } as never;
    if (path === '/feedback/7') return DETAIL as never;
    if (path === '/feedback/7/status' && init?.method === 'POST') {
      return { ok: true, id: 7, status: JSON.parse(String(init.body)).status } as never;
    }
    throw new Error(`unexpected api call: ${path}`);
  });
});

describe('Feedback 页面', () => {
  it('渲染列表:标题/状态文案,点行打开详情抽屉', async () => {
    render(<Feedback />);
    await waitFor(() => expect(screen.getByText('打开就闪退')).toBeInTheDocument());
    // 「待处理」同时在顶部筛选 Segmented 出现;这里限定到行内状态 Tag
    const row = screen.getByText('打开就闪退').closest('tr')!;
    expect(within(row).getByText('待处理')).toBeInTheDocument();

    fireEvent.click(screen.getByText('打开就闪退'));
    await waitFor(() => expect(mockedApi).toHaveBeenCalledWith('/feedback/7'));
    const drawer = document.querySelector('.ant-drawer')!;
    expect(within(drawer as HTMLElement).getByText('一点开就崩')).toBeInTheDocument();
  });

  it('抽屉内把状态切到已关闭 → POST /feedback/7/status,并重拉列表', async () => {
    render(<Feedback />);
    await waitFor(() => expect(screen.getByText('打开就闪退')).toBeInTheDocument());
    fireEvent.click(screen.getByText('打开就闪退'));
    await waitFor(() => expect(document.querySelector('.ant-drawer-content')).not.toBeNull());

    const drawer = document.querySelector('.ant-drawer-content') as HTMLElement;
    fireEvent.click(within(drawer).getByRole('radio', { name: '已关闭' }));

    await waitFor(() =>
      expect(mockedApi).toHaveBeenCalledWith('/feedback/7/status', {
        method: 'POST',
        body: JSON.stringify({ status: 'closed' }),
      }),
    );
    // changeStatus 成功后 load() 重拉列表
    await waitFor(() =>
      expect(mockedApi).toHaveBeenCalledWith('/feedback?page=1&page_size=20&status=open'),
    );
  });

  it('状态切换失败 → 错误提示,不再误报成功', async () => {
    mockedApi.mockImplementation(async (path: string, init?: RequestInit) => {
      if (path.startsWith('/feedback?')) return { items: [ROW], total: 1 } as never;
      if (path === '/feedback/7') return DETAIL as never;
      if (path === '/feedback/7/status') {
        const e = new Error('数据已被修改,请刷新后重试') as Error & { code: string; status: number };
        e.code = 'CONCURRENT_MODIFY';
        e.status = 409;
        throw e;
      }
      throw new Error(`unexpected api call: ${path}`);
    });
    render(<Feedback />);
    await waitFor(() => expect(screen.getByText('打开就闪退')).toBeInTheDocument());
    fireEvent.click(screen.getByText('打开就闪退'));
    await waitFor(() => expect(document.querySelector('.ant-drawer-content')).not.toBeNull());

    const drawer = document.querySelector('.ant-drawer-content') as HTMLElement;
    fireEvent.click(within(drawer).getByRole('radio', { name: '已关闭' }));

    await waitFor(() => expect(screen.getByText(/数据已被修改/)).toBeInTheDocument());
  });
});
