---
comments: true
giscusMapping: "og:title"
utterancesIssueTerm: "og:title"
title: "Docker 容器网络与网桥：从 docker0 到 veth 的五段通信过程"
slug: "docker-bridge-network-notes"
date: 2026-11-25
lastmod: 2026-11-25
draft: false
ShowToc: true
description: "把 docker0 与自建网桥的区别、eth0 与 veth 的对应关系、同网段与跨网段的五步通信过程走一遍，全部用 ARP 与抓包结果印证。"
tags: ["Docker", "Linux", "网络", "veth", "ARP"]
---

> 实验环境：Windows 11 + WSL2，Rocky Linux 9.8，Docker 29.10.0
> 容器：`web`(172.18.0.2)、`data`(172.18.0.3) 在自建网络 `mydata`；`david`(172.17.0.2) 在默认网络
> 整理日期：2026-11-25

---

## 一、主机上到底有几段 Docker 地址

`ifconfig` 能看到两段与 Docker 相关的 IP：

```
br-8f9cba563b53    172.18.0.1/16    MAC 5e:56:b8:1c:26:e9
docker0            172.17.0.1/16    MAC 12:62:a9:d8:58:2a
eth0               172.20.61.44/20  MAC 00:15:5d:f2:99:51   ← WSL 虚拟机自己的网卡
```

这两段对应两个 **bridge 驱动的网络**：

| Docker 网络 | 网络 ID | 对应网桥 | 网段 | 网关地址 |
| --- | --- | --- | --- | --- |
| `bridge`（默认） | `ed16f967f90b` | `docker0` | 172.17.0.0/16 | 172.17.0.1 |
| `mydata`（自建） | `8f9cba563b5395…` | `br-8f9cba563b53` | 172.18.0.0/16 | 172.18.0.1 |

### 命名规则

1. 自建网络的网桥名 = **`br-` + 网络 ID 的前 12 位**。`mydata` 的完整 ID 是
   `8f9cba563b539563f2405db4ac82158ce455ed86352fe01f9dd5baf57a994e05`，截前 12 位就是 `8f9cba563b53`。
   所以名字不是随机串，它等于告诉你"我是 mydata 网络的网桥"。
2. `docker0` 不遵循这条规则，它是 Docker 早期的固定名，一直沿用。

### 结论

- **有几个 bridge 网络，主机上就有几座网桥**，彼此独立、网段不同、不互联
- 默认网络 → 固定名 `docker0`；自定义网络 → `br-<网络ID前12位>`
- `br-` 前缀是 Linux 网桥设备通用习惯，不是 Docker 专有（装 libvirt 会出现 `virbr0`）

---

## 二、什么时候用 docker0，什么时候用自建网桥

判断标准只有一条：**启动容器时有没有指定网络**。

```bash
docker run -d --name david nginx                  # 不指定 --network
docker run -d --name data --network mydata nginx   # 指定 mydata
```

实测结果：

| 容器 | 指定网络 | IP | 主机侧 veth | 所属网桥 |
| --- | --- | --- | --- | --- |
| `david` | 无（默认） | 172.17.0.2 | `veth832b4a1`(ifindex 37) | `docker0` |
| `data` | `mydata` | 172.18.0.3 | `vethcda1329`(ifindex 25) | `br-8f9cba563b53` |
| `web` | `mydata` | 172.18.0.2 | `veth3f10a9d`(ifindex 22) | `br-8f9cba563b53` |

要点：**IP、网关、网桥三者绑定**。选了哪个网络，这三样就一起定了。

容易忽略：

- **`docker compose up` 不使用 docker0**。Compose 会给每个项目单独建 `<项目名>_default` 网络，又是一座新的 `br-xxxx`
- 默认 bridge 网络**没有内置 DNS**（`resolv.conf` 里是宿主的 DNS），装自定义网络才有 `nameserver 127.0.0.11`，
  所以在 docker0 上的容器无法用容器名互访，只能用 IP

```bash
# 自定义网络里的容器：能按名字访问
nameserver 127.0.0.11        # Docker 内置 DNS

# docker0 里的容器：只有宿主 DNS，不认识容器名
nameserver 10.255.255.254
```

---

## 三、eth0 和 veth：一根线的两端

常见错误说法是"出口接口在网桥、入口接口在容器"。**网卡不分单向进出**，`eth0` 和 `veth` 都是双向收发。

准确说法：

- 容器里看到的是 `eth0`，是**容器的网卡**，IP 配在它身上
- 主机上看到的是 `vethxxxx`，是**网桥的端口**，只有 MAC、没有 IP，`master` 指向那座网桥
- 两者是**同一对设备（veth pair）的两端**，一条虚拟网线，两头各插一个

### 对号方法：iflink ↔ ifindex

```bash
docker exec web cat /sys/class/net/eth0/iflink   # 输出 22
cat /sys/class/net/veth3f10a9d/ifindex           # 输出 22  ← 同一对
bridge link show                                 # master 字段直接列出归属
```

