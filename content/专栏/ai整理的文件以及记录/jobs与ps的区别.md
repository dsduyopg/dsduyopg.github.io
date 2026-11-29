---
comments: true
giscusMapping: "og:title"
utterancesIssueTerm: "og:title"
title: "jobs 里看不到进程，可它明明还在跑？jobs 与 ps 的区别"
slug: "jobs-vs-ps"
date: 2026-10-03
lastmod: 2026-10-03
draft: false
ShowToc: true
description: "jobs 只认当前 shell 的作业表，换个会话就什么都看不见；ps 看的是内核里的进程。分不清这两个，排障会绕一大圈。"
tags: ["Linux", "Shell", "进程"]
---

> **摘要**：明明用 `&` 起了后台任务，敲 `jobs` 却是空的；过一会儿再敲，它又出现了；换一个终端窗口，又没了。这不是玄学 —— `jobs` 是 **shell 私有的任务表**，而 `ps` 才是内核的进程表。本文用一组实验讲清两者的边界，并给出排查进程的正确姿势。
>
> **适合人群**：Linux 初学者 / 运维 / 被 `jobs` 迷惑过的同学
> **关键词**：jobs、ps、后台任务、shell、nohup、Linux

---

## 一、三个让人困惑的现象

1. 用 `nohup cmd &` 起了任务，敲 `jobs` —— **空的**
2. 过一会儿再敲 —— 它**又出现了**
3. 换个终端窗口敲 —— **又没了**

## 二、本质区别

| 命令 | 查的是什么 | 范围 |
|---|---|---|
| `jobs` | **shell 私有的任务表** | 只有**这个 shell** 启动的、**还活着**的任务 |
| `ps` | **内核的进程表** | **所有**进程 |

> `jobs` 是 bash 自己维护的一张表，**不是**系统事实。
> **`jobs` 看不到 ≠ 进程不存在。**

## 三、任务从 `jobs` 消失的四种情况

### 1. 任务失败退出

```bash
$ sudo -u pytest nohup python test.py &
[1] 1307
nohup: ignoring input and appending output to '/home/pytest/nohup.out'
[1]+  Exit 2                  sudo -u pytest nohup python test.py     <- 就是这一行
$ jobs
$                                   # 空了 —— 退出的任务被 bash 划掉了
```

`[1]+ Exit 2` 就是 bash 在通知你："这个作业结束了，我把它从表里删掉。"

**`jobs` 只列"还活着"的任务。**

### 2. shell 退出

关掉终端 / `exit` 之后，任务表随之清空。但进程**依然活着**（被 init 收养）。

### 3. 换了 shell / 终端

每个 shell 有**自己独立**的 `jobs` 表，互不相通。

### 4. `setsid` / `disown`

主动脱离当前 shell 的作业控制。可以用下面这段 10 秒自测体会：

```bash
nohup sleep 300 &
jobs                 # 有！[1]+ Running nohup sleep 300 &
disown %1
jobs                 # 空了 —— 但进程还在
ps -ef | grep '[s]leep 300'   # 进程依然活着
```

## 四、实测：父进程链决定一切

在这台机器上抓到的真实数据：

```text
PID 2372  python test.py       父进程链: python -> sudo -> /init -> systemd(1)
                                （完全绕开了所有 shell）-> jobs 里永远看不到

PID 2569  python test.py       父进程: 837(bash) <- 你自己那个 shell
                                （bash 是它的爸爸）-> jobs 里能看到
```

**`jobs` 能不能看到，取决于"这个 shell 是不是任务的父进程"。**

## 五、正确姿势：查进程用 `ps`

```bash
# 按名字精确查
ps -C python -o pid,user,etime,cmd

# 万能查法
ps -ef | grep '[t]est.py'

# 看进程的父进程链
ps -o pid,ppid,cmd -p <PID>
```

```bash
# 想操作作业，先看清楚 + 号（当前作业）
jobs -l
fg %1
kill %2
```

**永远不要用裸 `fg`** —— 它拉起的是"当前作业"（带 `+` 号的那个），经常不是你心里想的那个。

## 六、结论

> **`jobs` 是 shell 的"待办清单"，只记"你自己交出去、还没结束"的活儿。**
> **活儿干完了会被划掉；别人交出去的活儿不在你的清单上。**
> **判断进程死活，永远用 `ps`。**
