---
comments: true
giscusMapping: "og:title"
utterancesIssueTerm: "og:title"
title: "rsync + inotify 实时同步：一天踩下来的坑全记录"
slug: "rsync-inotify-troubleshooting-record"
date: 2026-10-24
lastmod: 2026-10-24
draft: false
ShowToc: true
description: "配置写全了却同步不动、密码本权限不对、873 端口没人监听、inotify 事件丢失——按现象、根因、修法把一天里踩到的坑逐条列出来。"
tags: ["Linux", "rsync", "inotify", "排错"]
---

> 配套的那篇复盘（讲原理、架构、概念）没上站，这篇只记踩坑过程，原理层面的东西我按需要补在行文里。
> 这篇只记：**错在哪、报错原文、怎么发现、怎么修、下次怎么避免**。

---

## 一、实验目标与最终架构

```
客户端：WSL rocky
  real_time_rsync.service
  → /root/linux/realtime_reync.sh
  → inotifywait -m -r 监控 /export/data/logs/
  → rsync -avz --delete  →  node1:873

服务端：node1 (192.168.88.128)
  rsyncd.service
  模块 [node1_rsync]  →  /export/data/node1_share
  认证 backup_user / 密码已打码
```

一句话：**WSL 的 `/export/data/logs/` 与 node1 的 `/export/data/node1_share/` 保持镜像（增、删都同步）。**

---

## 二、今天踩过的全部错误（总览表）

| # | 现象 / 报错 | 卡在哪一层 | 根因 | 修复 |
|---|---|---|---|---|
| 1 | `Connection refused (111)` | TCP / 服务 | rsyncd 根本没启动，连服务单元都没有 | 建 systemd 单元，`enable --now` |
| 2 | "我端口写了呀"（配置有 `port=873`） | 认知 | 配置参数 ≠ 进程在监听 | 先 `ss -lntp \| grep 873` |
| 3 | `getaddrinfo: backup_user 873` | 客户端地址 | `TARGET` 漏了 `@node1`，把用户名当主机名 | `TARGET=backup_user@node1::node1_rsync` |
| 4 | `password file must not be other-accessible` | 客户端认证 | 客户端密码文件 644 | `chmod 600` |
| 5 | 改了还是不行 | 两台机器同名文件 | 把 chmod 打在 node1 上，客户端 rocky 的没改 | 分清客户端/服务端文件 |
| 6 | `auth failed on module node1_rsync` (code 5) | 服务端认证 | 服务端密码本写成 `backup_user ChangeMe_2026`（空格）且 644 | `backup_user:ChangeMe_2026` + 600 |
| 7 | `unlink(...) failed: Permission denied (13)` / code 23 | 文件系统 | 模块目录 root:root，而 daemon 是 `uid = rsync` | `chown -R rsync:rsync 模块目录` |
| 8 | （潜伏）`hosts allow=192.168.88.00/24` | 访问控制 | 网段写法不规范 | `192.168.88.0/24` |
| 9 | 服务 active，但重启后没了 | 服务化 | 手动 `--no-detach` 野进程；客户端服务 disabled | 做成 systemd 单元 + enable |
| 10 | journal 显示 `success establish`，但文件没同步 | 排查方法 | 脚本的 echo 在 rsync 之前，真正错误在 rsync 日志里 | 看 `/var/log/real_time_rsync.log` |
| 11 | 改了脚本 `TARGET`，但行为还是旧的 | 服务/脚本加载 | 运行中的 bash 已把脚本读进内存，改文件不会自动重读 | 改完脚本 `systemctl restart` |
| 12 | `rsync rsync://backup_user@node1/` 能列模块，就以为认证没问题 | 排查方法 | **列模块不需要认证**，只有访问具体模块才走 `auth users` | 用 `rsync rsync://user@host/模块名/` 测认证 |

