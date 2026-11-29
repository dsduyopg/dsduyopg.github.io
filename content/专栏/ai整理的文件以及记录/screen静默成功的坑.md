---
comments: true
giscusMapping: "og:title"
utterancesIssueTerm: "og:title"
title: "一个减号的代价：GNU screen「静默成功」与嵌套的坑"
slug: "screen-silent-success"
date: 2026-10-01
lastmod: 2026-10-01
draft: false
ShowToc: true
description: "screen -ls 显示成功、实际会话没起来，或者嵌套调用被外层吞掉——差别就在一个减号，外加一条「别在 screen 里再开 screen」。"
tags: ["Linux", "screen", "终端"]
---

> **摘要**：在 screen 会话里敲 `screen`，屏幕"跳一下"却没有嵌套；想查会话列表敲了 `screen ls`，什么都不显示、还不报错。本文从这两个现象出发，讲清 GNU screen 的**会话/窗口模型**、`$STY` 环境变量的作用、socket 目录按 uid 隔离的规则，并给出一套"排错先核对命令原文"的方法。
>
> **适合人群**：Linux 初学者 / 运维 / WSL 用户 / 常用 screen、tmux 的同学
> **关键词**：GNU screen、WSL、Linux、终端复用、排错、$STY

**本文内容一览**

| 章节 | 你会得到什么 |
|---|---|
| 三、速查表 | 12 条常用命令 —— 赶时间只看这一段 |
| 四、坑一 | `screen ls` 与 `screen -ls` 的实测对比 |
| 五、坑二 | `$STY` 为什么让裸 `screen` 不嵌套 |
| 六、坑三 | 会话 ≠ 窗口、socket 目录按 uid 隔离 |
| 七、排错三步法 | 遇到问题先核对哪三样东西 |
| 八、安全提醒 | 别用 `pkill` 清 screen |
| 九、总结 | 一页表格复盘 |

---

## 一、前言：三个"见鬼"的现象

事情是这样的。我在 WSL 里的一个 screen 会话中，想再开一个"嵌套的 screen"：

1. 敲 `screen` → 屏幕**跳了一下**；
2. 再敲一次 → **又跳了一下**；
3. 按 `Ctrl+A d` 脱离，然后敲 `screen -ls` 想看看到底嵌套了几层 → **什么都没有**。

更迷惑的是：`screen ls` 这条命令**居然不报错**，退出码还是 0。

于是就有了本文。结论先放一句：

> **`screen -ls` 少写一个减号，就变成了语法完全合法、但含义完全相反的另一条命令。**

---

## 二、测试环境

| 项目 | 版本 |
|---|---|
| 发行版 | AlmaLinux 9.8（WSL2） |
| screen | GNU screen 4.08.00 (05-Feb-20) |
| shell | bash 5.x |

查看你的版本：

```bash
screen --version
```

---

## 三、太长不看：速查表

| 目的 | 正确命令 |
|---|---|
| **列出会话** | **`screen -ls`** 或 **`screen -list`** |
| 恢复/进入会话 | `screen -r 会话名` |
| 新建会话 | `screen -S 名字` |
| 强制新建会话（忽略 `$STY`） | `screen -m` |
| 会话里再开一个终端 | `Ctrl+A c` |
| 看窗口列表 | `Ctrl+A "` 或 `Ctrl+A w` |
| 切换窗口 | `Ctrl+A n` / `Ctrl+A p` / `Ctrl+A 0..9` |
| 脱离（detach） | `Ctrl+A d` |
| 关掉指定会话 | `screen -S 会话名 -X quit` |
| 清理已死会话 | `screen -wipe` |
| 从外面看某会话的窗口 | `screen -S 会话名 -Q windows` |

**三个高频坑（记住这三条就够）：**

1. `screen ls`（少减号）**不是列会话**，而是"执行 `ls` 命令"；
2. 会话里敲裸 `screen` **不会嵌套**，只在当前会话里加一个窗口；
3. `screen -ls` 为空 **≠ 会话没了**，先核对命令拼写和 uid。

---

## 四、坑一：`screen ls` 和 `screen -ls` 是两条命令

### 4.1 语法来源

`man screen` 的 SYNOPSIS 写得很清楚：

```
screen [ -options ] [ cmd [ args ] ]
```

也就是说：

- `-ls` / `-list` 落在 **options** 位置 → "列出会话"
- `ls` 落在 **cmd** 位置 → "开个窗口，帮我执行 `ls` 这个命令"

一个减号，一个是选项、一个是位置参数，**两者都是合法语法**。

