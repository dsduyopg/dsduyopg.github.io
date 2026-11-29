---
comments: true
giscusMapping: "og:title"
utterancesIssueTerm: "og:title"
title: "systemd 定时任务实战复盘：把 crontab 的活搬成 timer"
slug: "systemd-timer-lab-review"
date: 2026-10-25
lastmod: 2026-10-25
draft: false
ShowToc: true
description: "unit 怎么写、enable 和 start 差在哪、日志去哪看、为什么改完不生效——把课上 crontab 的任务整套迁到 systemd timer 的复盘。"
tags: ["Linux", "systemd", "定时任务", "复盘"]
---

> 一句话：用一天时间把"print.service + print.timer 到点打印一行"跑通，
> 顺手踩完了 timer 在真实环境里最常见的 7 个坑：状态机语义、AccuracySec、daemon-reload、
> 手动触发、[Unit]/[Service] 段归属、SELinux 执行上下文、日志归因。

---

## 1. 环境

| 项 | 值 |
|---|---|
| 主机 | node1 / `node1.itcast.cn`，`192.168.88.128`（ens160，VMware 虚机） |
| 系统 | CentOS Stream 9，内核 5.14.0-745.el9.x86_64，systemd 252-78.el9 |
| 资源 | 3.5G 内存 / 根分区 17G（36%）/ 时区 Asia/Hong_Kong (+0800) |
| 登录 | `ssh root@192.168.88.128`（WSL 公钥已写入 authorized_keys，免密；密码仅首次使用（已略）） |
| SELinux | Permissive（全程未改动） |
| 任务 | 每天 15:20 由 timer 触发 service，往 `/var/log/print.log` 追加一行 `hello world <时间>` |

### 最终文件

`/usr/local/bin/print.sh`（标签 `bin_t`，755）：

```bash
#!/bin/bash
LOG=/var/log/print.log
echo "hello world $(date '+%F %T')">>$LOG 2>&1
```

`/etc/systemd/system/print.service`：

```ini
[Unit]
Description=timed task

[Service]
Type=oneshot
ExecStart=/usr/local/bin/print.sh

[Install]
WantedBy=multi-user.target
```

`/etc/systemd/system/print.timer`：

```ini
[Unit]
Description=timed task

[Timer]
OnCalendar=*-*-* 15:20:00
Persistent=yes
AccuracySec=1s
Unit=print.service

[Install]
WantedBy=timers.target
```

状态：`print.timer` = enabled / active(waiting)，NEXT = **2026-10-26 15:20:00**；
`print.service` = disabled（正确，由 timer 拉起）/ inactive(dead) / `Result=success`。

备份：
- `/root/linux/backup-2026-10-25-150648/` —— 原始两个 unit
- `/root/linux/backup-2026-10-25-153957/` —— 挪脚本前的脚本 + unit

---

## 2. 前情：同日 11:54–14:51（Rocky WSL 会话）

同一套 `print.service` 先在 Rocky WSL 上折腾了一轮，问题清单：

| 问题 | 原因 | 修复 |
|---|---|---|
| `status=203/EXEC` 无限重启 | `/usr/local/bin/print.sh` 没有 x 权限 | `chmod +x` + `systemctl reset-failed` |
| `print.timer` 报 `bad-setting` | `OnCalendar=*_*_* 11:40:00` 用了下划线（必须 `-`） | 改成 `*-*-* 11:40:00` |
| `systemctl start` 卡住终端 60 秒 | `Type=oneshot` 是同步执行 | 改 `Type=exec`（或 `--no-block`） |
| 10 遍打印瞬间打完 | 循环里的 `sleep 5` 丢了 | 补回 `sleep 5` |
| **timer 14:30:07 触发但一行没打** | 服务当时停在 `active (exited)`（`RemainAfterExit=yes`）→ start 空操作 | 去掉 `RemainAfterExit` |

验证方式：临时把 `OnCalendar` 改到下一分钟，确认 `14:45:21` 自动触发、跑 50 秒、日志 +10 行。

---

## 3. 下午 node1 时间线

| 时刻 | 事件 |
|---|---|
| 14:37:37 | timer 触发（`LastTriggerUSec` 可证），但服务 `active(exited)` → **静默跳过，0 行日志** |
| 15:02:19 | 用户手动 `restart` → 打印一行（误以为是 timer 干的） |
| 15:05 | 诊断：`RemainAfterExit=yes` + `AccuracySec=1min` 是元凶 |
| 15:06 | 修 unit：去 `RemainAfterExit`、修 timer 的非法 `[Service]` 段、加 `[Install]`、`AccuracySec=1s`、`enable` |
| 15:08:00 | 修复后首次触发仍不打印 → 发现旧的 `active(exited)` 状态还挂在内存里（`daemon-reload` 不会重置运行中单元） |
| 15:09:01 | `systemctl stop print.service` 清状态 |
| 15:11:00 | 端到端验证成功：timer 自动触发，日志 +1 |
| 15:20:00 | 用户把时间改成 15:20，**timer 自动触发成功** |
| 15:33:50 | 演示 `RefuseManualStart` 放 `[Service]` 被静默忽略 |
| 15:39:07 | 临时 `setenforce 1` → **203/EXEC**（脚本在 /root 下） |
| 15:39:58 | 脚本挪到 `/usr/local/bin` 后，Enforcing 下执行成功 |
| 15:41:00 | 修复后 timer 端到端验证成功，时间还原为 15:20:00 |
| 16:30:16 | 演示 oneshot 状态语义时手动 start 了一次（日志最后一行来源） |

