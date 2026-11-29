---
comments: true
giscusMapping: "og:title"
utterancesIssueTerm: "og:title"
title: "WSL 突然掉线、日志不再更新？可能是 Windows 睡了"
slug: "wsl-sleep-freeze"
date: 2026-10-03
lastmod: 2026-10-03
draft: false
ShowToc: true
description: "SSH 断了、日志停在某个时间点，重启又一切正常——根因不在 WSL，在 Windows 的睡眠把虚拟机一起冻住了。"
tags: ["WSL", "Windows", "排错"]
---

> **摘要**：WSL 用着用着突然无响应、终端像掉线、网络全断、后台日志停止增长 —— 重启又好像好了，但找不到任何崩溃记录。真相往往很简单：**Windows 宿主机进入睡眠，把整台 WSL 虚拟机冻结了**。本文给出一套"时间账本"判据，一分钟内确认是不是睡眠导致的。
>
> **适合人群**：WSL 用户 / 笔记本用户 / 长时间跑后台任务的同学
> **关键词**：WSL、WSL2、睡眠、挂起、uptime、tailscale、排错

---

## 一、症状：像崩溃，但又不是崩溃

- 终端突然不响应，像掉线
- 后台任务的日志**停止增长**
- 网络全断，报 `connection reset by peer`、`getaddrinfo() failed`
- 但重启一下又恢复正常，且**找不到崩溃/重启记录**

## 二、一分钟判据：时间账本对不上

WSL2 本质是跑在 Hyper-V 上的虚拟机。**宿主睡眠时，整台虚拟机和里面的进程被一起挂起，内核的单调时钟停摆**，而墙上时钟照走。

于是会出现这个现象：

```bash
$ who -b                 # 挂钟开机时间
         system boot  2026-10-02 07:20

$ date '+%F %T'          # 现在
2026-10-02 14:59

$ uptime -p              # 内核认为只过了多久
up 1 hour, 54 minutes
```

```text
挂钟：07:20 -> 14:59   应过  7 小时 39 分
内核：uptime 只有      1 小时 54 分
缺口：                 5 小时 45 分   <- 这就是睡眠时长
```

**两个时钟差出来的那段，就是机器"睡着"的时间。**

## 三、直接证据

```bash
$ journalctl | grep -i 'wake from sleep'
Oct 02 14:42:46 tailscaled[208]: monitor: time jump detected
    (slept 5h45m22s), probably wake from sleep
```

**tailscaled 直接把睡眠时长报了出来**（5h45m22s），和上面算出来的 5h45m14s 几乎完全一致。

再配合日志断层：

```text
最后一条日志:  2026-10-02 08:57:21
（中间空白 5 小时 41 分）
最早一条日志:  2026-10-02 14:38:51
```

**结论：是宿主睡眠冻结了 WSL，不是崩溃、不是重启、也不是 OOM。**

## 四、确认"没有重启"

```bash
$ last -x | head
reboot   system boot  Fri Oct  2 07:20   still running    # 开机后一直没重启
shutdown system down  Fri Oct  2 07:13 - 07:20            # 上一次关机在开机之前
```

如果 `reboot ... still running` 且没有新的 boot 记录，就说明**内核从未重启**，只是被冻结过。

## 五、为什么唤醒后网络是坏的？

睡眠期间所有 TCP 连接被对端回收，唤醒后满屏都是：

```text
WSL (189) ERROR: CheckConnection: getaddrinfo() failed: -5
tailscaled: read: connection reset by peer
```

这是典型的**睡眠唤醒后遗症**，不是网络配置坏了。

## 六、解决办法

### 1. 根治：别让 Windows 睡

```text
控制面板 -> 电源选项 -> 更改计划设置 -> 把"使计算机进入睡眠状态"改为【从不】
笔记本还要检查：合上盖子时 -> 【不采取任何操作】
```

### 2. 唤醒后网络发疯：重启 WSL

在 Windows PowerShell 里：

```powershell
wsl --shutdown
# 等 10 秒，重新打开终端
```

或者只重启相关服务：

```bash
sudo systemctl restart tailscaled
tailscale status
```

### 3. 随时自查是不是睡眠导致

```bash
uptime -s                    # 内核认为的开机时间
who -b                       # 挂钟记录的开机时间
uptime -p                    # 内核认为运行了多久
# 两个开机时间对不上，差值就是睡眠时长
```

## 七、结论

> **WSL 突然"掉线/卡死"、日志停更、网络全断，先别怀疑自己 —— 算一下 uptime 和挂钟的差值。**
> **差值 = 睡眠时长 = Windows 睡了一觉，把 WSL 一起冻住了。**
