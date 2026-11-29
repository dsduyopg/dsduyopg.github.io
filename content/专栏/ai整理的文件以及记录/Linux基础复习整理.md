---
comments: true
giscusMapping: "og:title"
utterancesIssueTerm: "og:title"
title: "Linux 基础复习整理：用户、权限、磁盘、进程一页通"
slug: "linux-basics-review"
date: 2026-11-09
lastmod: 2026-11-09
draft: false
ShowToc: true
description: "培训班的 Linux 基础复习稿，按用户与组、权限、磁盘、进程、网络分块整理成表格，方便面试前快速过一遍。"
tags: ["Linux", "基础", "复习"]
---

> **来源**：`笔记心得/20260922`、`20260923`、`20260924` 三份对话笔记的整理、去重与重排。
> **说明**：本文是**新增**的复习版，三份原文件未作任何修改。
> **用法**：每节开头是「一句话结论」，忘了细节再看下面的表格和示例；文末有速查表和自测题。

## 目录

1. 先背下来：四条 I/O 口诀
2. 用户与用户组管理
3. 登录 Shell 与系统账号
4. 文件与目录操作（mv / rm / find / tar）
5. 重定向、管道与 I/O 模型
6. sed 精讲
7. awk 与 grep 速用
8. Shell 文本生成技巧
9. 危险命令与避坑清单
10. 速查表
11. 自测题

---

## 1. 先背下来：四条 I/O 口诀

| 我想做的事            | 用什么            | 例子                                            |
| ---------------- | -------------- | --------------------------------------------- |
| 把命令结果**存成文件**    | 重定向 `>` / `>>` | `find / -size +100M -type f > list.txt`       |
| 把命令结果**传给下一个命令** | 管道 `\|`        | `find /tmp -type f \| grep log`               |
| 把命令结果**当成参数**    | 命令替换 `$()`     | `rm -f $(ls *.tmp)`                           |
| **边看屏幕边存文件**     | `tee`          | `find /tmp -type f \| tee list.txt`           |
| 把管道内容**变成参数**    | `xargs`        | `find /tmp -type f -print0 \| xargs -0 rm -f` |

> 一句话：**管道传「流」，重定向写「文件」，`$()` 当「参数」，`tee` 两头都要，`xargs` 流变参数。**

---

## 2. 用户与用户组管理

**一句话结论**：一个用户 = 1 个主组 + N 个附加组 + 1 个 UID；一个组有 1 个 GID。

### 2.1 创建用户

| 需求          | 命令                                  | 说明                               |
| ----------- | ----------------------------------- | -------------------------------- |
| 创建普通用户并建家目录 | `useradd -m alice`                  | CentOS/RHEL 默认**不**建家目录，必须加 `-m` |
| 创建系统账号      | `useradd -r mysql`                  | UID < 1000，默认不建家目录/邮件池，密码锁定      |
| 禁止登录        | `useradd -s /sbin/nologin name`     | 只改「能不能登录」，不改变账号类型                |
| 服务账号标准写法    | `useradd -r -s /sbin/nologin mysql` | 系统账号 + 禁止登录，最规范                  |

### 2.2 修改用户

| 需求            | 命令                       | 坑                                             |
| ------------- | ------------------------ | --------------------------------------------- |
| 把用户**追加**到附加组 | `usermod -aG group user` | `-a`（append）必须与 `-G` 一起用；漏了 `-a` 会**覆盖**原有附加组 |
| 修改主组          | `usermod -g group user`  | 主组只能有一个                                       |

### 2.3 删除用户

`userdel -r charlie` 的行为：

- 删除用户；
- 因为 `-r`，同时删除家目录和邮件池；
- 如果存在与用户同名的组、该组是用户**主组**、且组内没有其他成员 → **连组一起删**；
- 如果之前用 `usermod -g` 改过主组，同名组不再是主组 → userdel **不会**自动删它（防止误删关联服务/文件）。

### 2.4 常见故障：家目录属主是 root