---

## 4. 七个坑（逐个拆）

### 坑 1：`RemainAfterExit=yes` 吞掉 timer 的触发 ★最关键

- **现象**：timer `LAST` 更新了，`journalctl -u print.service` 却 0 条记录，日志也不涨。
- **根因**：`RemainAfterExit=yes` 让 oneshot 跑完停在 `active (exited)`；timer 到点发的是 `start` job，
  而 **对已 active 的单元，start 是空操作**（job result = "already active"），`ExecStart` 不会重跑，且不写 journal。
- **实测复现**：

```
第 1 次 start → active/exited，日志 1 行
第 2 次 start → rc=0（"成功"），日志仍 1 行；journal 只有第一次的 Starting/Finished
```

- **状态机**：

```
不加：inactive → activating(start) → 执行 → inactive(dead)   ← 可被反复拉起
加：  inactive → activating(start) → 执行 → active(exited)   ← 卡住，timer 失效
```

- **结论**：`RemainAfterExit` 是给"一次性初始化单元维持状态给依赖者看"的，不是给周期任务用的。周期任务必须让它跑完回到 `inactive`。

### 坑 2：`AccuracySec` 默认 1 分钟

`OnCalendar=14:37:00` 实际在 **14:37:37** 触发（`AccuracyUSec=1min`）。
要准点触发必须写 `AccuracySec=1s`。

### 坑 3：`daemon-reload` 不重置运行中的状态

改完 unit 后 `systemctl daemon-reload` 只重读文件，**已经在 `active(exited)` 的实例状态不会变**。
必须 `systemctl stop print.service`（或重启该服务）把它拉回 `inactive`，timer 才能再次生效。

### 坑 4：timer 不是"过滤器"，手动 start 照样执行

- `systemctl start/restart print.service` 不看时间点，直接执行 `ExecStart`；
- timer 只负责"到点替你 start"，不拦截其他启动来源；
- 想让手动启动被拒 → `[Unit]` 段加 `RefuseManualStart=yes`（实测手动 start/restart 返回 rc=4，timer 仍可拉起）。

### 坑 5：`RefuseManualStart` 放错段 = 静默失效

```
放进 [Service] → systemd: Unknown key name 'RefuseManualStart' in section 'Service', ignoring.
                 RefuseManualStart=no，手动 start 照常执行
放进 [Unit]    → 生效，Operation refused ... (rc=4)
```

段职责：`[Unit]` 元信息/关系/限制、`[Service]` 怎么跑、`[Timer]` 怎么排、`[Install]` enable 装到哪。

### 坑 6：SELinux 导致 `203/EXEC`

- 脚本在 `/root/linux/print.sh`，标签 `admin_home_t`；systemd 以 `init_t` 执行 → Enforcing 下被拒：

```
Failed to locate executable /root/linux/print.sh: Permission denied
status=203/EXEC
```

- **Permissive 下只记 AVC 不拦截**，所以"看起来能跑"；一旦切 Enforcing 就挂。
- 修复：脚本挪到 `/usr/local/bin`（`bin_t`），`restorecon` 后 Enforcing 下实测成功。
- 结论：**服务脚本放 `/usr/local/bin`、`/usr/local/sbin`，不要放 /root、/home。**

### 坑 7：日志归因与状态语义

- `journalctl | grep print` 会漏掉 `Starting timed task...` / `Finished timed task.`（不含 "print"），
  查 unit 日志用 `journalctl -u xxx`；
- 日志是 `>>` 追加，改时间不清历史；手动跑的、测试跑的、历史记录都会留着；
- `inactive (dead)` 对 oneshot 是**正常成功态**，判成功看 `Result=success` / `ExecMainStatus=0` / `Finished`；
- `systemctl status` 里 `Duration: 6min 41s` 是**旧配置期 `active(exited)` 的停留时长**（15:02:19→15:09:01），
  不是脚本运行时间（脚本 CPU 7ms，Start=Exit 同一秒），下次运行后自愈；
- timer 的 `Until:` 行是显示怪癖：timer 没有 `RuntimeMaxSec` 属性，取 0 后显示为"激活时间"，
  系统自带 `dnf-makecache.timer` 同样如此，可忽略。

---

## 5. 成功判据（三处一起看）

```bash
systemctl list-timers print.timer                 # Trigger 是未来 + active (waiting)
systemctl show print.service -p Result,ExecMainStatus   # success / 0
journalctl -u print.service -n 5                  # Starting → Deactivated → Finished
```

`Active: inactive (dead)`、`Loaded: disabled` 在 "timer + oneshot" 组合里都是正常值，不是故障。

