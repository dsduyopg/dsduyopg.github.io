---
comments: true
giscusMapping: "og:title"
utterancesIssueTerm: "og:title"
title: "聊天记录搜索插件 dsh-history-search：装法与用法"
slug: "dsh-history-search-plugin"
date: 2026-10-08
lastmod: 2026-10-08
draft: false
ShowToc: true
description: "本地聊天记录多了以后翻起来很痛苦，这个插件把历史搜索做成了命令，说明它的安装、配置和几个实用用法。"
tags: ["工具", "插件", "搜索"]
---

为 **DSH（DeepSeek Harness）** 做的本地插件：在 Web GUI 右下角加一个「🔍 搜索历史」按钮，
点开就能全文搜索**所有会话**的用户消息和 AI 回复。

---

## 一、现在装在哪

| 项 | 路径 |
|---|---|
| 插件本体 | `C:\Users\Lecoo\.dsh\profiles\desktop\plugins\dsh-history-search\` |
| 链接 | `C:\Users\Lecoo\.dsh\profiles\desktop\node_modules\dsh-history-search`（junction） |
| **注册为组合包** | `C:\Users\Lecoo\.dsh\profiles\desktop\package.json` → `dsh.profile.bundles` 末尾 |
| 依赖声明 | 同上 → `dependencies`（`file:./plugins/dsh-history-search`） |
| 插件自己的条目 | 插件目录里的 `cordis.patch.yml`（`- insert:` 形式） |
| 配置备份 | `cordis.patch.yml.bak-20261008-225952`、`package.json.bak-20261008-225952` |

### 插件文件

```
plugins\dsh-history-search\
├── package.json          插件清单（dsh.bundle.patch + dsh.client）
├── cordis.patch.yml      本插件的加载条目（- insert: 形式）
└── lib\
    ├── index.js          宿主半边：起本地搜索服务（127.0.0.1:19388）
    ├── search-core.js    搜索核心：多帧 zstd 解压 + JSONL 解析 + 关键词匹配
    └── client.js         浏览器半边：右下角按钮 + 搜索面板
```

> ⚠️ **踩过的坑（重要）**：profile 的 `cordis.patch.yml` 是**按 id 打补丁**的层 ——
> 写一条 `- id: xxx / name: yyy` 只能**覆盖已存在的 id**；
> 想**新增**插件必须写成 `- insert:` 包一个列表，或者（更规范）做成**组合包**：
> `package.json` 里声明 `dsh.bundle.patch` + 把包名加进 `dsh.profile.bundles`。
> 我一开始写成了裸条目，结果**静默无效**（不报错、也不加载）。

---

## 二、要重启才生效

DSH 的 profile 改动**默认不会热加载**（HMR 关着）。所以：

**重启 DeepSeek Harness 一次** → 插件生效。

**生效后怎么确认**：
1. 右下角出现 **「🔍 搜索历史」** 按钮
2. 打开 `http://127.0.0.1:19388/health`，返回 `{"ok":true,...}`
3. 浏览器控制台有 `[dsh-history-search] 已在 shell.overlay 注册搜索入口`

**快捷键**：`Ctrl + Shift + F`

---

## 三、它是怎么工作的（原理）

```
浏览器（client.js）
   │  右下角按钮 → 弹面板 → fetch 本地接口
   ▼
http://127.0.0.1:19388/search?q=关键词
   │
宿主进程（index.js → search-core.js）
   │  扫 ~/.dsh/sessions/**/session.v4.jsonl.zstd
   │  多帧 zstd 解压 → 解析 JSONL → 提取 user/assistant 文本 → 匹配关键词
   ▼
返回 JSON：{ hits: [{sessionId, time, role, snippet}], total, sessions }
```

### 关键技术点