### 常见疑问：网桥是不是有好几张网卡？

不是。`veth` 是**端口**不是网卡；`br` 上那个 IP **属于宿主机**，是宿主机在这个网段的门牌号。
所以不是"网桥长了好几张网卡"，而是"宿主机有一块接口，同时被内核当交换机用"。

物理对照：

| 物理设备里的部件 | Docker 里 |
| --- | --- |
| 交换芯片（只认 MAC，无 IP） | 内核 bridge 模块 |
| 管理口（交换机的 IP，管配置用） | 宿主机在 br 上的 `172.18.0.1` |
| 路由器（查路由、改 MAC、NAT） | 宿主机内核的 IP 栈 |
| 网线 | veth pair |

物理交换机上也普遍有 IP（管理口），所以"交换机有 IP 很奇怪"这个前提本身不成立，
怪的是"用交换机的 IP 去转发"。

---

## 四、同网段通信全过程（含 ARP）

场景：`data`(172.18.0.3) 访问 `web`(172.18.0.2)。

### 第一步：查路由表

```bash
ip route get 172.18.0.2
# 172.18.0.2 dev eth0 src 172.18.0.3     ← 注意没有 via
```

同网段 → 直接发，不经过网关。

### 第二步：ARP 解析对方面容器的 MAC

以太网帧必须填目的 MAC，程序只知道 IP，所以**同网段也必须 ARP**。

1. 容器发 ARP 广播："谁是 172.18.0.2？"（目的 MAC `ff:ff:ff:ff:ff:ff`，帧类型 0x0806）
2. `web` 单播应答："我是 172.18.0.2，MAC 是 46:c8:f6:c9:cd:3f"
3. `data` 写入 ARP 表：`172.18.0.2 → 46:c8:f6:c9:cd:3f`

```bash
cat /proc/net/arp       # 容器里没装 iproute2 时用这个
ip neigh                # 主机上
```

ARP 表有缓存（`gc_stale_time=60` 秒）。状态：

| 状态 | 含义 | 是否发 ARP |
| --- | --- | --- |
| `REACHABLE` | 刚确认过 | 不发 |
| `STALE` | 超时未确认，记录还在 | 先用旧 MAC 试，失败再重新广播 |
| 无条目 | 没记录 | 发广播 |

**不是每次都问，表里没有才问。**

### 第三步：发帧

- 目的 MAC = `46:c8:f6:c9:cd:3f`（web 的 eth0）
- 源 MAC = `fe:65:72:f1:a5:31`（data 的 eth0）
- IP 头 = `172.18.0.3 → 172.18.0.2`

### 第四步：网桥二层转发

帧从 `vethcda1329` 进网桥，网桥查 MAC 表，发现 `46:c8:f6:c9:cd:3f` 在 `veth3f10a9d` 后面，从那个端口送出。

**这一步 `172.18.0.1` 完全没参与，网桥也不改任何头部。**

### 第五步：目标容器接收

`web` 的 `eth0` 收到帧，交给 **`web` 自己的内核协议栈**（注意是容器，不是宿主机），
协议栈看端口 80，交给监听 `0.0.0.0:80` 的 nginx。

### 完整路径

```
data eth0(172.18.0.3) → vethcda1329 → br-8f9cba563b53 → veth3f10a9d → web eth0(172.18.0.2) → web 协议栈 → nginx
```

### 抓包证据

网桥上抓到的完整握手与 HTTP 往返：

```
172.18.0.3.48020 > 172.18.0.2.http: Flags [S]
172.18.0.2.http  > 172.18.0.3.48020: Flags [S.]
172.18.0.3.48020 > 172.18.0.2.http: Flags [P.] GET / HTTP/1.1
172.18.0.2.http  > 172.18.0.3.48020: Flags [P.] HTTP/1.1 200 OK
```

同一时刻宿主机 `eth0` 上：`0 packets captured` —— **容器互访根本不碰宿主机网卡**。

---

## 五、跨网段通信全过程（含 ARP 与 SNAT）

场景：`data`(172.18.0.3) 访问外网 `1.1.1.1`。

### 第一步：查路由表，决定走网关

```bash
ip route get 1.1.1.1
# 1.1.1.1 via 172.18.0.1 dev eth0 src 172.18.0.3     ← 有 via

ip route get 172.20.61.44
# 172.20.61.44 via 172.18.0.1 dev eth0 src 172.18.0.3
```

**注意：访问宿主机 `172.20.61.44` 也算跨网段**，因为它不在 172.18.0.0/16 里，同样要走网关。

### 第二步：ARP 解析网关的 MAC

下一跳是 172.18.0.1，所以 ARP 问的是**网关**，不是 1.1.1.1。

1. 容器广播："谁是 172.18.0.1？"
2. 网桥用自己的 MAC 应答：`5e:56:b8:1c:26:e9`
3. 容器记录：`172.18.0.1 → 5e:56:b8:1c:26:e9`