> ⚠️ 补一条行为说明（不是错误，但今天被你碰到了）：`--delete` 是**镜像**语义，源里删什么目标就删什么。今天 node1 上那个 PDF 就是这么被删掉的；想保留历史版本就别用 `--delete`，改用 `--backup --backup-dir=...`。

### 2.1 这 12 条的性质：哪些算「写错了」，哪些算「坑」

你的脚本、服务单元、配置文件结构本身没问题，问题集中在两类：

| 类别 | 条目 | 说明 |
|---|---|---|
| **A. 真正的配置/操作遗漏** | 1、3、4、6、7、8、9 | 该做的一步没做：没启动、没 chmod、没 chown、没 enable、地址少字符 |
| **B. 认知 / 设计陷阱 / 排查误导** | 2、5、10、11、12 | 配置本身不算错，但会被「参数≠生效」「两台机器同名文件」「日志文案」「命令测不到那一层」坑到 |

共同点：**全是「漏一步」型，没有一个是难的技术问题**。所以不用怀疑自己写的东西——以后照第 7 节 checklist 走，这 12 条一条都不会再碰到。

### 2.2 它们各自挡住的是哪一步

不是「12 条全解决服务才能起来」，而是分阶段，卡在不同的坑：

| 目标 | 相关坑 | 判定标准 |
|---|---|---|
| ① 服务起来（refused 消失） | 1、2、9 | `systemctl is-active/is-enabled` = active/enabled；`ss -lntp \| grep 873` 有 LISTEN |
| ② 认证通过 | 4、5、6、8 | `rsync rsync://user@host/模块名/` 不报 `auth failed` |
| ③ 同步跑通（增 + 删） | 3、7、11、12 | 新建文件 node1 收到；删掉 node1 也删 |
| ④ 日志可信（排错用） | 10 | 看 `/var/log/real_time_rsync.log`，别信 journal 里的 `success` |

> 今天 ①②③ 都已经过了，服务 active + enabled，所以这套环境是「已跑通」的状态，不是「还在修」。

---

## 三、逐个坑详解

### 坑 1：`Connection refused (111)` —— 服务根本没启动

**现象**

```
[root@...]# rsync rsync://backup_user@node1/node1_rsync
rsync: [Receiver] failed to connect to node1 (192.168.88.128): Connection refused (111)
rsync error: error in socket IO (code 10) at clientserver.c(138) [Receiver=3.2.5]
```

**现场证据**

```
ss -lntp | grep 873            → 空（没人监听）
systemctl status rsyncd        → Unit rsyncd.service could not be found.
ps -ef | grep rsync --daemon   → 没有进程
```

**根因**：配置文件、模块、密码本都写好了，但 **rsync 没有以 daemon 方式跑起来**。配置写得再全，没有进程监听 873，客户端只会收到内核的 RST。

**修复**

```bash
# node1 上建单元（系统里没有自带 rsyncd.service）
cat > /etc/systemd/system/rsyncd.service <<'UNIT'
[Unit]
Description=Rsync Daemon
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=/usr/bin/rsync --daemon --no-detach --config=/etc/rsyncd.conf
Restart=on-failure

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable --now rsyncd
ss -lntp | grep 873     # 看到 LISTEN 才算数
```

**教训**：**配置 ≠ 生效**。"写好了" 的下一步永远是"跑起来了没有"。

---

### 坑 2：配置里写了 `port=873` ≠ 端口在监听

**误区**

看到 `rsyncd.conf` 里有 `port=873`，就以为"873 端口已经开了"，被 refused 时觉得是别的原因。

**真相**：`port=873` 只是告诉 daemon "**启动之后**监听 873"。没有进程，就没有监听；没有监听，是否放行防火墙都没意义。

**判断标准只有一个**

```bash
ss -lntp | grep 873
# 有 LISTEN 行 → 端口在（进程层）
# 空           → 没人监听（配置、防火墙都不用往下查）
```

