#!/bin/bash
# grep 练习数据集生成脚本
# 用法: bash 生成练习数据.sh [目标目录]   默认 /root/linux_itcast/shell_code/day06/grep-lab
set -eu

LAB="${1:-/root/linux_itcast/shell_code/day06/grep-lab}"
rm -rf "$LAB"
mkdir -p "$LAB/logs"

cd "$LAB"

cat > access.log <<'EOF'
10.0.0.1 - - [16/Nov/2026:08:12:33 +0800] "GET /index.html HTTP/1.1" 200 5123
10.0.0.2 - - [16/Nov/2026:08:13:01 +0800] "POST /api/login HTTP/1.1" 200 245
10.0.0.3 - - [16/Nov/2026:08:13:45 +0800] "GET /api/users HTTP/1.1" 500 89
10.0.0.1 - - [16/Nov/2026:08:14:02 +0800] "GET /static/app.js HTTP/1.1" 200 102400
10.0.0.4 - - [16/Nov/2026:08:15:10 +0800] "GET /admin HTTP/1.1" 403 61
10.0.0.5 - - [16/Nov/2026:08:16:22 +0800] "GET /notfound HTTP/1.1" 404 123
10.0.0.2 - - [16/Nov/2026:08:17:40 +0800] "GET /index.html HTTP/1.1" 200 5123
10.0.0.6 - - [16/Nov/2026:08:18:05 +0800] "GET /api/users HTTP/1.1" 500 91
10.0.0.3 - - [16/Nov/2026:08:19:30 +0800] "GET /favicon.ico HTTP/1.1" 404 0
10.0.0.7 - - [16/Nov/2026:08:20:11 +0800] "GET /images/logo.png HTTP/1.1" 200 4567
192.168.1.10 - - [16/Nov/2026:08:21:00 +0800] "GET /health HTTP/1.1" 200 2
192.168.1.10 - - [16/Nov/2026:08:22:00 +0800] "GET /metrics HTTP/1.1" 200 1024
10.0.0.8 - - [16/Nov/2026:08:23:45 +0800] "DELETE /api/users/3 HTTP/1.1" 500 78
10.0.0.9 - - [16/Nov/2026:08:24:12 +0800] "GET /INDEX.HTML HTTP/1.1" 200 5123
10.0.0.1 - - [16/Nov/2026:08:25:00 +0800] "GET /api/users HTTP/1.1" 401 45
EOF

cat > app.log <<'EOF'
2026-11-16 08:00:01 INFO  service=api   msg="startup complete"
2026-11-16 08:05:12 WARN  service=api   msg="slow query 1200ms"
2026-11-16 08:07:33 ERROR service=db    msg="connection refused"
2026-11-16 08:07:34 INFO  service=db    msg="retry 1/3"
2026-11-16 08:07:35 INFO  service=db    msg="retry 2/3"
2026-11-16 08:07:36 INFO  service=db    msg="retry 3/3"
2026-11-16 08:07:37 ERROR service=db    msg="connection refused after 3 retries"
2026-11-16 08:10:00 INFO  service=api   msg="health check ok"
2026-11-16 08:15:22 WARN  service=cache msg="eviction high"
2026-11-16 08:20:00 INFO  service=api   msg="request /api/users 200"
2026-11-16 08:25:41 ERROR service=api   msg="panic: nil pointer"
2026-11-16 08:25:42 INFO  service=api   msg="service restart"
2026-11-16 08:30:00 INFO  service=api   msg="startup complete"
2026-11-16 08:41:09 WARN  service=db    msg="idle connection 30"
2026-11-16 08:55:13 ERROR service=cache msg="redis timeout"
EOF

cat > servers.conf <<'EOF'
# 服务器清单
[nginx]
host = 10.0.0.1
port = 80
enabled = true

[api]
host = 10.0.0.2
port = 8080
enabled = true
timeout = 30

