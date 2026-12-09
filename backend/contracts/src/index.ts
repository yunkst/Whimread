/**
 * Whimread API 契约(单一来源)
 *
 * 规则:
 *   - 所有跨端(后端校验 / 前端类型)的数据形状都在本包用 zod 定义,禁止在
 *     前端手抄 interface、禁止在后端散落手写校验。
 *   - 类型一律 `z.infer` 推导,不手写重复类型。
 *   - 错误响应统一 `{ code, message? }`(common/errors.js err());成功响应
 *     为裸数据(无包裹信封)。
 */
import { z } from 'zod';

// ============================================================
// 公共
// ============================================================

/** 统一错误体:HTTP 非 2xx 时的响应 body */
export const ErrorBodySchema = z.object({
  code: z.string(),
  message: z.string().optional(),
});
export type ErrorBody = z.infer<typeof ErrorBodySchema>;

/** 管理台已知的业务错误码(前端用于精确分支提示;未列出的走通用文案) */
export const AdminErrorCode = {
  VALIDATION_FAILED: 'VALIDATION_FAILED',
  CONCURRENT_MODIFY: 'CONCURRENT_MODIFY',
  MODEL_EXISTS: 'MODEL_EXISTS',
  BASELINE_UNDELETABLE: 'BASELINE_UNDELETABLE',
  NOT_FOUND: 'NOT_FOUND',
  DEVICE_NOT_FOUND: 'DEVICE_NOT_FOUND',
} as const;

// ============================================================
// 模型目录(/admin/api/models)
// ============================================================

/** 模型目录条目。ratio 为相对基准模型的消耗倍率(>0),基准模型恒为 1。 */
export const ModelRowSchema = z.object({
  id: z.string().min(1),
  display_name: z.string().min(1),
  short_name: z.string().nullable(),
  ratio: z.number().positive(),
  description: z.string().nullable(),
  enabled: z.boolean(),
  is_baseline: z.boolean(),
  updated_at: z.string(),
});
export type ModelRow = z.infer<typeof ModelRowSchema>;

export const ModelListResponseSchema = z.object({
  models: z.array(ModelRowSchema),
});
export type ModelListResponse = z.infer<typeof ModelListResponseSchema>;

/** POST /models 请求体(服务端接受形状:display_name 缺省时回退 id) */
export const ModelCreateRequestSchema = z.object({
  id: z.string().trim().min(1),
  display_name: z.string().optional(),
  short_name: z.string().nullable().optional(),
  ratio: z.number().positive(),
  description: z.string().nullable().optional(),
  enabled: z.boolean().optional(),
  is_baseline: z.boolean().optional(),
});
export type ModelCreateRequest = z.infer<typeof ModelCreateRequestSchema>;

/** PUT /models/:id 请求体(部分更新;id 不可改) */
export const ModelUpdateRequestSchema = z.object({
  display_name: z.string().optional(),
  short_name: z.string().nullable().optional(),
  ratio: z.number().positive().optional(),
  description: z.string().nullable().optional(),
  enabled: z.boolean().optional(),
  is_baseline: z.boolean().optional(),
});
export type ModelUpdateRequest = z.infer<typeof ModelUpdateRequestSchema>;

/** POST /models/import —— 与旧 LLM_MODELS_CONFIG env JSON 同格式 */
export const ModelImportRequestSchema = z.object({
  mode: z.enum(['merge', 'replace']).optional(),
  config: z.object({
    baseline: z.string().trim().optional(),
    models: z.array(z.object({
      id: z.string().trim().min(1),
      display_name: z.string().trim().optional(),
      short_name: z.string().trim().optional(),
      ratio: z.number().positive(),
      description: z.string().optional(),
      enabled: z.boolean().optional(),
    })).min(1),
  }),
});
export type ModelImportRequest = z.infer<typeof ModelImportRequestSchema>;