**教训**：配置参数是"计划"，`ss`/`ps` 才是"事实"。

---

### 坑 3：`TARGET` 漏写 `@node1` → getaddrinfo 失败

**现象**（客户端 rsync 日志里）

```
rsync: getaddrinfo: backup_user 873: Name or service not known
rsync error: error in socket IO (code 10) at clientserver.c(138) [sender=3.2.5]
```

**错误脚本行**

```bash
TARGET=backup_user::node1_rsync            # ❌
```

**根因**：rsync daemon 语法的格式是

```
[用户@]主机::模块名          （简写）
rsync://[用户@]主机[:端口]/模块名
```

`backup_user::node1_rsync` 里没有 `@`，rsync 会把 **`backup_user` 当成主机名**去解析 DNS → 当然解析不到。

**修复**

```bash
TARGET=backup_user@node1::node1_rsync       # ✅
# 或者更稳（跨机器写 IP）：
TARGET=backup_user@192.168.88.128::node1_rsync
```

**教训**：daemon 语法里 `@` 左边是用户、右边是主机；少一个字符，报错就变成"DNS 解析失败"，很有迷惑性。

---

### 坑 4：客户端密码文件 644 → rsync 连都不连

**现象**（客户端 rsync 日志里）

```
ERROR: password file must not be other-accessible
rsync error: syntax or usage error (code 1) at authenticate.c(197) [sender=3.2.5]
```

**根因**：`--password-file` 指定的文件是 **644**（其他用户可读）。rsync 客户端会做安全检查：密码文件只能属主可读，否则直接拒绝，**根本不会去连服务器**。

**修复**

```bash
chmod 600 /etc/rsyncd.passwd     # 客户端上的那个
```

**教训**：密码类文件的安全检查发生在很前面，报错看起来像"认证失败"，其实连网络都没走。

---

### 坑 5：两台机器各有 `/etc/rsyncd.passwd`，改错了机器

**现象**：明明 `chmod 600` 了，还是报 `password file must not be other-accessible`。

**根因**：同一个文件名在两台机器上都有，但**角色和格式完全不同**：

| 位置 | 文件 | 内容 | 权限 | 谁读它 |
|---|---|---|---|---|
| **服务端** node1 | `/etc/rsyncd.passwd` | `backup_user:ChangeMe_2026`（用户名:密码） | 600 | rsyncd 进程 |
| **客户端** WSL | `/etc/rsyncd.passwd` | `ChangeMe_2026`（**只有密码**） | 600 | rsync 客户端（`--password-file`） |

把 chmod 打在了 node1 上（那个本来就是 600），客户端 rocky 上的还是 644 → 依旧报错。

**修复**：在**客户端**上改；更推荐客户端换名，从名字上就区分开：

```bash
echo 'ChangeMe_2026' > /etc/rsync.password && chmod 600 /etc/rsync.password
# 脚本里同步改 --password-file=/etc/rsync.password
```

**教训**：**同名文件先问"在哪台机器、谁读它"**。这个名字的坑 2026-10-22 的笔记里已经写过一次，今天原样重演。

---

### 坑 6：服务端密码本格式写成了空格

**现象**

```
@ERROR: auth failed on module node1_rsync
rsync error: error starting client-server protocol (code 5) at main.c(1839) [Receiver=3.2.5]
```

**错误内容**

```
/etc/rsyncd.passwd:
backup_user ChangeMe_2026        # ❌ 空格分隔
```

**根因**：secrets 文件格式是 **`用户名:密码`**，冒号分隔；而且文件不能是 644（strict modes 会拒绝）。

**修复**

```bash
printf 'backup_user:ChangeMe_2026\n' > /etc/rsyncd.passwd
chmod 600 /etc/rsyncd.passwd
systemctl restart rsyncd
```

**教训**：两个密码文件**格式正好相反**——服务端 `用户:密码`，客户端 `只有密码`。写反了就是 `auth failed`。