[db]
host = 10.0.0.3
port = 5432
enabled = false
timeout = 60
EOF

cat > users.csv <<'EOF'
id,name,email,city,level
1,Alice,alice@example.com,Shanghai,gold
2,bob,bob@example.com,Beijing,silver
3,Carol,carol@example.com,Shenzhen,gold
4,dave,dave@example.com,Hangzhou,bronze
5,Eve,eve@example.com,Shanghai,gold
6,frank,frank@example.com,Chengdu,silver
EOF

cat > notes.md <<'EOF'
# 运维笔记

2026-11-15 数据库连接池出现过一次故障，原因是最大连接数设为 50。
2026-11-16 缓存服务 Redis 超时，已把 timeout 调到 3000ms。
注意事项：修改配置前先备份 /etc/my.cnf。
账号 admin 的密码需要每 90 天更换一次。
日志目录 /var/log/app 已占用 12GB。
EOF

cat > deploy.sh <<'EOF'
#!/bin/bash
# 部署脚本示例
set -e

function build_image() {
    echo "building image: $1"
}

function push_image() {
    echo "push image: $1"
}

function deploy_service() {
    local name=$1
    echo "deploy $name"
}

case "$1" in
    build)  build_image api ;;
    push)   push_image api ;;
    deploy) deploy_service api ;;
    *)      echo "usage: $0 {build|push|deploy}" ;;
esac
EOF
chmod +x deploy.sh

cat > .env <<'EOF'
DB_HOST=10.0.0.3
DB_PORT=5432
DB_PASSWORD=S3cr3t!Pass
API_TOKEN=tok_live_abc123
EOF

cat > "文件名 带空格.txt" <<'EOF'
这是一个文件名带真实空格的测试文件。
grep 处理带空格的文件名时必须给路径加引号。
EOF

cat > logs/2026-11-15.log <<'EOF'
2026-11-15 21:00:00 INFO  service=api   msg="evening batch start"
2026-11-15 21:05:31 WARN  service=batch msg="slow task 800ms"
2026-11-15 21:10:02 ERROR service=batch msg="task failed id=17"
2026-11-15 21:12:00 INFO  service=api   msg="daily report sent"
EOF

cat > logs/2026-11-16.log <<'EOF'
2026-11-16 07:00:00 INFO  service=cron  msg="morning job"
2026-11-16 07:02:11 ERROR service=cron  msg="lock timeout"
2026-11-16 07:05:00 WARN  service=cron  msg="retry scheduled"
EOF

cat > README.md <<'EOF'
# grep 练习数据集

| 文件 | 内容 |
|---|---|
| access.log | nginx 访问日志，15 行 |
| app.log | 应用日志，15 行，含 INFO/WARN/ERROR |
| servers.conf | 配置片段，三个小节 nginx/api/db |
| users.csv | 用户表，表头 + 6 行 |
| notes.md | 中文运维笔记 |
| deploy.sh | 部署脚本，含 function 定义 |
| .env | 环境变量（隐藏文件，含密钥） |
| logs/ | 按日期分的两个日志文件 |
| 文件名 带空格.txt | 文件名含真实空格 |
| dump.bin | 二进制文件（含 NUL 字节，也含 ERROR 字样） |
| archive.tar.gz | gzip 压缩包（文本已压缩，grep 搜不到原文） |
EOF

# 造二进制文件：含 NUL 字节，同时也含 ERROR 字样（grep 会识别为 binary）
printf 'ERROR inside binary sample\0tail-line\n' > dump.bin

# 造一个 gzip 包：文本被压缩，grep 搜不到原文
echo "ERROR inside binary sample" > /tmp/_grep_lab_bin.txt
tar -czf archive.tar.gz -C /tmp _grep_lab_bin.txt
rm -f /tmp/_grep_lab_bin.txt

echo "[完成] 数据集已生成: $LAB"
find "$LAB" -maxdepth 2 | LC_ALL=C sort
