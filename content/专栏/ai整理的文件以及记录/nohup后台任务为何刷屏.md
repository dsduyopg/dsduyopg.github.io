---
comments: true
giscusMapping: "og:title"
utterancesIssueTerm: "og:title"
title: "nohup cmd & 之后敲 bg 还在刷屏？90% 的人找错了元凶"
slug: "nohup-background-still-flooding"
date: 2026-10-03
lastmod: 2026-10-03
draft: false
ShowToc: true
description: "nohup 已经重定向了输出、任务也放后台了，作业控制一用还是往终端刷——真正的原因在作业控制与终端会话，不在 nohup。"
tags: ["Linux", "Shell", "nohup", "作业控制"]
---

> **摘要**：很多人以为 `nohup` 会把输出"藏起来"，结果敲完 `bg` 屏幕还是疯狂滚动，于是认定是 nohup 的锅。本文用一组真实 pty 对照实验证明：**`nohup ... &` 之后敲 `fg`/`bg` 在原理上不可能刷屏**，真正的元凶是你顺手敲的那条 `tail -f` —— 以及 `bg` 为什么永远止不住它。
>
> **适合人群**：Linux 初学者 / 运维 / WSL 用户 / 在后台跑过脚本的同学
> **关键词**：nohup、bg、fg、tail -f、后台任务、刷屏、Linux 排错

---

## 一、现象：nohup 了，为什么还刷屏？

场景是这样的：

```bash
nohup tree / &        # 想让它后台安静地跑
# ...过了一会儿想把输出"看清楚"，敲了 fg
fg
# 屏幕开始疯狂滚动，按 Ctrl+Z 停了，再敲 bg —— 又开始刷！
```

于是得出结论："`nohup` 没用，`bg` 之后它就往屏幕上泼。"

**这个结论是错的。** 下面用实验打脸。

## 二、先记住三个事实

**事实一：`&` 只是把进程放到后台，不改变 stdout。**
进程的输出目标在**启动那一刻**就定死了，之后不会自己变。

**事实二：`nohup` 会把 stdout 重定向到 `nohup.out`（当 stdout 是终端时）。**
所以 `nohup ... &` 的输出是进文件的，**屏幕上什么都看不到**。

**事实三：`bg` / `fg` 只切换"前台还是后台"，从不改变 stdout 指向。**

> 一句话：**输出的去向由 fd 决定，前台/后台的切换动不了它。**

## 三、对照实验（真实 pty）

写一个每 0.1 秒打印一行、共打印 30 行的脚本，在真实 pty 里跑两组对照：

```bash
# 实验 A：nohup 启动，然后 fg
script -qec 'cd /tmp/t && nohup ./gen.sh & sleep 0.3; fg %1; wait' /dev/null > ptyA.txt

# 实验 B：不加 nohup，然后 fg
script -qec 'cd /tmp/t && ./gen.sh & sleep 0.3; fg %1; wait' /dev/null > ptyB.txt
```

结果：

| 实验 | 屏幕上出现的行数 | 文件里的行数 |
|---|---|---|
| **A：`nohup gen.sh &` → `fg`** | **0 行** | `nohup.out` 里 **30 行** |
| **B：`gen.sh &`（不加 nohup）→ `fg`** | **30 行（刷屏）** | — |

实验 A 的屏幕上**只有这两行**：

```text
nohup: ignoring input and appending output to 'nohup.out'
nohup /tmp/t/gen.sh          <- 这是 fg 打印的作业名，不是程序输出
```

**结论：`nohup ... &` 之后敲 `fg`，在原理上不可能刷屏。**

## 四、那真凶是谁？——你顺手敲的 `tail -f`

这是我在这台机器上实际抓到的现场：

```text
PID 583  tree /               stdout -> /root/nohup.out     <- 安静写文件，0 字节上屏
PID 586  tail -f nohup.out    stdout -> /dev/pts/2（终端）  STAT = S+（前台）  <- 刷屏真凶
```

完整因果链：

```bash
nohup tree / &        # (1) tree 输出被 nohup 关进 nohup.out -> 屏幕安静
tail -f nohup.out     # (2) 你想看进度 -> tail 的 stdout 就是终端
                      #     而 tree 每秒往文件写 45KB -> 每来一行都打到屏幕 -> 刷屏
Ctrl+Z                # (3) tail 暂停 -> 刷屏停
bg                    # (4) tail 回到后台……stdout 还是 pts/2 -> 继续刷屏！
```

**`nohup` 保护的是它自己启动的那条命令。你后面手动敲的 `tail -f`，不受任何保护。**

这也是为什么很多人觉得"明明 nohup 了还是刷屏"——**刷屏的从来不是被 nohup 的那个进程。**

## 五、隐藏陷阱：裸 `fg` 拉起的不是你想的那个

`fg` 不带参数时，拉起的是**"当前作业"**——即 `jobs` 里带 `+` 号的那个，也就是**最近一次启动或被 Ctrl+Z 停止的作业**。

```bash
nohup tree / &        # 作业[1]
tail -f nohup.out     # 作业[2]  <- 这个成了"当前作业 +"
Ctrl+Z
fg                    # <- 拉起的是作业[2] = tail！不是 tree
```

**你以为 `fg` 拉起了 tree，其实它拉起了 tail。**

正确姿势：永远明确写作业号。

```bash
jobs -l        # 先看！+ 号是当前作业，裸 fg 拉的就是它
fg %1          # 想拉哪个就写哪个
kill %2        # 想杀哪个也写明
```

## 六、正确做法

```bash
# (1) 想让输出安静，必须在【启动时】重定向
nohup cmd > /var/log/cmd.log 2>&1 &

# (2) 想看进度，别直接 tail -f 一个正在被狂写的文件
tail -f /var/log/cmd.log | head -20            # 看 20 行自动停
watch -n 2 'ls -lh /var/log/cmd.log'           # 只看大小，不刷内容
less +F /var/log/cmd.log                       # 跟随模式，随时 Ctrl+C 退出
```

## 七、结论

> **`bg` 只改"前台还是后台"，永远止不住刷屏。**
> **`nohup` 输出进 `nohup.out`，本身不会刷屏。**
> **真正刷屏的，是你为了"看输出"而敲的 `tail -f`。**
>
> **想让输出安静 —— 启动时重定向；想看输出 —— 用不会刷屏的姿势看。**