---

### 坑 7：模块目录属主是 root:root，daemon 却是 `uid = rsync`

**现象**（客户端 rsync 日志里）

```
rsync: [generator] delete_file: unlink(2025级DS强化P3直播_算法题备考指南.pdf) failed: Permission denied (13)
rsync error: some files/attrs were not transferred (see previous errors) (code 23) at main.c(1327) [sender=3.2.5]
```

**根因**：`rsyncd.conf` 里 `uid = rsync`，daemon 处理模块时降权成 rsync 用户。而 `/export/data/node1_share` 是 `root:root 755`：

- 上传新文件 → 目录没有写权限 → `mkstemp: Permission denied`
- 删除文件 → 删除需要**目录**写权限 → `unlink: Permission denied`
- 修改已有文件内容恰好多年后不报错，因为不需要动目录（很容易误判"权限没问题"）

**修复**

```bash
chown -R rsync:rsync /export/data/node1_share
```

**教训**：**rsync 写盘用的是服务端 `uid` 指定的用户，和客户端用什么账号无关**。测权限要"新建一个文件/删一个文件"，别改老文件。

---

### 坑 8：`hosts allow` 网段写法不规范

**原配置**

```
hosts allow=172.20.61.0/24 192.168.88.00/24
```

`192.168.88.00/24` 里多了一个 0。虽然这种写法常见实现还能解析成 `192.168.88.0/24`（所以当时没立刻爆），但属于"能跑但不该这么写"的隐患。

**修复**

```
hosts allow=192.168.88.0/24
hosts deny=*
```

**教训**：网段一律写成 `网络地址/前缀`，如 `192.168.88.0/24`。挡不挡得住，连接日志里看来源 IP（今天客户端经 Windows NAT 后是 `192.168.88.1`）。

---

### 坑 9：服务都是"临时起来"的，重启就没了

**现象**：同步能用，但担心/重启后失效。

**根因**

- node1：daemon 是手动 `rsync --daemon --no-detach` 起的**野进程**（`PPID=1`），没有 systemd 单元，重启即消失；而且它占着 873 和 pid 文件，再让 systemd 拉起会冲突（code 11 的常见来源）。
- 客户端：`real_time_rsync.service` 是 **disabled**，开机不会自启。

**修复**

```bash
# node1：做成 systemd 单元（见坑 1）并
systemctl enable --now rsyncd

# 客户端
systemctl enable real_time_rsync
```

**教训**：验证服务"配好"至少看三样：`is-active`、`is-enabled`、`ss -lntp`。

---

### 坑 10：日志骗人 —— journal 里的 `success` 不是真的成功

**现象**：`journalctl -u real_time_rsync` 里明明有

```
success establish 文件名xxx,动作是DELETE
finish establish 文件名xxx,动作是DELETE
```

但 node1 上文件根本没删。

**根因**：脚本是这么写的

```bash
echo "success establish ..."      # ← 先打印"成功"
rsync ... >> $LOG 2>&1            # ← 真正干活，失败输出去了日志文件
echo "finish establish ..."       # ← 无论 rsync 成败，这句都会执行
```

所以 journal 里的 `success`/`finish` 只代表 **inotify 事件到了、脚本执行到了**，不代表 rsync 成功。真正的错误在 `/var/log/real_time_rsync.log` 里。

**教训**：
1. 排查时永远先看**干活那个命令自己的日志**；
2. 脚本里把 `echo success` 放在 rsync 后面，并且检查 `$?`，或者直接 `set -e` / `set -o pipefail`；
3. 别用"success"这种词当中间状态日志，容易骗自己。

---

### 坑 11：改了脚本内容，运行中的服务不会自动重读

**现象**：把 `TARGET` 从 `backup_user::node1_rsync` 改成 `backup_user@node1::node1_rsync` 后，同步行为还是旧的（日志里还是同样的 `getaddrinfo` 报错）。

