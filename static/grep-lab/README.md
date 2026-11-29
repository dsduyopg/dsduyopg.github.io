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