**这是整个跨网段的前提**：ARP 拿不到网关 MAC，包连发都发不出去，哪怕路由表完全正确。

### 第三步：帧发给网桥 MAC，网桥上交宿主机

容器把目的 MAC 写成 `5e:56:b8:1c:26:e9`。网桥判断"这是发给我的"，于是不做二层转发，
而是**把包交给宿主机的 IP 栈**。

抓包证据：

```
fe:65:72:f1:a5:31 > 5e:56:b8:1c:26:e9
172.18.0.3.57944 > 172.18.0.1.ssh: Flags [S]
```

源 MAC 是 data 的，**目的 MAC 是网桥自己**，随后握手完成（宿主机作为"本网段一台设备"应答了）。

### 第四步：宿主机查路由表

**准确说法**：网桥把包交给宿主机，宿主机再决定下一步。宿主机查自己的路由表：

- 目标是宿主机自己的地址（如 172.20.61.44）→ 收下、就地回信，**不会再有下一跳**
- 目标在外网 → 查到 `default via 172.20.48.1 dev eth0`

**"下一跳"是宿主机决定的，不是网桥决定的。** 容器眼里的下一跳只有一个：172.18.0.1。

### 第五步：改 MAC、做 SNAT

出机器之前宿主机要做两件事：

1. **改二层头**：源 MAC → `00:15:5d:f2:99:51`（eth0 的），目的 MAC → 下一跳的 `00:15:5d:64:e2:51`
2. **SNAT**：源 IP `172.18.0.3` → `172.20.61.44`，否则对方回包不知道送给谁

这是"交换机"和"路由器"的关键分野：**交换机从不改头，路由器必须改头**。

### 第六步：从 eth0 出去

```
eth0(172.20.61.44) → Windows vEthernet(WSL) 172.20.48.1 → WLAN 192.168.1.217 → 外网
```

### 完整路径

```
data eth0 → veth端口 → br（发现MAC是自己，上交）→ 宿主机IP栈
→ 查路由 → 改MAC + SNAT → eth0 → 172.20.48.1 → WLAN → 外网
```

---

## 六、最容易说错的四处

| 错误说法 | 正确说法 |
| --- | --- |
| 出口接口在网桥、入口接口在容器 | `eth0` 与 `veth` 是同一对设备两端，双向收发 |
| 目标网卡把数据包"转交给这个主机" | 交给**该容器自己的**内核协议栈（别和宿主机混） |
| 网桥把包递给下一跳，也就是宿主机网卡 | 网桥把包**上交宿主机 IP 栈**，由宿主机路由表决定下一跳 |
| 同网段直接发、跨网段直接发给网关 | 两者都要**先 ARP**；跨网段还要 **SNAT** |

---

## 七、一页速记

**同网段**

1. 查路由（无 `via`）
2. ARP 问**目标容器**的 MAC
3. 帧发给目标 MAC
4. 网桥二层转发
5. 目标容器协议栈接收

网桥 IP 全程不参与，头部不改，宿主机网卡不参与。

**跨网段**

1. 查路由（有 `via 172.18.0.1`）
2. ARP 问**网关**的 MAC（= 网桥的 MAC）
3. 帧发给网桥 MAC → 网桥上交宿主机
4. 宿主机查路由
5. 改 MAC + SNAT
6. 从 eth0 出去

若目标是宿主机自己，第 4 步就收下，不再往外传。

**判断依据：看目的 MAC**

- 目的 MAC = 某个容器的 → 它在当**交换机**
- 目的 MAC = `5e:56:b8:1c:26:e9` → 它在当**路由器**

**一句话总纲**

`br-8f9cba563b53` 一身三职：**交换机本体（二层转发）、宿主机在该网段的门牌号（172.18.0.1）、容器的默认网关（三层下一跳）**。

---

## 八、常用命令清单

```bash
# 网络与网桥
docker network ls
docker network inspect mydata
ip -d link show br-8f9cba563b53        # 看是不是 bridge 类型
bridge link show                       # 每个 veth 挂在哪个 master 上
ls /sys/class/net/br-8f9cba563b53/brif  # 网桥成员端口

# 容器与网卡归属
docker inspect -f '{{.Name}} -> {{.HostConfig.NetworkMode}}' data web
docker inspect -f '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{$v.IPAddress}}{{end}}' data
docker exec data hostname -I           # 容器没装 ip 时查 IP
docker exec data cat /sys/class/net/eth0/iflink

# 路由与邻居
ip route get 8.8.8.8                   # 判断同网段还是跨网段
ip neigh                               # ARP 表
cat /proc/net/arp                      # 容器里的 ARP 表

# 抓包
tcpdump -i br-8f9cba563b53 -e -n 'host 172.18.0.2'
nsenter -t $(docker inspect -f '{{.State.Pid}}' data) -n ip -4 addr show eth0
```

**注意**：`nsenter -n` 只切网络命名空间，`/sys` 仍是主机的（sysfs 是挂载点），
所以想看容器的 `/sys/class/net`，必须用 `docker exec`。
