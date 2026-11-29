---
comments: true
giscusMapping: "og:title"
utterancesIssueTerm: "og:title"
title: "在 shell 里嵌 expect，脚本一跑就闪退——一次踩坑复盘"
slug: "expect-nested-flash-exit"
date: 2026-11-25
lastmod: 2026-11-25
draft: false
ShowToc: true
description: "把 expect 用定界符塞进 bash 脚本，切用户时脚本一闪就退回原提示符。问题不在 expect，在标准输入和伪终端，拆成两个文件才治本。"
tags: ["Linux", "Shell", "expect", "踩坑"]
---

这段时间在写一个自动切用户的脚本：读账号表，选一个用户，`su` 过去，然后留在那儿接着干活。要输密码，就得靠 expect 自动应答。

一开始图省事，直接把 expect 代码用定界符塞进 bash 脚本里，一个文件搞定，看着挺利索。跑起来也确实像回事——密码自动填了，用户也切过去了，提示符都打出来了。

然后它闪了一下，跳回原来的用户。两个提示符挤在同一行：

```
[zjl2@WIN ~]$ [admin@WIN ~]$
```

没有任何报错，退出码还是 0。这就是最坑的地方，它连一句"我失败了"都不说，让你以为是自己逻辑写错了，在那反复调 `su` 的参数。

---

## 问题不在 expect，在"键盘"

折腾了半天才想明白，这事儿跟 su、跟密码、跟参数都没关系，问题出在**键盘被借走了，而且没还回来**。

`expect << EOF` 这种写法，本质上是把这段 Tcl 当成 expect 的标准输入喂进去。你在命令行里敲 `cmd < 文件`，程序从文件读输入——here-doc 就是同一个道理，只不过那个"文件"是临时拼出来的。

于是 expect 一行行读完脚本，读到最后一个 `EOF`，它的标准输入就停在文件末尾了。**这时候的 fd 0 已经不是你的键盘了，是一个读到头的临时管道。**

前面的 `spawn`、`send` 为什么都没事？因为它们操作的是 expect 自己开的那个伪终端（pty），跟 fd 0 没关系，密码照样能送进去。

出事的是最后那句 `interact`。它的职责就一句话：**把键盘交给远端 shell，让用户接着敲命令。**

它去读 fd 0，读到的是文件末尾。

对远端那个 bash 来说，标准输入读到 EOF，意思就是**你按了一下 Ctrl-D**。

于是一路连锁：远端 bash 收到 Ctrl-D → 退出 → `su` 跟着退出 → 伪终端关闭 → expect 结束 → 你回到外层 shell。

所以你看到的是"成功登进去了，然后立刻被踢出来"。不是失败，是**成功之后立刻断开**，所以它不报错。

---

## 我拿两种写法对着跑了一遍

光讲道理容易虚，我在 WSL 里做了个最小对照。同样一段逻辑：spawn 一个 bash，发一句 `echo hello`，然后 `interact` 交给键盘。唯一区别是 expect 从哪儿读脚本。

**A：写在 sh 里，用定界符**

```bash
#!/bin/bash
echo "A: start"
expect << 'EOF'
spawn bash
sleep 0.3
send "echo hello\r"
expect "hello"
interact
puts "A: interact returned immediately"
EOF
echo "A: end"
```

跑出来的样子：

```
A: start
spawn bash
[admin@WIN doubao]$ echo hello
hello
[admin@WIN doubao]$ error writing "stdout": bad file number
A: end
```

整个过程零点几秒就跑完了。`interact` 一进去就返回，紧接着伪终端已经被关掉，expect 连下一句 `puts` 都写不出来（stdout 也废了）。这就是你脚本里那种"闪退"。

**B：单独写成 .exp 文件**

```tcl
#!/usr/bin/expect -f
puts "B: start"
spawn bash
sleep 0.3
send "echo hello\r"
expect "hello"
interact
puts "B: interact returned"
```

同样的逻辑，跑出来是这样：

```
B: start
spawn bash
[admin@WIN doubao]$ echo hello
hello
[admin@WIN doubao]$ 
Session terminated, killing shell... ...killed.
```

它一直停在那儿等键盘，光标老老实实闪，直到我 10 秒后手动把它杀掉。

**一模一样的代码，只差"expect 从哪儿读脚本"，行为完全相反。** 这就把锅确认死了。

---

## 改法：拆成两个文件

想通了就很简单，别让脚本和键盘抢同一个输入口：

- bash 脚本管流程：读配置、选人、校验、拼参数；
- expect 脚本管交互：spawn、应答密码、interact；
- 需要交互的时候，像调用一个函数那样把它调起来。

`expect.sh` 干这些事：

```bash
#!/bin/bash
dir=$(cd "$(dirname "$0")" && pwd)
USERS="$dir/user.txt"

# 按冒号切出用户名和密码，顺手去掉 Windows 的 \r
mapfile -t names < <(cut -d: -f1 "$USERS" | tr -d '\r')
mapfile -t passes < <(cut -d: -f2- "$USERS" | tr -d '\r')

# 打印菜单、read 选编号、校验范围……略

su_user="${names[$idx]}"
su_pass="${passes[$idx]}"

# 关键就这一行：-f 表示从文件读脚本，键盘还在你手里
SU_USER="$su_user" SU_PASS="$su_pass" expect -f "$dir/login.exp"
```

`login.exp` 只管把密码送进去，然后把终端交出来：

```tcl
#!/usr/bin/expect -f
set timeout 20

if {![info exists env(SU_USER)]} {
    puts "没有收到 SU_USER 环境变量"
    exit 1
}

set su_user $env(SU_USER)
if {[info exists env(SU_PASS)]} {
    set su_pass $env(SU_PASS)
    unset env(SU_PASS)   ;# 用完就从环境里抹掉
} else {
    set su_pass ""
}

spawn su - $su_user

expect {
    -re "(?i)(password|密码)" { send "$su_pass\r" }
    eof {
        puts "切换失败：还没出现密码提示就结束了"
        exit 1
    }
}

interact
```

密码用环境变量传，不要写成 `expect -f login.exp "$user" "$pass"`——命令行参数在 `ps` 里是明文，旁边有人的话一眼就看见了。

改完之后，切换完用户，终端稳稳留在我手里，可以继续敲命令，不再跳回来。

---

## 顺带说个容易搞混的点

`interact` 和 `expect eof` 别混用，看你想要什么：

- **还想接着在远端敲命令** → `interact`，而且脚本必须是独立文件；
- **只是跑完一条命令就走**（`ssh-copy-id`、批量推公钥这类）→ 用 `expect eof` 等它把输出吐完正常收尾，别用 `interact`。

有意思的是，第二种场景用 here-doc 其实也能跑通，因为压根不需要 `interact`，没人跟键盘抢东西。所以真正出问题的不是定界符本身，**是"交互"这个需求碰上被占用的输入口**。这也是为什么有些人用 here-doc 用了很久没出事，一加 `interact` 就翻车。

至于 `spawn`、`expect`、`send`、`interact` 这四个词的分工，一句话带过：spawn 在一个伪终端里拉起目标程序，expect 盯着屏幕等关键字，send 把应答敲进去，interact 把终端还给人。

---

## 记一条能背下来的结论

**here-doc 借走了键盘，`interact` 就再也拿不回来了。**

想让 expect 帮你输完密码还能接着干活，就让它从独立文件读脚本，把键盘留给你自己。

（本文的对照实验在 WSL 里实跑过，AlmaLinux 9 + expect 5.45.4，现象可复现。）