**根因**：`real_time_rsync.service` 的 `ExecStart=/bin/bash /root/linux/realtime_reync.sh` 启动时，bash 已经把脚本（至少 `while` 循环体）读进内存了。**改磁盘上的文件 ≠ 改正在跑的进程**，必须重启服务才生效。

**修复**

```bash
systemctl restart real_time_rsync
```

**教训**：改完脚本/单元，一定要 `systemctl restart`（改了单元文件还要先 `daemon-reload`）。验证方式：`systemctl show real_time_rsync -p ExecMainStartTimestamp` 看启动时间是否晚于脚本修改时间。

---

### 坑 12：能列出模块 ≠ 认证没问题

**现象**：

```
[root@... ]# rsync rsync://backup_user@node1/
node1_rsync     this is autosync's service        ← 看起来"认证通过"了？
```

但访问模块时：

```
@ERROR: auth failed on module node1_rsync
```

**根因**：`rsync rsync://user@host/` 只是**列出模块列表**，这个动作**不需要认证**（模块没有设 `list = no` 时都会显示）；只有真正访问模块内容（`rsync rsync://user@host/模块名/`）才会走 `auth users` + `secrets file`。

**正确测法**

```bash
# 测"认证"必须访问到模块
rsync rsync://backup_user@node1/node1_rsync/
```

**教训**：排查时每一步都要用"能真正走到那一层"的命令。列模块只能证明"daemon 活着、模块配了"，证明不了认证。

> 另外：客户端用主机名 `node1` 依赖本机 `/etc/hosts` 有映射（rocky 里加了 `192.168.88.128 node1 node1.itcast.cn`）；AlmaLinux 里没有这条就解析不了 → **跨机器建议直接写 IP**。

---

## 四、报错 → 层 → 修法 对照表（背这个就够排查了）

```
① 端口层   ss -lntp | grep 873
② 访问层   hosts allow / hosts deny
③ 认证层   auth users + secrets file（客户端/服务端两个文件）
④ 文件层   uid = xxx 对模块目录的权限
⑤ 客户端   脚本 TARGET、密码文件、inotifywait、服务是否 enable
```

| 你看到的报错 | 卡在 | 最常见原因 | 查/修 |
|---|---|---|---|
| `Connection refused (111)` / code 10 | ① | 服务没跑 / 端口没监听 | `systemctl status rsyncd`、`ss -lntp \| grep 873` |
| `getaddrinfo: xxx 873` / code 10 | ⑤ | 目标地址写错（漏 `@主机`、主机名解析不了） | 改成 `用户@IP::模块` |
| `password file must not be other-accessible` / code 1 | ⑤ | 客户端密码文件不是 600 | `chmod 600` |
| `@ERROR: auth failed on module xxx` / code 5 | ③ | secrets 格式不是 `用户:密码`、权限不对、hosts allow 不让 | 改密码本 + 600 + 重启 |
| 能列模块，访问模块却 `auth failed` | ③/排查 | 列模块不需要认证，别拿它判断认证 | 用 `rsync rsync://user@host/模块名/` 测 |
| `@ERROR: access denied` | ② | `hosts allow/deny` 不匹配来源 IP | 看日志里的来源 IP，补网段 |
| `mkstemp ... Permission denied` / code 23 | ④ | 目录属主和 `uid` 不一致（新建文件时暴露） | `chown -R <uid用户> 目录` |
| `unlink ... Permission denied (13)` / code 23 | ④ | 同上（删文件时暴露） | 同上 |
| `code 11` | ①/④ | 文件 IO：pid 文件被占、端口被野进程占、SELinux 标签 | 杀野进程、看 `journalctl -u` |
| `code 30` | ① | 超时 | `timeout` 参数 / 网络 |

**rsync 退出码速记**

