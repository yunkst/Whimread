# 管理台前端容器(Node 20 构建 vite dist → nginx 静态服务)
# 与后端容器同款约束:构建上下文必须是仓库根(admin/web 依赖 contracts workspace 包)
# K8s 部署:服务 /admin/ 子路径,API 由网关直接路由到后端(镜像内不做反代)
FROM node:20-alpine AS build

WORKDIR /repo

COPY package.json package-lock.json* ./
COPY contracts/package.json contracts/
COPY admin/web/package.json admin/web/
RUN npm install --no-audit --no-fund

COPY contracts/ contracts/
COPY admin/web/ admin/web/

# VITE_API_BASE:构建期注入 API 前缀,默认同源 /admin/api
ARG VITE_API_BASE=/admin/api
ENV VITE_API_BASE=$VITE_API_BASE

# contracts 的 types 指向 dist/,必须先编译契约包,tsc 才能解析 @whimread/contracts
RUN npm run build -w contracts \
 && npm run build -w admin/web

# ---------- runtime ----------
FROM nginx:alpine

RUN rm /etc/nginx/conf.d/default.conf
COPY admin/web/nginx.conf /etc/nginx/conf.d/app.conf
COPY --from=build /repo/admin/web/dist /usr/share/nginx/html/admin

EXPOSE 80

CMD ["nginx", "-g", "daemon off;"]