新建用户后 `ls -l /home` 发现 `/home/tianqi` 属于 `root`，常见原因：

1. **先 `mkdir /home/tianqi` 再 `useradd tianqi`**：useradd 发现目录已存在，不会改属主/权限。
2. 用了 `-M` 或 `/etc/login.defs` 里 `CREATE_HOME no`，之后手动 mkdir 却忘了 `chown` + `chmod`。
3. 自动化工具（Ansible 等）配置写错，或有人手动 `chown root:root`。
4. 把独立分区挂到 `/home/tianqi` 后忘了改属主。

修复：

```bash
chown -R user:user /home/user
chmod 700 /home/user
```

---

## 3. 登录 Shell 与系统账号

**一句话结论**：`-r` 管「账号类型」，`-s` 管「能不能登录」，两者不重复；服务账号建议 `-r -s /sbin/nologin`。

### 3.1 `/sbin/nologin` 到底限制了啥

Shell 本质是个程序：

- `/bin/bash`：登录后陪你敲命令，可交互、可执行脚本；
- `/sbin/nologin`：一登录就退出，**拒绝人类登录**。

但设置 nologin 的服务账号**依然可以**：

- 以后台进程身份运行（如 `mysqld`）；
- `sudo -u mysql /path/script.sh` 执行脚本；
- `crontab -u mysql -e` 配置定时任务。

一句话：**`-s /sbin/nologin` 拒绝人类登录，不影响系统调用它跑后台任务/脚本。**

### 3.2 省略 `-s` 时默认是什么

默认不是写死的，由 `/etc/default/useradd` 的 `SHELL=` 决定，用 `useradd -D` 查看：

```text
GROUP=100
HOME=/home
INACTIVE=-1
EXPIRE=
SHELL=/bin/bash   <-- 默认 shell
SKEL=/etc/skel
CREATE_MAIL_SPOOL=yes
```

| 场景                               | 默认 shell            |
| -------------------------------- | ------------------- |
| CentOS/RHEL `useradd`            | `/bin/bash`         |
| Ubuntu/Debian `useradd`          | 通常 `/bin/sh`        |
| Ubuntu/Debian `adduser`（普通）      | `/bin/bash`（交互式）    |
| Ubuntu/Debian `adduser --system` | `/usr/sbin/nologin` |

⚠️ **陷阱**：`useradd -r mysql` 不加 `-s`，仍可能拿到 `/bin/bash` → 创建了「能登录的系统账号」，很危险。所以**永远显式写 `-s /sbin/nologin`**。

### 3.3 `-r` 和 `-s` 的区别（易混）

| 参数   | 决定的          | 效果                                 |
| ---- | ------------ | ---------------------------------- |
| `-r` | 账号**身份类型**   | UID < 1000；默认不建家目录；不建邮件池；密码锁定      |
| `-s` | **登录 Shell** | 用户登录时启动哪个程序；`/sbin/nologin` = 禁止登录 |

验证对比：

```bash
useradd -s /sbin/nologin test1        # 普通用户 UID>=1000，有家目录，不能登录
useradd -r -s /sbin/nologin test2     # 系统账号 UID<1000，无家目录，不能登录
grep test /etc/passwd
```

正确理解：**系统用户通常会配 `/sbin/nologin`，但不是配了 nologin 就变成系统用户。**

---

## 4. 文件与目录操作

### 4.1 `mv`：重命名还是移动？

**一句话结论**：单源时「目标不存在=重命名，目标是目录=移进去，目标是普通文件=覆盖」；多源时目标必须是已存在目录。

| 命令                 | 目标状态           | 结果                                 |
| ------------------ | -------------- | ---------------------------------- |
| `mv a.txt b.txt`   | `b.txt` 不存在    | 重命名为 `b.txt`                       |
| `mv a.txt b.txt`   | `b.txt` 是目录    | 变成 `b.txt/a.txt`                   |
| `mv a.txt b.txt`   | `b.txt` 是普通文件  | **覆盖** `b.txt`，`a.txt` 名字消失        |
| `mv olddir newdir` | `newdir` 不存在   | 目录重命名                              |
| `mv olddir newdir` | `newdir` 是目录   | 变成 `newdir/olddir`                 |
| `mv olddir newdir` | `newdir` 是普通文件 | 报错                                 |
| `mv a b c`         | `c` 不是已存在目录    | 报错 `target 'c' is not a directory` |