### 4.2 实测：三条命令的对比

```console
$ screen ls
ESC[?1049h ...                 <- 进入备用屏幕（"跳一下"）
[screen 0: ls]                 <- 窗口标题：正在运行 ls
arch-linux-concurrency-map.md  shell-precedence-lookup.md
...                            <- 真的打印了一份目录列表
[screen is terminating]        <- ls 执行完，窗口/会话立刻销毁
[退出码=0]
```

```console
$ screen lsx
[screen 0: lsx]
Cannot exec 'lsx': No such file or directory
[退出码=0]
```

```console
$ screen -zz
Use: screen [-opts] [cmd [args]]
...（打印全部选项）...
Error: Unknown option -zz
[退出码=1]
```

### 4.3 为什么 `screen ls` "闪一下就没了"

| 命令 | screen 的理解 | 有没有报错 | 退出码 |
|---|---|---|---|
| `screen -ls` | 列出会话 | 否（有输出） | 0 |
| `screen ls` | **执行命令 `ls`** | **否**（`ls` 是存在的合法命令） | 0 |
| `screen lsx` | 执行命令 `lsx` | 窗口内提示 `Cannot exec` | 0 |
| `screen -zz` | 非法选项 | ✅ 真报错 | 1 |

原因有两点：

1. **它是合法命令，`ls` 存在且执行成功** —— 所以 shell 层面不可能报错。只有"选项写错"或"命令不存在"才会报错。
2. screen 用**备用屏幕（alternate screen）**接管终端：进去 → 执行 `ls` → 立刻退出 → **把屏幕还原**。列表刚打出来就被还原掉了，所以你只看到"闪一下"。同时那个临时窗口/会话随 `ls` 结束而被销毁，`screen -ls` 里自然永远找不到它。

> **教训**：不报错 ≠ 做对了。`screen ls` 是典型的"静默成功但做错事"。

---

## 五、坑二：会话里敲裸 `screen` 不会嵌套

### 5.1 `$STY` 才是关键

在 screen 会话内部，环境变量 `$STY` 会被设置，形如：

```bash
STY=1234.pts-0.myhost
```

此时敲**裸 `screen`（不带参数）**，screen 不会再起一个会话，而是把请求交给 `$STY` 指向的窗口管理器，让它**在当前会话里新建一个窗口**并切过去。

`man screen` 原文：

> This will not run another copy of screen, but will instead supply the command name and its arguments to the window manager (specified in the `$STY` environment variable) who will use it to create the new window.

### 5.2 实测：窗口数在涨，会话数不变

在一个会话的窗口里连续敲裸 `screen`：

| 操作 | 该会话窗口数 | `screen -ls` 里的会话数 |
|---|---|---|
| 初始 | 1 | 1 |
| 敲一次 `screen` | **2** | 1（不变） |
| 再敲一次 | **3** | 1（不变） |

所以"屏幕跳一下"= 切到了新窗口（等价于 `Ctrl+A c`），**根本没嵌套**。

### 5.3 想真嵌套，得显式指定

```bash
screen -S 新名字      # 会话内也有效，会真的多出一个会话
screen -m             # 忽略 $STY，强制新建会话
```

`screen -m` 的官方说明：

> causes screen to ignore the $STY environment variable. With "screen -m" creation of a new session is enforced, regardless whether screen is called from within another screen session or not.

> 补充：一般**不建议**嵌套 screen。prefix 键（`Ctrl+A`）会打架，还容易忘记自己在第几层。要多个终端，用窗口（`Ctrl+A c`）就够了。

---

## 六、坑三：`screen -ls` 为空 ≠ 会话没了

### 6.1 会话 ≠ 窗口

```
screen 会话 (session)   —— 对应 /run/screen/S-uid/ 下的一个 socket
├── 窗口 0 (window)     —— 一个 pty + 一个 shell
├── 窗口 1
└── 窗口 2
```

**`screen -ls` 只列会话，不列窗口。** 这是"加了半天窗口却看不出变化"的根本原因。

想看窗口：

- 在会话里按 `Ctrl+A "` 或 `Ctrl+A w`
- 从外面看：`screen -S 会话名 -Q windows`

另外，`screen -ls` 显示 **Detached 只代表脱离了终端，不代表进程退出**，会话还在后台跑。

### 6.2 socket 目录按 uid 隔离

会话记录在：

```bash
/run/screen/S-root/     # uid 0 建的
/run/screen/S-admin/    # uid 1000 建的
```

screen 用的是**真实 uid**（`getpwuid`），**根本不看 `$USER` / `$LOGNAME`**。