1. **会话文件是多帧 zstd**：每次追加写一帧。必须按魔数 `28 B5 2F FD` 切帧、逐帧 `zstdDecompressSync`，否则只能读到第一帧（就一个 session 头）。
2. **为什么不用 DSH 的 `remote.*` 机制**：那套 namespace 由构建期 tsdown 生成，**手写插件无法参与生成流程**；自建本地 HTTP 端点完全自包含。
3. **界面挂载**：往 `shell.overlay`（全局浮层 slot）注册一个组件，用 `React.createElement`（不用 JSX，因此不需要构建工具链）。
4. **样式**：用 DSH 自己的 CSS 变量（`--dsw-specific-menu`、`--dsw-alias-label-primary` 等），所以看起来像原生 UI。

---

## 四、接口（也可以直接用命令行/浏览器调）

| 接口 | 说明 |
|---|---|
| `GET /health` | 健康检查，返回会话数 |
| `GET /sessions` | 列出所有会话（id、工作区、大小、时间） |
| `GET /search?q=关键词&limit=200&tools=0` | 搜索；`tools=1` 连工具输出一起搜 |
| `GET /session?id=<会话id>` | 取某个会话的全部消息 |

例：
```powershell
Invoke-RestMethod "http://127.0.0.1:19388/search?q=工单&limit=3" | Select-Object -Expand hits
```

---

## 五、怎么关掉 / 卸载 / 回滚

### 临时禁用（保留文件）
编辑 `cordis.patch.yml`，给最后一条加上：
```yaml
- id: history-search
  name: dsh-history-search
  disabled: true
```
然后重启。**或者**打开 GUI 的 **设置 → 插件**，把 `history-search` 关掉。

### 完全卸载
```powershell
# 1) 从 cordis.patch.yml 删掉 history-search 那两行（+ 上面那行注释）
# 2) 删掉 junction 和插件目录
Remove-Item "C:\Users\Lecoo\.dsh\profiles\desktop\node_modules\dsh-history-search" -Force
Remove-Item "C:\Users\Lecoo\.dsh\profiles\desktop\plugins\dsh-history-search" -Recurse -Force
# 3) package.json 里删掉 dependencies 那一项
```

### 一键回到改动前
```powershell
$p = "C:\Users\Lecoo\.dsh\profiles\desktop"
Copy-Item "$p\cordis.patch.yml.bak-20261008-225952" "$p\cordis.patch.yml" -Force
Copy-Item "$p\package.json.bak-20261008-225952"      "$p\package.json" -Force
```
（然后重启）

> **重要**：这个插件**不改动 DSH 安装目录**（`app.asar` 一个字没动），
> 所有改动都在你自己的 profile 里，**随时可回滚，最多就是按钮不出现**。

---

## 六、已验证 / 未验证

| 项 | 状态 |
|---|---|
| 搜索核心（9 个会话、关键词匹配） | ✅ 已实测（`工单` 命中 23 处） |
| 宿主半边 HTTP 服务（/health、/search、/sessions） | ✅ 已实测（独立启动验证通过） |
| 两个 JS 文件语法 | ✅ `node --check` 通过 |
| YAML / JSON 配置合法性 | ✅ 用 `yaml@2.9.1` 真解析通过 |
| 插件在 DSH 里加载 | ⏳ **待验证**（需重启应用） |
| 界面按钮是否正常渲染 | ⏳ **待验证**（需重启应用 + 刷新页面） |

---

## 七、出问题怎么办（故障排查）

| 现象 | 原因 | 处理 |
|---|---|---|
| 右下角没有按钮 | 插件没加载 | 看 `%APPDATA%\@deepseek-ai\dsh-desktop\logs\`；或设置→插件里找 `history-search` 是否启用 |
| 面板里报"连不上搜索服务" | 宿主半边没起来 | 浏览器打开 `http://127.0.0.1:19388/health` 试试 |
| 端口被占用 | 19388 已有人用 | 改 `cordis.patch.yml` 里加 `config: { port: 19389 }`，同时改 `client.js` 里的 `API` |
| 应用起不来 | patch 配置有问题 | 用上面的"一键回到改动前"恢复，再重启 |
| 按钮位置挡住别的 | `client.js` 里 `S.trigger` 的 `right/bottom` | 自己改数字 |