export const ModelImportResponseSchema = z.object({
  ok: z.literal(true),
  mode: z.enum(['merge', 'replace']),
  count: z.number().int(),
  baseline: z.string(),
});
export type ModelImportResponse = z.infer<typeof ModelImportResponseSchema>;

// ============================================================
// 设备管理(/admin/api/devices)
// ============================================================

export const DeviceRowSchema = z.object({
  android_id: z.string(),
  quota_balance: z.number(),
  total_consumed: z.number().nullable(),
  status: z.enum(['active', 'banned']),
  attestation_verified: z.boolean(),
  last_seen_at: z.string().nullable(),
  created_at: z.string(),
  updated_at: z.string(),
});
export type DeviceRow = z.infer<typeof DeviceRowSchema>;

export const DeviceListResponseSchema = z.object({
  items: z.array(DeviceRowSchema),
  total: z.number().int(),
});
export type DeviceListResponse = z.infer<typeof DeviceListResponseSchema>;

export const QuotaChangeRowSchema = z.object({
  id: z.number(),
  change_amount: z.number(),
  reason: z.string(),
  balance_after: z.number(),
  metadata: z.record(z.unknown()).nullable(),
  created_at: z.string(),
});
export type QuotaChangeRow = z.infer<typeof QuotaChangeRowSchema>;

export const DeviceDetailResponseSchema = z.object({
  device: DeviceRowSchema,
  quota_changes: z.array(QuotaChangeRowSchema),
  active_jwts: z.number().int(),
});
export type DeviceDetailResponse = z.infer<typeof DeviceDetailResponseSchema>;

/** POST /devices/:id/quota 请求体 */
export const DeviceQuotaRequestSchema = z.object({
  action: z.enum(['grant', 'reset']),
  amount: z.number().int().positive().max(1_000_000).optional(),
  note: z.string().max(200).optional(),
  expected_updated_at: z.string().min(1),
});
export type DeviceQuotaRequest = z.infer<typeof DeviceQuotaRequestSchema>;

/** POST /devices/:id/status 请求体 */
export const DeviceStatusRequestSchema = z.object({
  status: z.enum(['banned', 'active']),
  note: z.string().trim().min(1).max(200),
  expected_updated_at: z.string().min(1),
});
export type DeviceStatusRequest = z.infer<typeof DeviceStatusRequestSchema>;

/** POST /devices/:id/revoke-tokens 请求体 */
export const DeviceRevokeRequestSchema = z.object({
  note: z.string().trim().min(1).max(200),
});
export type DeviceRevokeRequest = z.infer<typeof DeviceRevokeRequestSchema>;

// ============================================================
// 反馈工单(/admin/api/feedback)
// ============================================================

/** 反馈工单状态(与 feedback_reports.status CHECK 约束一致) */
export const FeedbackStatus = z.enum(['open', 'triaged', 'closed']);
export type FeedbackStatus = z.infer<typeof FeedbackStatus>;

/** POST /feedback/:id/status 请求体 */
export const FeedbackStatusUpdateRequestSchema = z.object({
  status: FeedbackStatus,
});
export type FeedbackStatusUpdateRequest = z.infer<typeof FeedbackStatusUpdateRequestSchema>;

export const FeedbackStatusUpdateResponseSchema = z.object({
  ok: z.literal(true),
  id: z.number().int(),
  status: FeedbackStatus,
});
export type FeedbackStatusUpdateResponse = z.infer<typeof FeedbackStatusUpdateResponseSchema>;

// ============================================================
// 脚本仓库(/api/v1/scripts + /api/admin/scripts)
// ============================================================

/** 脚本审核状态(与 script_repo.status CHECK 约束一致) */
export const ScriptStatus = z.enum([
  'pending_review',
  'approved',
  'rejected',
  'disabled',
]);
export type ScriptStatus = z.infer<typeof ScriptStatus>;