| code | 含义 |
|---|---|
| 1 | 语法/用法错误（如密码文件权限） |
| 5 | 客户端-服务端协议启动失败（认证失败最常见） |
| 10 | socket IO 错误（连接失败） |
| 11 | 文件 IO 错误（pid 文件、端口冲突、SELinux） |
| 23 | 部分文件/属性没有传完（权限、部分失败） |
| 30 | 超时 |

---

## 五、`rsyncd.conf` 参数速查（今天用到的那批）

> 你的做法是对的：`man rsyncd.conf` 参数太多，**按需抄**。但要知道每个参数属于哪一层，排错时才知道往哪找。下面按"作用层"分组。

### 5.1 全局参数（放在第一个 `[模块]` 之前）

| 参数 | 作用是 | 今天的关键点 |
|---|---|---|
| `uid` / `gid` | daemon 处理文件时降权成的用户/组 | **决定落盘属主**；模块目录属主必须对得上（坑 7） |
| `use chroot = no` | 是否 chroot 到模块 path | 一般 no，省去权限/路径麻烦 |
| `max connections = 4` | 最大并发连接 | 够用即可 |
| `port = 873` | **启动后**监听端口 | 不启动就没有监听（坑 2） |
| `log file = /var/log/real_rsync.log` | 服务端 rsync 日志 | 服务端排错先看它 |
| `pid file = /var/run/rsyncd.pid` | pid 文件位置 | pid 被野进程占用 → code 11 |
| `exclude = lost+found/` | 全局排除 | 文件系统目录常排除 |
| `transfer logging = yes` | 记录每个文件传输 | 有用 |
| `timeout = 900` | 连接超时（秒） | 网络慢时调整 |
| `ignore nonreadable = yes` | 忽略不可读文件 | 避免权限小问题中断整体 |
| `dont compress = *.gz ...` | 这些类型不再压缩 | 已压缩文件省 CPU |

### 5.2 模块参数（放在 `[模块名]` 下面）

| 参数 | 作用是 | 今天的关键点 |
|---|---|---|
| `comment` | 模块说明 | `rsync rsync://user@host/` 时显示的备注 |
| `path` | 模块对应的服务端目录 | **必填**；不存在/无权限就报错 |
| `read only = no` | 允许客户端上传 | 默认 yes（只读） |
| `write only = no` | 允许客户端下载 | 一般 no |
| `auth users = backup_user` | 允许的认证用户 | 需要配 `secrets file`；客户端密码要和它匹配 |
| `secrets file = /etc/rsyncd.passwd` | 服务端密码本 | 格式 `用户:密码`，600（坑 6） |
| `hosts allow` / `hosts deny` | 来源 IP 白/黑名单 | 写法 `192.168.88.0/24`（坑 8）；日志里能看到来源 IP |

### 5.3 今天的配置注解版

```ini
# ---------- 全局 ----------
uid = rsync                      # 落盘属主 → 模块目录必须 chown rsync:rsync
gid = rsync
use chroot = no
max connections = 4
port = 873                       # 启动后才监听
log file = /var/log/real_rsync.log
pid file = /var/run/rsyncd.pid
exclude = lost+found/
transfer logging = yes
timeout = 900
ignore nonreadable = yes
dont compress = *.gz *.tgz *.zip *.z *.Z *.rpm *.deb *.bz2

# ---------- 模块 ----------
[node1_rsync]
comment = this is autosync's service
path = /export/data/node1_share  # 模块目录（属主 rsync:rsync）
read only = no                   # 允许上传/删除
write only = no
auth users = backup_user         # 认证用户
secrets file = /etc/rsyncd.passwd  # 服务端密码本：backup_user:ChangeMe_2026，600
hosts allow = 192.168.88.0/24    # 只允许这个网段（客户端 NAT 后来源 192.168.88.1）
hosts deny = *
```

### 5.4 记参数的方法（代替死记硬背）

按"**这条参数管哪一层**"记，一次记一组：

