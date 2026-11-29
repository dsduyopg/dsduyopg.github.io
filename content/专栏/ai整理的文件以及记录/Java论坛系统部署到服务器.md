---
comments: true
giscusMapping: "og:title"
utterancesIssueTerm: "og:title"
title: "我把课程里的 Java 论坛系统部署到了自己的服务器：全步骤 + 6 个必踩的坑"
slug: "java-forum-deploy"
date: 2026-10-07
lastmod: 2026-10-07
draft: false
ShowToc: true
description: "从打包 war、配 Tomcat 与 Nginx，到数据库初始化与开机自启，一步步把课程里的 Java 论坛系统搬到自己的服务器，附六个必踩的坑。"
tags: ["Linux", "Tomcat", "Nginx", "部署"]
---

> **摘要**：课程要求两台云服务器，我只有一台轻量 + 一台家里的电脑。这篇记录从零部署的完整步骤（JDK → MySQL → Tomcat → Nginx 反代），以及过程中真实踩到的 6 个坑。
> 文中 IP、密码均已打码。

---

## 一、背景：课程要两台，我只有一台

课程《基于博客系统云平台部署与监控运维实战》的架构是**两台 ECS**：

```
node1（Nginx 反代）──→ node2（Tomcat + MySQL）
```

我只有一台阿里云轻量应用服务器（2 核 / 1.7G），所以改成了：

```
本地电脑（WSL2 AlmaLinux）──Tailscale──→ 阿里云轻量（CentOS Stream 9）
     Nginx 反代                                 Tomcat + MySQL
```

**为什么用 Tailscale**：本地电脑在家里宽带后面（对称 NAT、没有公网 IP），但我要在两台机器之间传文件、做反代、抓指标。Tailscale 免配置组网，还不用对外暴露端口。

---

## 二、部署顺序（顺序错了会返工）

```
① 装 JDK 8        → ② 装 MySQL 8 + 导入数据 → ③ 装 Tomcat 9 + 部署 WAR
④ 固定 Tomcat 环境 → ⑤ 配 Nginx 反代         → ⑥ 放行端口（云防火墙 + firewalld）
```

### ① 装 JDK 8（别用系统的）

```bash
tar -xzf jdk-8u241-linux-x64.tar.gz -C /opt/
/opt/jdk1.8.0_241/bin/java -version
# java version "1.8.0_241"
```

**为什么不直接用系统自带的 Java**：系统默认是 Java 17，而应用是 2020 年的老代码，**会在 Java 17 上启动失败**（见坑 1）。

### ② MySQL 8 + 导入数据

```bash
# 顺序不能反：先 schema（建库建表），再 data（插数据）
mysql -uroot -p'***' < schema.sql
mysql -uroot -p'***' < data.sql
mysql -uroot -p'***' -e 'use `forum-java`; show tables;'
```

> 库名带横线，**必须加反引号**，否则报语法错误。

### ③ Tomcat 9 + 部署应用

```bash
tar -xzf apache-tomcat-9.0.97.tar.gz -C /opt/
rm -rf /opt/apache-tomcat-9.0.97/webapps/ROOT
cp ROOT.war /opt/apache-tomcat-9.0.97/webapps/
/opt/apache-tomcat-9.0.97/bin/startup.sh
tail -f /opt/apache-tomcat-9.0.97/logs/catalina.out     # 部署异常全在这
```

### ④ 固定 Tomcat 的运行环境（关键一步）

```bash
cat > /opt/apache-tomcat-9.0.97/bin/setenv.sh <<'EOF'
export JAVA_HOME=/opt/jdk1.8.0_241
export CATALINA_OPTS="-Xms128m -Xmx512m -Dfile.encoding=UTF-8 -Duser.timezone=Asia/Shanghai"
EOF
chmod +x /opt/apache-tomcat-9.0.97/bin/*.sh
```

**为什么要这一步**：Tomcat 默认继承系统的 `java`。用 `setenv.sh` 把 JDK 固定在 8，**不用卸载系统 java，也不影响其他程序**。

### ⑤ Nginx 反代

```nginx
upstream blog_backend {
    server 47.101.x.x:8080      max_fails=2 fail_timeout=15s;   # 主
    server 100.89.x.x:8080      backup;                         # 备（走 Tailscale）
    keepalive 16;
}

server {
    listen 80 default_server;          # ← 关键：抢占默认 server
    server_name node1;

    gzip on;
    gzip_proxied any;                  # ← 关键：反代场景必须写
    gzip_types text/plain text/css application/json application/javascript;

    location / {
        proxy_pass http://blog_backend;
        proxy_connect_timeout 3s;
        proxy_read_timeout    60s;
        proxy_set_header Host              $host;
        proxy_set_header X-Real-IP         $remote_addr;
        proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
        add_header X-Upstream $upstream_addr always;    # 方便验证打到哪个后端
    }
}
```