明确语义的技巧：

```bash
mv -T olddir newdir     # GNU：不要把目标当目录，目标存在就报错（用于强制重命名）
mv -t DIR a b c         # GNU：明确把多个源移进 DIR
```

### 4.2 `rm`：到底会不会问？

**一句话结论**：`rm` 默认**不询问**；会问多半是因为 `-i`、别名 `rm='rm -i'`，或文件只读且交互执行。

```bash
rm a.txt        # 普通文件：一般不询问
rm -i a.txt     # 逐个询问
rm -f a.txt     # 强制、忽略不存在、从不提示
```

排查 / 绕过别名：

```bash
alias rm        # 查看是否被别名成 rm -i
type rm
\rm a.txt       # 反斜杠临时绕过别名
/bin/rm a.txt   # 绝对路径
unalias rm      # 取消当前会话别名
```

⚠️ 保留 `rm -i` 是好习惯，能救命。

### 4.3 危险对比：`rm -rf /root/*` vs `rm -rf /root/`

| 命令               | 行为                               | 后果                                  |
| ---------------- | -------------------------------- | ----------------------------------- |
| `rm -rf /root/*` | Shell 先展开 `*` 为**可见**文件，rm 删这些文件 | 目录还在，**隐藏文件保留**（`.bashrc`、`.ssh` 等） |
| `rm -rf /root/`  | 直接删 `/root` 目录本身及全部内容            | **连目录一起删掉**，毁灭性                     |

⚠️ `rm -rf /root/.*` 更危险：`.*` 会匹配 `.` 和 `..`，老系统上等于删 `/root` 和 `/`。

**清空目录但保留目录本身**的正确姿势：

```bash
find /root -mindepth 1 -maxdepth 1 -exec rm -rf {} +
```

### 4.4 `find`：保存列表与对结果操作

**一句话结论**：存列表用 `>`；对结果执行命令用 `-exec` 或 `-print0 | xargs -0`；不要 `| cp` / `| echo`。

```bash
# 保存文件名列表（覆盖 / 追加）
find /usr/lib -size +100M -type f >  /var/log/large_files.list
find /usr/lib -size +100M -type f >> /var/log/large_files.list

# 既看屏幕又存文件
find /usr/lib -size +100M -type f | tee /var/log/large_files.list

# 对找到的文件执行操作（安全）
find /usr/lib -size +100M -type f -exec cp -p {} /dest/ \;
find /usr/lib -size +100M -type f -print0 | xargs -0 cp -t /dest/
```

为什么 `find ... | cp ...` 不行？`cp` 不读标准输入，它只认命令行参数；管道数据被忽略，还会报 `missing file operand`。

⚠️ 生产提醒：

- `/usr/lib` 下的大文件多为系统库，别乱动；先 `-print` 预览。
- 别把大文件复制进 `/var/log`，容易撑爆分区。

### 4.5 `ls | grep | xargs rm -rf` 为什么脆弱

```bash
ls -a /root/test | grep -vE '^\.\.?$' | xargs rm -rf
```

思路对、也排除了 `.` `..`，但隐患多：

- 文件名含**空格** → xargs 按空格拆分，误删/报错；
- 文件名以 `-` 开头 → 被 rm 当选项；
- `ls` 带颜色别名 → 混入转义字符。

**正解**（不怕任何特殊字符）：

```bash
find /root/test -mindepth 1 -maxdepth 1 -exec rm -rf {} +
# 或
find /root/test -mindepth 1 -maxdepth 1 -print0 | xargs -0 rm -rf
```

### 4.6 `tar` 与 `gzip`