/** 云端脚本摘要(search / admin list 返回,不含 JS 载荷) */
export const ScriptSummarySchema = z.object({
  remote_id: z.string().min(1),
  domain: z.string().min(1),
  display_name: z.string(),
  version: z.number().int(),
  sha256: z.string().length(64),
  sample_url: z.string(),
  has_bookshelf_js: z.boolean(),
  approved_at: z.string().nullable(),
  download_count: z.number().int(),
  author_display_id: z.string(),
});
export type ScriptSummary = z.infer<typeof ScriptSummarySchema>;

/** 云端脚本完整载荷(GET /api/v1/scripts/:id 下载用) */
export const ScriptPayloadSchema = ScriptSummarySchema.extend({
  chapter_list_js: z.string(),
  chapter_content_js: z.string(),
  bookshelf_js: z.string(),
  chapter_list_ocr: z.boolean(),
  chapter_content_ocr: z.boolean(),
  preferred_mode: z.number().int(),
  url_pattern: z.string(),
});
export type ScriptPayload = z.infer<typeof ScriptPayloadSchema>;

/** POST /api/v1/scripts(设备共享提交)请求体 */
export const ScriptShareRequestSchema = z.object({
  domain: z.string().min(1).max(255),
  display_name: z.string().max(255).default(''),
  chapter_list_js: z.string().max(200_000),
  chapter_content_js: z.string().max(200_000),
  bookshelf_js: z.string().max(200_000).default(''),
  sample_url: z.string().max(2048).default(''),
  url_pattern: z.string().max(512).default(''),
  chapter_list_ocr: z.boolean().default(false),
  chapter_content_ocr: z.boolean().default(false),
  preferred_mode: z.number().int().min(0).max(2).default(0),
  /** 客户端对载荷计算的 SHA-256(小写 hex);服务端复核一致才接受 */
  sha256: z.string().length(64),
});
export type ScriptShareRequest = z.infer<typeof ScriptShareRequestSchema>;

/** POST /api/v1/scripts 响应体 */
export const ScriptShareResponseSchema = z.object({
  remote_id: z.string().min(1),
  version: z.number().int(),
  /** true = 同 author+domain+sha256 已存在,复用旧提交(防刷) */
  deduplicated: z.boolean(),
});
export type ScriptShareResponse = z.infer<typeof ScriptShareResponseSchema>;

/** POST /api/v1/scripts/updates 请求体(批量检查更新) */
export const ScriptUpdatesRequestSchema = z.object({
  items: z
    .array(
      z.object({
        remote_id: z.string().min(1),
        version: z.number().int(),
      }),
    )
    .max(100),
});
export type ScriptUpdatesRequest = z.infer<typeof ScriptUpdatesRequestSchema>;

/** POST /api/v1/scripts/updates 响应体:仅返回云端版本更高的条目 */
export const ScriptUpdatesResponseSchema = z.object({
  updates: z.array(
    z.object({
      remote_id: z.string().min(1),
      latest_version: z.number().int(),
      sha256: z.string().length(64),
    }),
  ),
});
export type ScriptUpdatesResponse = z.infer<typeof ScriptUpdatesResponseSchema>;

/** GET /api/admin/scripts?status= 响应体(管理台列表,含 JS 预览) */
export const AdminScriptRowSchema = ScriptSummarySchema.extend({
  status: ScriptStatus,
  chapter_list_js: z.string(),
  chapter_content_js: z.string(),
  bookshelf_js: z.string(),
  chapter_list_ocr: z.boolean(),
  chapter_content_ocr: z.boolean(),
  preferred_mode: z.number().int(),
  url_pattern: z.string(),
  rejection_reason: z.string().nullable(),
  created_at: z.string(),
  reviewer_id: z.string().nullable(),
  author_device_id: z.string(),
});
export type AdminScriptRow = z.infer<typeof AdminScriptRowSchema>;

/** POST /api/admin/scripts/:id/review 请求体(通过 / 拒绝) */
export const ScriptReviewRequestSchema = z.object({
  action: z.enum(['approve', 'reject', 'disable']),
  rejection_reason: z.string().max(512).optional(),
});
export type ScriptReviewRequest = z.infer<typeof ScriptReviewRequestSchema>;