```
网络层：port、hosts allow、hosts deny、timeout
认证层：auth users、secrets file、use chroot（安全相关）
权限层：uid、gid、read only、write only、path
日志层：log file、transfer logging、pid file、max connections、exclude、dont compress
```

排查时对应层找对应参数，比从 man 里从头背高效得多。

---

## 六、两台机器上"长得像但不一样"的东西（最容易混）

| 项目 | 服务端 node1 | 客户端 WSL rocky |
|---|---|---|
| 服务 | `rsyncd.service` | `real_time_rsync.service` |
| 服务端程序 | `rsync --daemon`（监听 873） | 不需要 daemon，只用 `rsync` 客户端 |
| 密码文件 | `/etc/rsyncd.passwd`（`用户:密码`，600） | `/etc/rsyncd.passwd`（**只有密码**，600；建议改名 `/etc/rsync.password`） |
| 日志 | `/var/log/real_rsync.log` | `/var/log/real_time_rsync.log` |
| 目录 | `/export/data/node1_share`（属主 rsync:rsync） | `/export/data/logs/`（inotify 监控） |
| 单元位置 | `/etc/systemd/system/rsyncd.service` | `/etc/systemd/system/real_time_rsync.service` |
| 防火墙 | `firewall-cmd --list-ports` 要有 873/tcp | 无 |

> 另外：WSL 里其实还有一套旧实验的 `rsync_inotify.service`（AlmaLinux，脚本在 `/root/linux_itcast/20261022/`，模块 `node1_logs`），是 disabled 的。**别把它和现在 rocky 的 `real_time_rsync.service` 弄混**。

---

## 七、下次部署/排查直接照这个顺序走

### 部署 checklist

```bash
# 服务端 node1
mkdir -p /export/data/node1_share
chown -R rsync:rsync /export/data/node1_share            # ① 目录属主
printf 'backup_user:ChangeMe_2026\n' > /etc/rsyncd.passwd
chmod 600 /etc/rsyncd.passwd                              # ② 密码本格式+权限
vi /etc/rsyncd.conf                                       # ③ 模块 + hosts allow 写规范
#   systemd 单元...
systemctl daemon-reload && systemctl enable --now rsyncd  # ④ 真正启动
ss -lntp | grep 873                                       # ⑤ 确认监听
firewall-cmd --permanent --add-port=873/tcp && firewall-cmd --reload

# 客户端 WSL
echo 'ChangeMe_2026' > /etc/rsync.password && chmod 600 /etc/rsync.password   # ⑥ 只有密码+600
# 脚本：TARGET=backup_user@node1::node1_rsync   --delete
systemctl enable --now real_time_rsync                    # ⑦ 启动+自启
# 改过脚本 → systemctl restart real_time_rsync
```

### 验证（一定要"新建+删除"两个动作都测）

```bash
# 客户端
touch /export/data/logs/check.txt && sleep 4
# node1
ls -l /export/data/node1_share/check.txt          # 应该收到
# 客户端
rm -f /export/data/logs/check.txt && sleep 4
# node1
ls /export/data/node1_share/check.txt             # 应该没了
```

### 出问题时的查找顺序

```
1. ss -lntp | grep 873                       （端口有没有人听）
2. tail /var/log/real_time_rsync.log         （客户端 rsync 真实报错）
3. tail /var/log/real_rsync.log              （服务端日志）
4. journalctl -u rsyncd / -u real_time_rsync （服务层）
5. systemctl is-active / is-enabled          （运行 + 自启）
```

---

## 八、今天最值得记住的 6 句话