**一句话结论**：`gzip` 只能压缩**单个文件/流**，不能直接压目录；`tar` 负责把目录打成「一个文件」，再由 `gzip` 压缩。

```bash
tar -czvf archive.tar.gz dir/      # 打包 + gzip 压缩
tar -xzvf archive.tar.gz           # 解压
tar -tzf  archive.tar.gz           # 只看内容不解压
```

---

## 5. 重定向、管道与 I/O 模型

**一句话结论**：`|` 传流、`>` 写文件、`$()` 当参数、`echo` 不读管道、`tee` 分流、`xargs` 流变参数。

### 5.1 对比

| 符号/命令      | 数据从哪来       | 数据到哪去       | 典型写法                    |
| ---------- | ----------- | ----------- | ----------------------- |
| `\|` 管道    | 前一命令 stdout | 后一命令 stdin  | `find /tmp \| grep log` |
| `>` / `>>` | 命令输出        | 文件（覆盖/追加）   | `find /tmp > list`      |
| `$()` 命令替换 | 命令输出        | 当前命令行参数     | `rm -f $(ls *.tmp)`     |
| `echo`     | 只认后面的参数     | 屏幕          | `echo "hello"`          |
| `tee`      | 读 stdin     | 屏幕 **+** 文件 | `cmd \| tee log`        |
| `xargs`    | 读 stdin     | 转成命令参数      | `... \| xargs rm`       |

### 5.2 常见错误组合

| 错误写法                               | 为什么错                                   |
| ---------------------------------- | -------------------------------------- |
| `find ... \| cp file`              | `cp` 不读 stdin，报 `missing file operand` |
| `find ... \| echo file`            | `echo` 不读 stdin，只打印 `file`             |
| `find ... \| sed -i 's/a/b/' file` | `sed -i` 只操作物理文件，**拒绝管道**              |
| `sed '1r $(find ...)'`             | `r` 只接受**一个**物理文件路径，多个文件崩              |
| `echo "..."{1..5}`                 | 双引号内大括号**不展开**                         |

### 5.3 `tee` vs `echo`

| 特性        | `echo`   | `tee`    |
| --------- | -------- | -------- |
| 读管道 stdin | ❌        | ✅        |
| 接受命令行参数   | ✅        | ❌（会当文件名） |
| 默认写文件     | ❌（需 `>`） | ✅        |
| 主要用途      | 打印文本/变量  | 分流：既看又存  |

`tee` 的进阶用法：

```bash
# 提权写文件（sudo 无法直接配合 >）
echo "127.0.0.1 example.com" | sudo tee -a /etc/hosts

# 同一份输出写多个文件
cmd | tee f1.txt f2.txt
```

### 5.4 多命令合并输出到一个文件

```bash
{ echo "===== 文件列表开始 ====="; find /tmp/demo -type f; } > /var/log/large_files.list
```

`{ ...; }` 把多条命令的输出合成一股，再统一 `>`。注意：`{` 后要有空格，命令之间用 `;` 或换行，`}` 前要有 `;`。

---

## 6. sed 精讲

**一句话结论**：sed 是「流编辑器」，擅长查找替换；加 `-i` 后只能操作物理文件，不能再接管道。

### 6.1 过滤：`-n` + `p` 是固定搭配

| 写法                           | 结果                            |
| ---------------------------- | ----------------------------- |
| `sed -n '/CTO/p' person.txt` | ✅ 只打印含 CTO 的行                 |
| `sed '/CTO/' person.txt`     | ❌ 等价 `cat`，打印所有行              |
| `sed '/CTO/p' person.txt`    | ⚠️ 含 CTO 的行打印**两次**（默认输出 + p） |

**口诀：想过滤，必加 `-n`，匹配之后必加 `p`。**

### 6.2 `-i` 与管道互斥

| 模式   | 写法                           | 数据来源 | 能否接管道 |
| ---- | ---------------------------- | ---- | ----- |
| 流处理  | `cmd \| sed 's/a/b/' > file` | 管道   | ✅     |
| 原地修改 | `sed -i 's/a/b/' file`       | 物理文件 | ❌     |

