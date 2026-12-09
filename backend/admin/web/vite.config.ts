import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

// base '/admin/':子路径静态托管部署(规格 §10);
// HashRouter:深链无需服务端 404 回退(规格 §10);
// VITE_API_BASE:构建期注入 API 前缀。生产由 deploy-admin.sh 注入 /admin/api;
// 本地开发必须设为完整地址(如 VITE_API_BASE=https://<dev 网关域名>/admin/api npm run dev),
// 否则 fetch 会打到页面 origin 根而 404。
export default defineConfig({
  plugins: [react()],
  base: '/admin/',
  build: { outDir: 'dist', sourcemap: false },
});