实测四种方式各建一个会话：

| 建会话方式 | uid | `$USER` | socket 实际落在 |
|---|---|---|---|
| `su root -c 'screen -dmS p1'`（不带 `-`） | 0 | admin | `/run/screen/S-root/p1` |
| `su - root -c 'screen -dmS p2'`（登录式） | 0 | root | `/run/screen/S-root/p2` |
| `USER=admin LOGNAME=admin screen -dmS p3`（伪装 `$USER`） | 0 | admin | `/run/screen/S-root/p3` |
| `su - admin -c 'screen -dmS padmin'` | **1000** | admin | `/run/screen/S-admin/padmin` |

**要点：**

- `su` 和 `su -` **都得到 uid 0**，**都写 `S-root`** → 对 `screen -ls` 能看到什么**没有任何影响**。
- 只有**还没 `su` 的普通用户 shell**（uid=1000）才会落到 `S-admin`。
- 用不同用户跑 `screen -ls`，看到的是**两套互不相干的列表** —— 这会造成"我明明有会话，却显示什么都没有"的错觉。

### 6.3 顺带澄清：`su` 和 `su -` 的区别

| | `su`（不带 `-`） | `su -`（登录式） |
|---|---|---|
| uid | 0 | 0 |
| `USER` / `LOGNAME` | **保留原用户** | 变成 root |
| `HOME` | /root | /root |
| 当前目录 | 继承原来的 | 变成 `/root` |
| `PATH` | 继承（可能带 Windows 路径） | 重置为 root 标准 PATH |
| 读 `/etc/profile`、`~/.bash_profile` | 否 | 是 |
| **screen 用哪个目录** | **S-root** | **S-root**（一样） |

> 常见错觉：`echo $USER` 显示 `admin`，就以为自己不是 root。
> 其实看 `id -u` 是 0 就够了 —— screen 只认 uid。

---

## 七、排错三步法：先核对事实，再解释现象

遇到"看不到 screen 会话"，**先对齐这三样东西**，别急着凭现象猜原因：

```bash
id                               # 我是谁（看 uid）
history | grep -n screen | tail  # 我到底敲了什么（看命令原文！）
screen -list                     # 实际的输出
```

实用小技巧：

```bash
screen -list | cat               # 避免输出一闪而过
```

我这次最大的弯路，就是**先拿"身份不同"编了一个听起来很通顺的故事**，却把最直接的事实（历史里那条少减号的命令）放到最后才看。**通顺的解释，不等于正确的解释。**

---

## 八、安全提醒：别用 pkill 清 screen

清理会话时，**不要**用这种模糊匹配：

```bash
pkill -f screen      # ❌ 危险
pkill -f SCREEN      # ❌ 危险
```

原因：

- 它可能匹配到**你自己的命令行**（命令行里含 `screen` 字样）而把自己杀掉；
- 也可能连带杀掉别人正在跑的会话。

**正确做法**：按精确名字逐个退，最后清死 socket：

```bash
screen -S 1234.pts-0.myhost -X quit
screen -S 2345.pts-0.myhost -X quit
screen -wipe
```

想确认某个会话里有没有正在跑的任务：

```bash
ps -eo pid,ppid,tty,stat,cmd | awk '$2==<SCREEN进程的PID>'
```

输出如果全是 `bash`，说明只是空闲 shell，清掉不丢东西。

---

## 九、总结

| 现象 | 真正原因 |
|---|---|
| 敲 `screen` 屏幕"跳一下" | 切到了新建的窗口 / 临时会话（备用屏幕切换） |
| 反复跳但会话数不增加 | 会话内裸 `screen` 只在当前会话里**加窗口** |
| `screen -ls` 什么都没有 | 实际敲的是 `screen ls`（少减号），执行的是 `ls` 命令 |
| `screen ls` 不报错 | 它是合法语法，且 `ls` 存在、退出码 0 |
| `screen -ls` 为空 | 先查命令拼写；再查 uid（`S-root` / `S-admin` 是两套） |

**记住这一句就够了：**

```bash
screen -ls      # 或 screen -list  → 列出会话   ✅
screen ls                         # 执行 ls 命令 ❌
```

**最后一句感想**：排查问题最贵的成本，往往不是知识不够，而是**过早相信了一个通顺的猜测**。当现象解释不通时，回到最原始的证据 —— `history` 里你到底敲了什么。

---

*如果这篇文章帮你少走一个弯路，欢迎点赞收藏；有不同看法也欢迎评论区交流。*