- Linux（GNU sed）：`-i` 后面直接跟脚本。
- macOS（BSD sed）：写成 `-i ''`。
- `find ... | sed -i ...` 无效：管道数据被丢弃，`sed` 只管那个物理文件。

### 6.3 sed 的地址命令：`c` / `i` / `a` / `r`

| 命令        | 含义                                  | 示例                    |
| --------- | ----------------------------------- | --------------------- |
| `1,5c 文本` | 把第 1~5 行**替换成一段文本**（只会剩一块）          | `sed '1,5c hello' f`  |
| `1i\文本`   | 在第 1 行**前插入**（insert text，认文本不认文件）  | `sed '1i\标题' f`       |
| `1a 文本`   | 在第 1 行**后追加**                       | `sed '1a hello' f`    |
| `1r 文件`   | 读取**一个物理文件**的内容，插到第 1 行后（read file） | `sed '1r tmp.list' f` |

⚠️ 空文件陷阱：`1,5c` 需要文件里存在第 1~5 行，空文件什么都不做。想在空文件写入，应该用 `1a` 或直接 `>`。

多行插入的写法（能不用就别用）：

- GNU sed：`sed '1i\第一行\n第二行' f`
- BSD sed：`1i\` 后接反斜杠 + 真实换行

**动态多行插入**（把 find 结果插进文件）：`r` 后面**只能跟一个物理文件名**，不能跟 `$(find ...)`（展开会变成多个文件）。正确做法是先用临时文件中转：

```bash
find /tmp/demo -type f > /tmp/tmp_find.list
sed -i '1r /tmp/tmp_find.list' /var/log/large_files.list
rm -f /tmp/tmp_find.list
```

### 6.4 sed 的「多行处理」能力

sed 默认逐行处理，但也有多行命令：

| 命令  | 作用                       |
| --- | ------------------------ |
| `N` | 把下一行读入模式空间，与当前行用 `\n` 连接 |
| `P` | 只打印模式空间第一行               |
| `D` | 删除模式空间第一行后重新开始           |

例：把两行合成一行 `sed 'N;s/\n/ /' file`。

但 sed **没有计数器和复制粘贴**，所以「生成 N 行重复/递增文本」它做不好，应该用 `for` / `seq`。

### 6.5 BRE vs ERE

```bash
sed    's/\([0-9]\{1,3\}\.\)\{3\}[0-9]\{1,3\}/X/' file   # 基本正则，需转义
sed -E 's/([0-9]{1,3}\.){3}[0-9]{1,3}/X/'         file   # 扩展正则，直接写
```

### 6.6 IPv4 正则选择

| 正则                                                                                        | 评价                           |
| ----------------------------------------------------------------------------------------- | ---------------------------- |
| `([0-9]+\.){3}[0-9]+\.`                                                                   | 末尾多一个点，通常不是你要的               |
| `([0-9.]+)`                                                                               | 太宽松，`...`、`123`、`1.2.3` 都能匹配 |
| `([0-9]{1,3}\.){3}[0-9]{1,3}`                                                             | ✅ 日常推荐                       |
| `\b([0-9]{1,3}\.){3}[0-9]{1,3}\b`                                                         | 加单词边界，避免从长串中间截取              |
| `((25[0-5]\|2[0-4][0-9]\|[01]?[0-9][0-9]?)\.){3}(25[0-5]\|2[0-4][0-9]\|[01]?[0-9][0-9]?)` | 严格校验 0~255                   |

### 6.7 sed 使用教训

- 「脱裤子放屁」：只是存列表，`find ... > file` 一步到位，不要 `find | sed > file`。
- 需要加标题，优先 `{ echo "标题"; find ...; } > file`，比 sed 的 `1i\` 直观。
- 记住 `i`（插文本）和 `r`（插文件）的区别。

---

## 7. awk 与 grep 速用

**一句话结论**：`awk '/模式/' 文件...` 可以直接筛选多个文件；要带文件名用 `FILENAME` 或 `grep`。

```bash
awk '/linux/' a.txt b.txt                          # 直接筛选多个文件，不带文件名
awk '/linux/{print FILENAME ":" $0}' a.txt b.txt   # 带文件名
grep linux a.txt b.txt                             # 更短的替代
cat a.txt b.txt | awk '/linux/'                    # 等价，但多一个进程
```

---

## 8. Shell 文本生成技巧

**背景需求**：为 3 个日志文件各生成 5 行递增时间的日志。

### 8.1 走过的弯路（记住为什么错）

| 尝试                                  | 结果                            |
| ----------------------------------- | ----------------------------- |
| `sed -i '' '1,5c ...'`              | `''` 是 macOS 写法；`1,5c` 只替换成一块 |
| `sed '1,5c ...15:20:2{1..5}'`       | sed 不展开大括号，`{1..5}` 被当纯文本     |
| 空文件上用 `1,5c`                        | 没有第 1~5 行，什么都不做               |
| `yes "...15:20:2{1..5}" \| head -5` | 双引号内不展开；`yes` 是复读机，不会递增       |

### 8.2 正确写法

**① for 循环 + echo（最通用）**

```bash
for i in {1..3}; do
    for j in {1..5}; do
        echo "[INFO] Request processed at 2023-08-0$i 15:20:2$j" >> /opt/web_project/logs/access_2023-08-0$i.log
    done
