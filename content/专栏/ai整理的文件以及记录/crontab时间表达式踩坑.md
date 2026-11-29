---
comments: true
giscusMapping: "og:title"
utterancesIssueTerm: "og:title"
title: "crontab 报 bad minute：0/10 和 */10 到底差在哪"
slug: "crontab-bad-minute"
date: 2026-10-03
lastmod: 2026-10-03
draft: false
ShowToc: true
description: "把每 10 分钟写成 0/10 就报错，换成 */10 就好了——cron 的步进语法只认星号打头，这中间的差别值得说清楚。"
tags: ["Linux", "crontab", "定时任务"]
---

> **摘要**：写 cron 时想表达"每 10 分钟"，很多人会写 `0/10`，结果 `crontab -e` 保存时报 `bad minute`。本文从 `man 5 crontab` 的语法规定讲清 **为什么单个数不能跟步长**，给出 7 种写法的实测结果，并记录一次真实踩坑：某培训讲义的需求答案就是 `0/10`，在讲义自己的实验机上都装不上。
>
> **适合人群**：Linux 初学者 / 运维 / 正在学 crontab 的同学
> **关键词**：crontab、cron、bad minute、步长、Quartz、定时任务

---

## 一、报错现场

```text
$ crontab -e
"/tmp/crontab.mb6cA8":1: bad minute
Invalid crontab file, can't install.
Do you want to retry the same edit? (Y/N)
```

你写的第 1 行是：

```cron
0/10 2 1,5,15 * *
```

**"每 10 分钟"的意图完全正确，但语法不被接受。**

## 二、正解：把 `0/10` 改成 `*/10`

```cron
0/10 2 1,5,15 * *      X  bad minute
*/10 2 1,5,15 * *      O  正确
```

两者**触发时刻完全相同**（0、10、20、30、40、50 分），区别只在**解析器认不认这个写法**。

## 三、为什么？看官方语法规定

```bash
$ man 5 crontab
Step values can be used in conjunction with ranges...
Step values are also permitted after an asterisk, so if specifying a job to be run
every two hours, you can use "*/2".
```

翻译：**步长 `/N` 只能跟在"范围"或"星号"后面。**

cron 字段的语法只有这几种形式：

```text
字段 := "*" | "*/步长" | 范围 | 范围"/步长" | 逗号列表
范围 := 数字 | 数字"-"数字
```

关键点：**斜杠后面可以跟 `*` 或"范围"，但不能直接跟一个单独的数字。**

```text
*/10       OK   通配符 + 步长
0-59/10    OK   范围   + 步长
0/10       X    单个数 + 步长   <- 语法里没有这一条
```

## 四、实测：7 种写法全测一遍

环境：cronie 1.5.7（CentOS Stream 9 与 AlmaLinux 9 结果一致）

| 写法 | 结果 |
|---|---|
| `0/10` | **X bad minute** |
| `5/10` | **X bad minute** |
| `*/10` | O 接受 |
| `0-59/10` | O 接受 |
| `0-59/15` | O 接受 |
| `0,10,20,30,40,50` | O 接受 |
| `*/5` | O 接受 |

想表达"**从 5 分开始、每 10 分钟**"（5、15、25、35、45、55），要用范围：

```cron
5-59/10 * * * * /path/to/cmd
```

## 五、`0/10` 这种写法是从哪来的？

**它来自别的调度器**，被很多人顺手带进了 Linux cron：

| 调度器 | `0/10` 合法吗 |
|---|---|
| **Linux cron（cronie / Vixie）** | **X 不合法** |
| Quartz（Java）| O 合法 |
| systemd timer（`OnCalendar=*:0/10`）| O 合法 |

所以看到教程里写 `0/10`，先确认它讲的是哪个调度器。

## 六、真实踩坑：讲义错了

某培训讲义的需求是：

> **需求五：每月的 1,5,15 这三天凌晨 2 点钟每隔 10 分钟执行**
> 答案：`0/10 2 1,5,15 * *`

实测结果：

```text
0/10 2 1,5,15 * * ...   ->  退出码=1   "bad minute"
*/10 2 1,5,15 * * ...   ->  退出码=0   安装成功
```

**在讲义自己的实验机（CentOS Stream 9）上都装不上。** 这不是环境差异，是讲义把 Quartz 的语法误当成了 Linux cron 语法。

**正确写法：**

```cron
*/10 2 1,5,15 * *
```

触发时刻：02:00 / 02:10 / 02:20 / 02:30 / 02:40 / 02:50

> **经验：讲义、教程、博客都不等于真理 —— 拿不准就在真实环境里验一遍，机器才是裁判。**

## 七、速查表

| 需求 | 写法 |
|---|---|
| 每 10 分钟 | `*/10 * * * *` |
| 从 5 分开始每 10 分钟 | `5-59/10 * * * *` |
| 每 15 分钟 | `*/15 * * * *` |
| 每小时 | `0 * * * *` |
| 每天凌晨 2 点 | `0 2 * * *` |
| 每月 1、5、15 日凌晨 2 点每 10 分钟 | `*/10 2 1,5,15 * *` |

```bash
crontab -l                    # 查看当前 crontab
systemctl is-active crond     # 服务状态
journalctl -u crond -f        # 执行日志
```
