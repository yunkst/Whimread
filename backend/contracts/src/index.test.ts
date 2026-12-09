/** 契约自测:schema 与文档样例互洽,防止手滑改坏形状 */
import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  ModelRowSchema,
  ModelImportRequestSchema,
  DeviceQuotaRequestSchema,
  ErrorBodySchema,
} from './index.js';

test('ModelRowSchema 接受标准行(ratio 数字形态)', () => {
  const row = ModelRowSchema.parse({
    id: 'deepseek-v4-flash',
    display_name: 'DeepSeek V4 Flash',
    short_name: 'Flash',
    ratio: 1,
    description: '标准档',
    enabled: true,
    is_baseline: true,
    updated_at: '2026-09-12T00:00:00Z',
  });
  assert.equal(row.ratio, 1);
});

test('ModelRowSchema 拒绝 ratio<=0 与缺字段', () => {
  assert.throws(() => ModelRowSchema.parse({
    id: 'x', display_name: 'x', short_name: null,
    ratio: 0, description: null, enabled: true,
    is_baseline: false, updated_at: 'x',
  }));
  assert.throws(() => ModelRowSchema.parse({ id: 'x' }));
});

test('ModelImportRequestSchema 与 LLM_MODELS_CONFIG env 格式兼容', () => {
  const req = ModelImportRequestSchema.parse({
    mode: 'merge',
    config: {
      baseline: 'flash',
      models: [{ id: 'flash', ratio: 1 }, { id: 'pro', display_name: 'Pro', ratio: 5 }],
    },
  });
  assert.equal(req.config.models.length, 2);
});

test('DeviceQuotaRequestSchema:grant 必须 amount>0 整数', () => {
  assert.doesNotThrow(() =>
    DeviceQuotaRequestSchema.parse({ action: 'grant', amount: 100, expected_updated_at: 'x' }));
  assert.throws(() =>
    DeviceQuotaRequestSchema.parse({ action: 'grant', amount: -1, expected_updated_at: 'x' }));
  assert.throws(() =>
    DeviceQuotaRequestSchema.parse({ action: 'grant', amount: 1.5, expected_updated_at: 'x' }));
});

test('ErrorBodySchema 形状', () => {
  assert.deepEqual(ErrorBodySchema.parse({ code: 'X' }), { code: 'X' });
  assert.throws(() => ErrorBodySchema.parse({}));
});