done
```

**② seq 格式化（一行搞定递增数字）**

```bash
seq -f "[INFO] Request processed at 2023-08-01 15:20:2%g" 1 5 > access_2023-08-01.log
```

**③ 大括号扩展 + tr（不写循环）**

```bash
echo "[INFO]-Request-processed-at-2023-08-02-18:15:1"{5..9} | tr ' ' '\n' > test.txt
```

要点：

- 大括号要放在**引号外面**才会展开。
- `echo` 默认把多个项用空格连成一行，用 `tr ' ' '\n'` 换成换行。
- `echo [INFO]...` 的 `[` `]` 可能被当通配符，建议给文本加引号。

**④ yes 生成完全相同的多行**

```bash
yes "[INFO] Request processed at 2023-08-01 15:20:21" | head -n 5 > access_2023-08-01.log
```

**⑤ tee 同时写多个文件**

```bash
seq -f "...%g" 1 5 | tee f1.log f2.log f3.log
```

### 8.3 一句话选择

- 内容**完全相同** → `yes ... | head -n N`
- 数字**递增/规律** → `seq -f` 或 大括号 + `tr`
- 逻辑复杂 / 要拼多个变量 → `for` 循环 + `echo`

---

## 9. 危险命令与避坑清单

| 类别   | 坑                              | 正确做法                                                     |
| ---- | ------------------------------ | -------------------------------------------------------- |
| rm   | `rm -rf /root/` 连目录删           | 清空用 `find ... -mindepth 1 -maxdepth 1 -exec rm -rf {} +` |
| rm   | `rm -rf /root/.*` 会匹配 `.` `..` | 别用；用 find                                                |
| rm   | `ls \| xargs rm` 遇空格/`-`/颜色出错  | `find -print0 \| xargs -0`                               |
| 管道   | `... \| cp` / `... \| echo`    | `cp`/`echo` 不读 stdin，用 `>` 或 `tee`                       |
| sed  | `... \| sed -i`                | `-i` 与管道互斥                                               |
| sed  | `1,5c` 以为会生成 5 行               | 它只替换成一块；生成用 for/seq                                      |
| 变量   | 双引号内 `{1..5}` 不展开              | 括号放引号外                                                   |
| mv   | 多源时目标不存在                       | 目标必须是已存在目录，或先 `mkdir -p`                                 |
| find | 复制到 `/var/log`                 | 会撑爆日志分区                                                  |
| 用户   | `useradd -r` 不加 `-s`           | 服务账号写 `-r -s /sbin/nologin`                              |
| 用户   | `usermod -G` 漏 `-a`            | 会覆盖附加组，用 `-aG`                                           |

---

## 10. 速查表

### 10.1 用户

```bash
useradd -m alice                       # 建家目录
useradd -r -s /sbin/nologin mysql      # 系统账号 + 禁止登录
useradd -D                             # 查看默认配置（含 SHELL）
usermod -aG sudo alice                 # 追加附加组
usermod -g project_team charlie        # 改主组
userdel -r charlie                     # 删用户 + 家目录 + 邮件池
chown -R alice:alice /home/alice       # 修家目录属主
chmod 700 /home/alice                  # 修家目录权限
```

### 10.2 文件 / 目录

```bash
mv -T old new                          # 强制重命名（目标存在则报错）
mv a b c DIR/                          # 多源移动
find /root -mindepth 1 -maxdepth 1 -exec rm -rf {} +   # 清空目录保留目录
find /usr/lib -size +100M -type f > list.txt           # 保存列表
find /tmp -type f -print0 | xargs -0 rm -f             # 安全批处理
tar -czvf x.tar.gz dir/                # 打包压缩
tar -xzvf x.tar.gz                     # 解压
```

### 10.3 文本 / I-O

```bash
cmd > file            # 覆盖
cmd >> file           # 追加
cmd | tee file        # 屏幕 + 文件
cmd | tee -a file     # 追加版 tee
{ echo 标题; cmd; } > file   # 合并多命令输出
sed -n '/PAT/p' file  # 过滤
sed -i 's/旧/新/g' file      # 原地替换
awk '/PAT/' f1 f2     # 多文件筛选
seq -f "第 %g 行" 1 5 # 规律文本
```

---

## 11. 自测题

> 先自己回答，再展开答案。

<details>
<summary>1. `mv /data/olddir /data/newdir` 在什么情况下是重命名，什么情况下是移动？</summary>

`/data/newdir` 不存在 → 重命名；已存在且是目录 → 移动进去（`/data/newdir/olddir`）；已存在且是普通文件 → 报错。

</details>

<details>
<summary>2. 为什么 `find ... | cp file` 和 `find ... | echo file` 都不对？</summary>

`cp` 和 `echo` 都不读取标准输入。存列表应该用 `>` 或 `tee`。

</details>

<details>
<summary>3. `sed -n '/CTO/p'`、`sed '/CTO/'`、`sed '/CTO/p'` 三者输出有何不同？</summary>

依次是：只打印匹配行；打印全部行（等于 cat）；匹配行打印两次。

</details>

<details>
<summary>4. `sed '1,5c 文本'` 能生成 5 行吗？空文件呢？</summary>

不能，它只把 1~5 行替换成一块文本。空文件没有第 1~5 行，什么都不做。

</details>

<details>
<summary>5. `-r` 和 `-s /sbin/nologin` 各管什么？为什么服务账号两个都要？</summary>

`-r` 决定账号身份类型（系统账号，UID<1000，不建家目录），`-s` 决定能否登录。系统服务既不需要人登录（nologin），又应该用系统 UID（-r），所以 `-r -s /sbin/nologin` 最规范。

</details>

<details>
<summary>6. `rm -rf /root/*` 和 `rm -rf /root/` 有何本质区别？</summary>

前者由 Shell 展开 `*`，只删可见文件，目录和隐藏文件保留；后者直接删 `/root` 目录本身及全部内容。

</details>

<details>
<summary>7. 如何把 `find` 的结果安全地交给 `rm`？两种写法。</summary>

`find ... -exec rm -rf {} +` 或 `find ... -print0 | xargs -0 rm -rf`。

</details>

<details>
<summary>8. 为什么 `yes "...15:20:2{1..5}" | head -5` 不行？</summary>

双引号内大括号不展开，且 `yes` 只会重复同一条固定文本，无法递增数字。

</details>

---

> 整理完成。原文件 `20260922.md`、`20260923.md`、`20260924.md` 均未改动。