1. **配置 ≠ 生效**：写完配置还要"启动服务 + 改权限 + enable"。
2. **配置参数是计划，`ss`/`ps`/日志才是事实**：`port=873` 不启动就没有监听。
3. **两台机器上有同名文件**（`rsyncd.passwd`、日志名都像）：先问"在哪台机器、谁读它"。
4. **两个密码文件格式相反**：服务端 `用户:密码`，客户端只有密码；都要 600。
5. **rsync 落盘用服务端 `uid` 指定的用户**，和客户端是谁无关；测权限要新建/删除文件，不要改旧文件。
6. **今天的坑全是「漏一步」型**：不是技术难点，是部署 checklist 少了几条。配置写对 + 部署到位 + 增删各测一次，服务就能起来。

---

## 九、复盘自测（先自己答，再对下面的答案）

1. `rsyncd.conf` 里写了 `port=873`，客户端还是 `Connection refused`，第一个该查什么？
2. `backup_user::node1_rsync` 为什么会报 `getaddrinfo: backup_user 873`？
3. 客户端 `--password-file` 的文件内容应该是什么、权限多少？
4. 服务端 `/etc/rsyncd.passwd` 的内容格式和权限？
5. 两个机器上都有 `/etc/rsyncd.passwd`，怎么快速判断该改哪一个？
6. 报 `@ERROR: auth failed on module`，可能有哪些原因？
7. 上传新文件或删除文件报 `Permission denied (13)`，问题出在哪？
8. 改了脚本里的 `TARGET`，为什么行为没变？
9. `rsync rsync://user@host/` 能列出模块，说明了什么、不能说明什么？
10. `journalctl` 里显示 `success establish`，能证明同步成功吗？

<details>
<summary>点开对答案</summary>

1. `ss -lntp | grep 873` —— 先看有没有进程在监听；没有就是服务没起，跟端口配置无关。
2. daemon 语法是 `[用户@]主机::模块`，没有 `@` 时 `backup_user` 被当成主机名去解析 → DNS 失败。
3. 只有密码（如 `ChangeMe_2026`），权限 600。
4. `用户名:密码`（如 `backup_user:ChangeMe_2026`），权限 600。
5. 看"谁读它"：服务端是 rsyncd 进程读、客户端是 `--password-file` 读；再对比内容格式（服务端带用户名，客户端只有密码）。今天就是 chmod 打在了 node1 上，客户端没改。
6. 密码本格式不是 `用户:密码`、权限不是 600、`hosts allow` 不匹配来源 IP、`auth users` 写错。
7. 服务端模块目录的属主和 `uid = xxx` 指定的用户不一致；daemon 降权后没有目录写权限（删除文件要目录写权限）。
8. 运行中的 bash 已经把脚本读进内存了，改文件不会自动重读 → `systemctl restart real_time_rsync`。
9. 只说明 daemon 活着、模块配了、连接通了；**不能说明认证通过**（列模块不需要认证）。
10. 不能。那是脚本里的 `echo` 打的，真正的 rsync 结果在 `/var/log/real_time_rsync.log` 里。

</details>

---

## 附：今天的最终生效文件清单（供复查）

| 机器 | 文件/服务 | 关键内容 |
|---|---|---|
| node1 | `/etc/rsyncd.conf` | `[node1_rsync]`、`path=/export/data/node1_share`、`uid=rsync`、`auth users=backup_user`、`hosts allow=192.168.88.0/24` |
| node1 | `/etc/rsyncd.passwd` | `backup_user:ChangeMe_2026`，600 |
| node1 | `/etc/systemd/system/rsyncd.service` | `rsync --daemon --no-detach --config=/etc/rsyncd.conf`，enabled |
| node1 | `/export/data/node1_share` | 属主 `rsync:rsync` |
| rocky | `/root/linux/realtime_reync.sh` | `TARGET=backup_user@node1::node1_rsync`，`rsync -avz --delete --password-file=...` |
| rocky | `/etc/rsyncd.passwd` | `ChangeMe_2026`，600（建议改名为 `/etc/rsync.password`） |
| rocky | `/etc/systemd/system/real_time_rsync.service` | `ExecStart=/bin/bash /root/linux/realtime_reync.sh`，enabled |