### ⑥ 放行端口（两层都要）

```bash
# 云平台层：控制台 → 防火墙/安全组 → 放行 8080
# 主机层：
firewall-cmd --zone=public --add-port=8080/tcp --permanent
firewall-cmd --reload
```

> 云防火墙（轻量叫"防火墙"，ECS 叫"安全组"）和主机 `firewalld` 是**串联的两道门**，缺一个都访问不通。

---

## 三、6 个必踩的坑（我全踩了）

### 坑 1 · 部署完 404，日志报一个"早就被删掉的类"

```
NoClassDefFoundError: com/sun/net/ssl/internal/ssl/Provider
```

这个内部类在 **JDK 16 被移除**，而 Tomcat 用的是系统 Java 17 → 应用起不来 → 404。
**解决**：装 JDK 8 + `setenv.sh` 固定（见上面第 ④ 步）。

### 坑 2 · 应用启动卡 40 秒，所有请求超时

```
InetAddress.getLocalHost().getHostName() took 40023 milliseconds to respond
```

**根因**：`hostname` 是 `node2.xxx.com`，但 `/etc/hosts` 里只写了 `node2.xxx.cn`（`.com` vs `.cn`）→ Java 解析本机名去查 DNS，一次卡 40 秒。
**解决**：

```bash
echo "127.0.1.1   $(hostname) $(hostname | cut -d. -f1)" >> /etc/hosts
```

> 这条现在是我的部署规范：**任何 Linux 机器，`/etc/hosts` 必须包含本机主机名**。

### 坑 3 · 访问到的是"系统默认测试页"，不是我的站点

**根因**：配的 `server_name` 是域名，请求的 Host 是 IP → 不匹配 → 落到发行版自带的默认 server。
**解决**：`listen 80 default_server;` 抢占默认。

### 坑 4 · `firewall-cmd --add-port=8080` 报 `INVALID_PORT`

**根因**：`--add-port` 必须带协议。
**解决**：`--add-port=8080/tcp`，并且 `--permanent` 之后要 `--reload`。

### 坑 5 · `sed -i "8,$d"` 报 `unexpected ','`

**根因**：双引号里 `$d` 被 shell 当成变量展开成空。
**解决**：用单引号 `sed -i '8,$d' file`；要带变量时写 `sed -i "$((n-6)),\$d"`（`\$` 转义）。

### 坑 6 · 用 `https://` 访问 8080 打不开

Tomcat 日志：

```
Invalid character found in method name [0x16 0x03 0x01 ...]
```

`0x16 0x03 0x01` 是 **TLS 握手包**——**用 HTTPS 去连了一个 HTTP 端口**。
**解决**：用 `http://`；要 HTTPS 就在 Nginx 上加证书。

---

## 四、验证清单

```
[ ] 后端直连：curl http://127.0.0.1:8080/       → 200
[ ] 反代入口：curl http://127.0.0.1/            → 200
[ ] 页面标题正确（不是默认测试页）
[ ] 后台能登录（数据库连通）
[ ] gzip 生效：curl -H 'Accept-Encoding: gzip' 传输量明显变小
[ ] systemctl is-enabled 服务 → enabled（开机自启）
```

实测：首页 `35713 B → 7509 B`（**gzip 省 79%**）；反代响应 **0.07s**。

---

## 五、经验教训

1. **部署前先确认应用要哪个 JDK 版本**，用 `setenv.sh` 隔离，不要动系统默认 java
2. **`/etc/hosts` 一定要有本机主机名**，否则 Java 应用可能启动就卡 40 秒
3. **云防火墙 + 主机防火墙是两层**，只配一层 = 访问不通
4. **Nginx 反代场景的 gzip 必须加 `gzip_proxied any`**，否则后端响应不会被压缩
5. **查错先看日志**：Tomcat 的 `catalina.out`、应用自己的日志、Nginx 的 error log，三层各有各的用途

---

## 六、还没做完的

- Tomcat 之外的组件也全部 systemd 化（现在已经做了）
- HTTPS（自签或 Let's Encrypt）
- 把"手工部署"改成容器化部署

---

*（本文基于真实实验环境整理，IP / 密码均已打码。）*
