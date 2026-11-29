---
comments: true
giscusMapping: "og:title"
utterancesIssueTerm: "og:title"
title: "awk 与 sed 进阶笔记：BEGIN/END、$0 与进程、sed 否定与分组"
slug: "awk-sed-advanced-notes"
date: 2026-11-18
lastmod: 2026-11-18
draft: false
ShowToc: true
description: "BEGIN/END 到底跟谁走、没给文件参数为什么还在等输入、ps -ef | grep $0 的三个坑，以及 sed 的 ! 位置与反向引用上限。"
tags: ["Linux", "awk", "sed", "Shell", "正则"]
---

这篇解决六个具体的困惑：`BEGIN` 和 `END` 跟不跟记录走；`awk` 没给文件参数为什么还挂着等；`echo ""` 和 `printf ''` 差在哪；`ps -ef | grep $0` 为什么总被自己干扰；`sed` 的 `!` 写在地址左边为什么报错；反向引用能不能超过 9 个。

> 环境：Rocky Linux 9.8 与 AlmaLinux 9.8（GNU Awk 5.1.0 / GNU sed 4.8 / bash 5.1.8），结论均实测验证。

## 一、结论速览

- `BEGIN` 在输入处理开始之前执行，与输入无关。
- `END` 在输入处理结束（读到 EOF）之后执行，与输入有关。
- 没给文件参数不等于没有输入：awk 会去读标准输入。
- 取自己的 pid 用 `$$`，不要用 `ps -ef | grep $0`。
- `sed` 的 `!` 必须写在地址右边、命令左边。
- `sed` 的反向引用只有 `\1` 到 `\9`，最多 9 个。

## 二、awk 的固定执行顺序

1. `BEGIN`：读第一条记录之前，执行一次；
2. 主体 `模式{动作}`：每读一条记录执行一次；
3. `END`：全部输入处理完，执行一次。

主体依赖记录，`BEGIN` 和 `END` 都不依赖记录。所以没有输入时：`BEGIN` 照跑，主体一次都不跑，`END` 要等输入结束才跑。

## 三、没给文件参数，awk 为什么还在等

不给文件参数时，awk 不会跳过输入，而是**去读标准输入 stdin**。输入流什么时候结束，决定 `END` 什么时候执行：

```sh
awk 'BEGIN{print "B"} END{print "E"}'             # 终端里敲：B 立刻出，E 要等 Ctrl-D
printf "" | awk 'BEGIN{print "B"} END{print "E"}' # 管道关了 EOF 立刻到，两行一起出
{ sleep 5; } | awk 'BEGIN{print "B"} END{print "E"}' # 5 秒后才出 E
```

三种情形都没有文件参数，`END` 的时刻却完全不同 → **`END` 依赖的是“输入结束”，不是“有没有文件”**。

> 判据：把输入换成永不结束的（`sleep 100 |` 或 `tail -f`），`BEGIN` 照跑，`END` 永远不跑。
>
> 另外，只写 `BEGIN` 时 gawk 会直接退出、连输入都不读（实现层的优化），这一点不能拿来证明 `END` 独立。

## 四、“空”和“结束”是两件事

| 写法 | 数据量 | EOF 何时到 | END 何时跑 |
| --- | --- | --- | --- |
| `echo "" \| awk` | 1 条空记录，`NR=1` | 立即 | 立即 |
| `printf '' \| awk` | 0 字节，`NR=0` | 立即 | 立即 |
| `: > e; awk ... e` | 0 字节空文件 | 立即 | 立即 |
| `sleep 5 \| awk` | **0 字节** | **5 秒后** | **5 秒后** |
| 0 字节 FIFO，写端不关 | **0 字节** | 写端关闭时 | 写端关闭时 |

```sh
echo ""   | awk 'END{print "NR="NR}'   # NR=1  ← echo "" 送的是一条空记录
printf "" | awk 'END{print "NR="NR}'   # NR=0  ← 这才是零字节
```

**结论**：空管的是“有没有数据”，结束管的是“能不能触发 END”。空输入可以是“空且已结束”，也可以是“空但还没结束”。

## 五、`$0` 是什么，`ps -ef | grep $0` 的三个坑

`$0` 是当前 shell 或脚本自身的名字，也就是 `argv[0]`，**不是位置参数**（`$1`、`$2` 才是参数）。

| 场景 | `$0` |
| --- | --- |
| 脚本 `bash /tmp/a.sh` | `/tmp/a.sh` |
| 交互式登录 shell | **`-bash`**（带前导横线） |