---

## 6. 故障速查表

| 症状 | 根因 | 处理 |
|---|---|---|
| `status=203/EXEC` | 脚本无 x 权限 / SELinux 执行上下文 | `chmod +x`；脚本移出 /root |
| `Loaded: bad-setting` / `Unknown section` | 段写错（[Service] 进 .timer、`WanterBy` 拼错） | 按段职责改正 + `daemon-reload` |
| timer 到点不跑、journal 无痕 | 服务 `active (exited)`（RemainAfterExit）→ start 空操作 | 去 `RemainAfterExit`，`systemctl stop` 清状态 |
| 到点晚最多 60 秒 | `AccuracySec` 默认 1min | `AccuracySec=1s` |
| 关机错过就没了 | 没开 `Persistent` | `Persistent=yes` |
| 手动能跑、timer 不能 | 环境变量/路径差异（PATH 短、无 profile） | 脚本内绝对路径、`Environment=` |
| 日志时间对不上 | `>>` 追加 + 手动 start 也写 | 看 journal 区分来源，或清空后重测 |
| `systemctl start` 不报错但没执行 | 单元已 active | 查 `ActiveState/SubState` |

---

## 7. cron vs timer：选型

### 三层现实

| 层 | 主流选择 |
|---|---|
| 发行版/系统自带任务（logrotate、dnf-makecache、raid-check、certbot） | **timer** |
| 运维/应用团队自写定时脚本（存量系统为主） | **crontab** |
| 业务级定时任务 | 调度平台（XXL-JOB / Airflow / K8s CronJob），两者都不用 |

### "稳定"要拆成 5 层看

| 层面 | cron | timer |
|---|---|---|
| ① 进程本身可靠性 | crond 极稳 | 无独立进程（靠 PID1） |
| ② 任务不丢（关机/错过） | ❌ | ✅ `Persistent=yes` 补跑一次 |
| ③ 失败可发现 | ❌ 静默（默认本地邮件，常无 MTA） | ✅ journal + 退出码 + `is-failed` |
| ④ 不重复不堆积 | ❌ 无内置互斥 | ✅ 已 active 时 start 空操作 |
| ⑤ 配置出错面 | ✅ 简单、出错面小 | ❌ 状态机/语法/上下文坑多 |

**结论**：timer 在"任务可靠执行"上更稳，cron 在"简单所以少写错"上更稳。
企业用 crontab 多 ≠ crontab 更可靠，而是存量 + 简章 + 一圈兜底（flock、日志重定向、监控、anacron、Ansible）的结果。

### 决策树

```
错过要补跑？要重试？依赖网络/挂载/服务？要限资源/指定用户/秒级/错峰？
        └─ 任一为"要" → systemd timer
                    ↓ 全否
        容器/无 systemd？ → crontab
        临时一行命令、要立刻生效？ → crontab
        用户个人小任务？ → crontab
```

---

## 8. 迁移到"造工具"的五个问题

| 问题 | 对应机制 |
|---|---|
| 谁来触发？ | timer / `OnCalendar` / `OnBootSec` |
| 执行什么？ | `ExecStart` → 独立脚本，可单测 |
| 状态怎么看？ | `ActiveState` / `Result` / `is-failed` |
| 失败怎么办？ | `Restart=on-failure` / `OnFailure=` / `Persistent` |
| 怎么观测？ | `journalctl -u` / 退出码 / `list-timers` |

---

## 9. 待办 / 下一步

- [ ] 明天 15:20 检查 `/var/log/print.log` 是否自动 +1（验证 `Persistent` 与日常触发）
- [ ] 决定 `OnCalendar` 最终值：现在 15:20（曾用 14:37）
- [ ] 可选加 `RefuseManualStart=yes`（`[Unit]` 段）—— 只允许 timer 拉起
- [ ] 练习 A：每天 03:00 rsync 备份 workspace → node2（+ `Persistent`、`TimeoutStartSec`）
- [ ] 练习 B：定时 git push（超时 + 重试 + `OnFailure=` 通知）—— 重点解决"卡死"
- [ ] 练习 C：清理旧日志（`User=`/`Nice=`/`MemoryMax=`）
- [ ] 注意：`/root/linux/real_tims.sh` 若要做成 service，同样要挪到 `/usr/local/bin`

---

## 10. 命令速查卡

```bash
# 改时间
vim /etc/systemd/system/print.timer        # 只改 OnCalendar
systemctl daemon-reload && systemctl restart print.timer
systemctl list-timers print.timer --all

# 排障
systemctl status print.service
systemctl show print.service -p Result,ExecMainStatus,ActiveState,SubState,RemainAfterExit
journalctl -u print.service -n 20 --no-pager -o short-iso
journalctl --since today | grep -i avc      # SELinux 拦截

# 清理与验证
systemctl stop print.service                # 清掉 active(exited) 残留
systemctl reset-failed print.service
/usr/local/bin/print.sh                     # 脚本单独跑（不污染 systemd 状态）
systemd-analyze verify /etc/systemd/system/print.service
```
