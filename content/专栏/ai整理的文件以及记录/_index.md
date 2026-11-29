---
title: "AI 整理的笔记：awk / sed / tar / Docker 与日志分析"
description: "把平时零散记下的 Linux 命令笔记整理成篇：awk 与 sed、tar 打包、Docker 网络、grep 正则实战，每条结论都带实测输出。"
draft: false
---

这里放的是我平时用 AI 整理、又自己逐条跑过一遍的命令笔记。写作原则就一条：**每个结论都要有实测输出**，不写“应该可以”这种话。

## 收录的文章

- [awk 分隔符笔记]({{< relref "/专栏/ai整理的文件以及记录/awk分隔符笔记.md" >}})：FS / OFS / RS / ORS 两两成对，OFS 到底什么时候才生效
- [awk 与 sed 进阶]({{< relref "/专栏/ai整理的文件以及记录/awk与sed进阶笔记.md" >}})：BEGIN/END 跟谁走、`$0` 与进程排查、sed 的取反与反向引用
- [grep / sed 正则实战]({{< relref "/专栏/ai整理的文件以及记录/grep与sed正则实战备忘.md" >}})：/etc/passwd 分词统计，五层坑逐个拆
- [grep 实战练习]({{< relref "/专栏/ai整理的文件以及记录/grep练习/_index.md" >}})：20 道题 + 答案，自带可重建的练习数据
- [nginx 访问日志分析速查]({{< relref "/专栏/ai整理的文件以及记录/nginx访问日志分析速查.md" >}})：1 万行日志的 12 道练习
- [tar 打包笔记]({{< relref "/专栏/ai整理的文件以及记录/tar打包笔记.md" >}})：选项区、`-C`、`find` 配合的实测坑
- [Docker 容器网络与网桥]({{< relref "/专栏/ai整理的文件以及记录/docker容器网络与网桥笔记.md" >}})：docker0、veth 与五段通信过程
- [psutil 磁盘分区]({{< relref "/专栏/ai整理的文件以及记录/psutil循环流程笔记.md" >}})：循环取值流程
- [expect 嵌套踩坑]({{< relref "/专栏/ai整理的文件以及记录/expect脚本嵌套闪退踩坑复盘.md" >}})：脚本一闪就退出的真相

> 这些笔记原本是发给自己的速查稿，整理上站时保留了“先给结论、再给实测、最后给坑”的顺序，方便直接抄命令。