- **坑 1 前导横线**：`grep -bash` 被拆成 `-b -a -s -h` 四个选项，一个 pattern 都没有 → 报 Usage，**退出码 2**，你会误以为“没找到进程”。
- **坑 2 自匹配**：`grep` 自己的命令行里就写着 `$0`，`ps` 必然把它列出来。
- **坑 3 子 shell 冒充**：`$( )` 的子 shell 不 exec，`/proc/PID/cmdline` 与脚本完全一样，**`grep -v grep` 也滤不掉**。

```sh
ps -ef | grep -- "$0" | grep -v grep   # 至少要写 -- 和 -v grep
ps -o pid=,args= -p $$                 # 查自己这个进程，最准
echo "pid: $$"                         # 脚本里记 pid 就用它
flock -n /tmp/x.lock -c 'cmd'          # 防重复运行，别去数进程
```

> `$$` 在主 shell 和子 shell 里都一样（实测都是 191）；`$BASHPID` 在子 shell 里会变（191 / 192）。

## 六、sed 的 `!` 写在哪里

语法是 `[地址][!]命令`，`!` 是地址的修饰，**必须在地址右边、命令左边**。

```sh
sed -n '1!p' file    # 除第 1 行外全部打印
sed -n '!1p' file    # 错：unknown command: `1'
```

除第一行的四种等价写法：

```sh
sed -n '1!p'   file
sed '1d'       file
sed -n '2,$p'  file
tail -n +2     file   # 日常最省事
```

常用取反：`/2/!p` 排除含 2 的行、`2,3!p` 排除区间、`$!p` 排除末行、`/^$/!p` 排除空行。

## 七、sed 不分大小写替换（`I` 标志）

在替换表达式末尾的标志串里加 `I`，与 `g` 并列，顺序随意。

```sh
sed 's/abc/XYZ/Ig'      file
sed -i.bak 's/abc/XYZ/Ig' file   # 就地改并留 .bak
sed 's/[Aa][Bb][Cc]/X/g' file    # BusyBox / 老版本没有 I，用字符类顶
sed 's/abc/\U&/Ig'      file     # GNU 扩展：匹配内容整体转大写
```

三个注意：`I` 是 GNU 扩展，BusyBox 和老版本不支持；`I` 只影响匹配，不影响替换文本的大小写；只对 ASCII 字母有意义，中文、数字、符号不受影响。

其他工具的等价写法：awk 用 `BEGIN{IGNORECASE=1}`；perl 用 `-pi -e` 配 `gi` 标志；单纯大小写转换用 `tr 'a-z' 'A-Z'`。

## 八、sed 分组替换与反向引用（上限 9 个）

| 模式 | 括号 | 引用 |
| --- | --- | --- |
| BRE（默认） | `\( \)` | `\1` `\2` |
| ERE（`-E` / `-r`） | `( )` | `\1` `\2` |

**上限 9**：只有 `\1` 到 `\9` 能引用。`\10` 不会被当成第 10 组，而是 `\1` 再加一个字符 `0`：

```sh
echo abcdefghij | sed -E 's/(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)/[\10]/'   # [a0]
```

实用例子：

```sh
# 年-月-日 → 日/月/年
echo "2026-11-18" | sed -E 's#([0-9]{4})-([0-9]{2})-([0-9]{2})#\3/\2/\1#'

# 拆字段
echo "name=admin;ip=10.0.0.1" | sed -E 's#name=([^;]*);ip=(.*)#用户:\1  IP:\2#'
```

**`&` 与 `\1` 的区别**：`&` 是整个匹配到的串，`\1` 是第 1 个括号里的内容。而**模式里**的 `\1` 是另一层含义——要求此处再次出现第 1 组匹配过的内容：

```sh
echo "this is is a test" | sed -E 's/\b([a-z]+) (\1)\b/\1/g'   # this is a test
```

## 九、速查

```sh
awk 'BEGIN{...} END{...}'                # 初始化 + 汇总
awk '{sum+=$1} END{print NR, sum}'       # 计数与求和
sed -n '1!p' / sed '1d' / tail -n +2     # 去掉首行
sed 's/abc/X/Ig'                         # 不分大小写替换
sed -E 's#([a-z]+)@([a-z.]+)#\2:\1#Ig'   # 交换邮箱两段
ps -o pid=,args= -p $$                    # 查自己这个进程
flock -n /tmp/x.lock -c 'cmd'             # 防重复运行
```

记住一句：括号负责“记住”，`\1` 负责“取出来用”；模式里是“要求重复”，替换串里是“填回去”，最多 9 个。
