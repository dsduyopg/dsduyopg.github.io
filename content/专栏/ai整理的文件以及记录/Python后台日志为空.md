---
comments: true
giscusMapping: "og:title"
utterancesIssueTerm: "og:title"
title: "Python 后台跑，日志文件一直是空的？搞懂 -u 和 flush=True"
slug: "python-buffered-log-empty"
date: 2026-10-03
lastmod: 2026-10-03
draft: false
ShowToc: true
description: "进程活着、文件建好了，日志却一直是 0 字节——stdout 缓冲在后台模式下不会自己刷，两个办法解决。"
tags: ["Python", "Linux", "日志", "缓冲"]
---

> **摘要**：`nohup python test.py &` 跑起来了，`ps` 里能看到进程，可日志文件一直是 **0 字节**。等你按了 Ctrl+C，数据突然"哗"地全涌出来。这不是 bug，是 Python 的**输出缓冲**。本文讲清"终端行缓冲 vs 文件块缓冲"的差别，给出三种解法，并回答一个容易被忽略的问题：**为什么 `tree /` 不加 `-u` 也像是实时的？**
>
> **适合人群**：Python 初学者 / 运维 / 任何用 nohup、systemd 跑过 Python 脚本的人
> **关键词**：Python、缓冲、-u、flush、PYTHONUNBUFFERED、nohup、后台任务

---

## 一、现象：进程活着，日志是空的

```bash
nohup python test.py &
ps -ef | grep test.py          # 进程明明在跑
ls -l nohup.out                # 0 字节
tail -f nohup.out              # 什么都没有
```

脚本很简单：

```python
import time
while True:
    print("test running!")
    time.sleep(1)
```

每秒打印一行，跑了半天，文件却是 **0 字节**。一按 Ctrl+C（或 kill 触发正常退出），日志瞬间涌出 **134 行**。

## 二、原理：两种缓冲模式

| 输出目标 | 缓冲方式 | 表现 |
|---|---|---|
| **终端（tty）** | 行缓冲 | 每行立刻可见 |
| **文件 / 管道** | **块缓冲（4~8KB）** | 攒满一整块才写盘，或进程退出时才写 |

你一旦 `> file` 或交给 `nohup`，stdout 就不再是终端 —— Python 立刻切换到**块缓冲**：

- 每次 `print` 只写 **14 字节**
- 默认缓冲区 **4096 字节**
- 攒满需要 **4096 / 14 ≈ 292 秒（近 5 分钟）**

**这 5 分钟里，文件一个字节都不会涨。** 看起来就像"卡死"。

> 一 kill 就全涌出来，是因为**正常退出会 flush 缓冲区** —— 这也反向证明了数据其实一直存在。

## 三、三种解法

```bash
# (1) 运行时：整个解释器无缓冲
python -u test.py

# (2) 写进脚本：单次 print 主动冲刷
print("test running!", flush=True)

# (3) 环境变量
env PYTHONUNBUFFERED=1 python test.py
nohup python test.py &            # 配合 export PYTHONUNBUFFERED=1 使用
```

| 方案 | 作用范围 | 原理 |
|---|---|---|
| `-u` | **整个解释器** | 全局关闭缓冲 |
| `flush=True` | **单次 print** | 缓冲区照旧，但每次写完主动冲刷 |
| `PYTHONUNBUFFERED` | 整个解释器 | 等价于 `-u` |

**目标相同，手段不同。** 有了 `flush=True`，就不需要 `-u` 了。

## 四、进阶问题：为什么 `tree /` 不需要 `-u` 也"实时"？

这是很多人会卡住的认知点。答案是：**`tree` 同样在块缓冲，只是它写得快。**

`-u` 是 **Python 独有**的选项 —— 而且 `tree -u` 是另一个完全不同的意思：

```bash
$ tree --help | grep '^  -u'
  -u            Displays file owner or UID number.     # 显示文件属主！
```

实测对照（全部输出到文件、都不加任何参数、各跑 3 秒）：

| 程序 | 速率 | 3 秒后写入 | 攒满 4096 字节需要 |
|---|---|---|---|
| 慢速 Python（每秒 1 行）| 14 B/s | **0 字节** | **292 秒** |
| 快速 Python（每 10ms 写 500B）| 50 KB/s | **144,288 字节** | 0.08 秒 |
| **`tree /`** | **45 KB/s** | **139,264 字节** | **0.10 秒** |

**看第 2 行和第 3 行 —— 数据几乎一样。它俩都是块缓冲。**

```text
缓冲区（4096 字节）
   |
tree /  :============================>  每秒塞 45KB  ->  每秒被挤爆 11 次  ->  看起来"实时"
Python  :| 每秒塞 14 字节  ->  要 292 秒才满  ->  看起来"卡死"
```

> **缓冲一直在。决定观感的不是"有没有缓冲"，而是"写入速率 vs 缓冲区大小"。**
> **写得快 = 缓冲区不停被挤爆 = 看起来实时；写得慢 = 几分钟才满一次 = 看起来卡死。**
> **`-u` / `flush=True` 就是专治"慢速写入"的。**

## 五、通用版"关缓冲"：stdbuf

`-u` 只属于 Python。任何命令想关缓冲，用 `stdbuf`：

```bash
stdbuf -o0 cmd     # 输出完全无缓冲（等价于 python -u）
stdbuf -oL cmd     # 行缓冲（每行立即 flush）
```

对 `tree` 这类高速输出的程序**完全没必要**，只会增加系统调用、跑得更慢。

## 六、结论与速查

```bash
# 后台跑 Python，日志要实时 —— 三选一
python -u test.py
print("...", flush=True)
env PYTHONUNBUFFERED=1 python test.py

# 日志为空时的排查顺序
ps -C python -o pid,user,etime,cmd    # (1) 进程还在吗
ls -l nohup.out                       # (2) 文件大小在涨吗（不涨 = 缓冲）
```

> **一句话：Python 输出到文件默认"攒够 4KB 才写"。慢速脚本必须加 `-u` 或 `flush=True`；
> 而像 `tree` 那种高速输出的程序，看着实时只是因为它把缓冲区不停挤爆了而已。**
