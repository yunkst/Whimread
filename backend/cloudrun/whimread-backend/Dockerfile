# Whimread 后端容器(Node 20,与云函数 Nodejs20.19 运行时对齐)
# 多阶段:构建期 TS 编译(npm workspaces 解析 @whimread/contracts),运行期零 TS 依赖
FROM node:20-alpine AS build

WORKDIR /repo

COPY package.json package-lock.json* ./
COPY contracts/package.json contracts/
COPY cloudrun/whimread-backend/package.json cloudrun/whimread-backend/
RUN npm install --no-audit --no-fund

COPY contracts/ contracts/
COPY cloudrun/whimread-backend/ cloudrun/whimread-backend/

RUN npm run build -w contracts \
 && npm run build -w cloudrun/whimread-backend

# ---------- runtime ----------
FROM node:20-alpine

WORKDIR /repo

# 生产依赖树(workspace 解析:node_modules/@whimread/contracts → contracts/)
COPY package.json package-lock.json* ./
COPY contracts/package.json contracts/
COPY cloudrun/whimread-backend/package.json cloudrun/whimread-backend/
RUN npm install --omit=dev --no-audit --no-fund

# 编译产物并入
COPY --from=build /repo/contracts/dist contracts/dist
COPY --from=build /repo/cloudrun/whimread-backend/dist cloudrun/whimread-backend/dist

WORKDIR /repo/cloudrun/whimread-backend

ENV NODE_ENV=production \
    PORT=3000

EXPOSE 3000

CMD ["node", "dist/server.js"]
