---
comments: true
giscusMapping: "og:title"
utterancesIssueTerm: "og:title"
title: "nginx 访问日志分析速查：12 道练习与参考答案"
slug: "nginx-access-log-drills"
date: 2026-11-23
lastmod: 2026-11-23
draft: false
ShowToc: true
description: "一份 1 万行的 nginx 访问日志，12 道由易到难的 awk/grep 练习题，附全部参考答案，以及时间窗口筛选的 Python 写法。"
tags: ["Linux", "awk", "grep", "nginx", "日志分析"]
---

**文件**：`nginx_access.log`（10060 行，约 2.2 MB，combined 格式）
**备份**：`nginx_access.log.bak`（追加前的 10000 行原版，随时可回滚）
**时间跨度**：2026-11-19 ~ 2026-11-21 共 10000 条；另在文件末尾追加 60 条 `22/Nov/2024 10:00:00~10:10:00`（专门练时间窗口筛选）
**构成**：约 86% 真实用户 + 8% 搜索引擎爬虫 + 6% 扫描器流量，共 66 个不同 IP

## 字段位置

| 字段 | 内容 | 示例 |
|---|---|---|
| $1 | 客户端 IP | `45.155.205.23` |
| $4 | 时间（带 `[`，需要 `tr -d '['`） | `[21/Nov/2026:14:28:40` |
| $6+$7+$8 | 请求行 `"方法 路径 协议"` | `"GET /api/v1/user/list HTTP/1.1"` |
| $9 | 状态码 | `200` |
| $10 | 响应字节（304 为 0） | `3820` |
| $11 | referer | `"https://www.baidu.com/..."` |
| $12 | User-Agent | `"Mozilla/5.0 ..."` |

> `$2`、`$3` 是 `- -`（ident 和 user），`$5` 是 `+0800]`，用 `-F'"'` 切分时字段会整体前移。

## 十二道练习（由易到难）

1. 总请求数是多少？
2. 每天（含 2024-11-22 那批）的 PV 各是多少？
3. UV（去重 IP）有多少？
4. 统计各状态码出现的次数，按次数降序。
5. 找出请求量 Top 5 的 IP。
6. 找出访问量 Top 5 的 URL。
7. 404 最多的 4 个 URL 是哪些？这说明了什么？
8. 403 集中在哪个路径？
9. 5xx 涉及哪些接口，各多少次？
10. 哪些 IP 明显异常（请求量高且 404 占比高）？
11. 全部响应字节总量（MB，保留一位小数）。
12. 筛出 `22/Nov/2024:10:00:00 ~ 10:10:00` 这 10 分钟的请求，并统计每分钟条数。

## 参考答案

```bash
F=nginx_access.log

# 1
wc -l $F                                     # 10060

# 2
awk -F'[' '{split($2,a,":"); print a[1]}' $F | sort | uniq -c
# 19/Nov/2026=3092  20/Nov/2026=3521  21/Nov/2026=3387  22/Nov/2024=60

# 3
awk '{print $1}' $F | sort -u | wc -l        # 66

# 4
awk '{print $9}' $F | sort | uniq -c | sort -rn
# 200=7064 304=1368 404=598 403=492 302=223 500=128 401=110 400=60 413=17

# 5
awk '{print $1}' $F | sort | uniq -c | sort -rn | head -5
# 185.220.101.45=322 106.14.151.30=306 58.246.86.67=300
# 45.155.205.23=299 114.113.193.75=299

# 6
awk '{print $7}' $F | sort | uniq -c | sort -rn | head -5
# /=1582  /index.html=922  /api/v1/user/list=915
# /article/nginx-troubleshooting.html=696  /api/v1/order/create=626

# 7
awk '$9==404{print $7}' $F | sort | uniq -c | sort -rn | head -4
# /wp-login.php=97  /.env=96  /favicon.ico=87  /config.php.bak=76
# 前三项是 Web 后台/配置探测，说明站点在被扫描

# 8
awk '$9==403{print $7}' $F | sort | uniq -c | sort -rn | head -3
# /admin/=218  /admin/user/list=148  /api/v1/config=31

# 9
awk '$9>=500{print $7}' $F | sort | uniq -c | sort -rn
# /api/v1/user/list=72  /api/v1/order/create=50  /health=6

# 10
for ip in 45.155.205.23 185.220.101.45; do
  echo "$ip total=$(awk -v i=$ip '$1==i' $F|wc -l) 404=$(awk -v i=$ip '$1==i&&$9==404' $F|wc -l)"
done
# 45.155.205.23  total=299 404=237
# 185.220.101.45 total=322 404=252
# 两个 IP 的 404 占比都约 79%，再配合 UA 里的 sqlmap/Nikto，可直接判定为扫描器

# 11
awk '{s+=$10} END{printf "%.1f MB\n", s/1024/1024}' $F    # 87.0 MB

# 12
awk -F'[' '$2 ~ /^22\/Nov\/2024:10:0[0-9]/ || $2 ~ /^22\/Nov\/2024:10:10/' $F | wc -l    # 60
```

## 时间窗口筛选（Python 版）

```python
ts = ''
for ln in open("nginx_access.log", encoding="utf-8"):
    ts += ln.split('[')[1].split('+0800]')[0].strip() + '\n'

# 方式一：字符串比较（同一日期内有效，最快）
S, E = '22/Nov/2024:10:00:00', '22/Nov/2024:10:10:00'
hit = [t for t in ts.splitlines() if S <= t <= E]
print(len(hit))                     # 60

# 方式二：datetime 比较（跨日/跨月/跨年都准确）
from datetime import datetime, timedelta
START = datetime.strptime(S, '%d/%b/%Y:%H:%M:%S')
END = START + timedelta(minutes=10)
hit2 = [t for t in ts.splitlines()
        if START <= datetime.strptime(t, '%d/%b/%Y:%H:%M:%S') <= END]
print(len(hit2))                    # 60，与方式一一致

# 命中后按分钟统计
from collections import Counter
print(Counter(t[:17] for t in hit))
```

预期：两个端点 `10:00:00`、`10:10:00` 都包含，`09:59:59`、`10:10:01` 被排除；10 分钟共 60 条，平均每分钟 6 条。

## 额外可练的点

- `grep -c 'sqlmap' $F`、`grep -i 'nikto' $F`：按 UA 揪出攻击工具
- `grep -E 'Googlebot|Baiduspider|bingbot' $F | wc -l`：爬虫总请求量
- `awk '$10>100000{print $7, $10}' $F | sort -k2 -rn | head`：找出大文件响应
- `sed -n '/22\/Nov\/2024:10:0[0-9]/p' $F | wc -l`：用 sed 地址做同款窗口筛选
- `awk '$9==500{print $4}' $F | cut -d: -f2 | sort | uniq -c`：500 错误集中在哪个小时
