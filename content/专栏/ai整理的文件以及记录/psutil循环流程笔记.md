---
comments: true
giscusMapping: "og:title"
utterancesIssueTerm: "og:title"
title: "psutil 磁盘分区：循环取值流程笔记"
slug: "psutil-disk-partitions-loop"
date: 2026-11-21
lastmod: 2026-11-21
draft: false
ShowToc: true
description: "psutil.disk_partitions() 返回的 namedtuple 长什么样、字段怎么取，用一段循环把每层结构和常见写法拆开讲。"
tags: ["Python", "psutil", "笔记"]
---

## 一、返回的数据长什么样

`psutil.disk_partitions()` 返回一个列表，列表里每个元素是一个具名元组 namedtuple：

```python
[
    sdiskpart(device='C:\\', mountpoint='C:\\', fstype='NTFS', opts='rw,fixed'),
    sdiskpart(device='D:\\', mountpoint='D:\\', fstype='NTFS', opts='rw,fixed'),
    sdiskpart(device='E:\\', mountpoint='E:\\', fstype='FAT32', opts='rw,removable'),
    sdiskpart(device='F:\\', mountpoint='F:\\', fstype='NTFS', opts='rw,fixed'),
]
```

- **外层 `[]`**：列表，装了 4 个分区
- **内层 `sdiskpart(...)`**：具名元组，本质是 tuple 子类，不是字典

## 二、完整代码

```python
import psutil

# 1. 查看磁盘的分区挂载情况
print("磁盘的分区挂载情况如下：")
results = psutil.disk_partitions()
print(results)

for result in results:
    print(f"磁盘的设备路径是：{result[0]}, 磁盘的挂载点是：{result[1]}, 磁盘的文件系统是：{result[2]}")
```

## 三、循环流程逐步拆解

1. **`results = psutil.disk_partitions()`**
   拿到外层列表，里面是 4 个 `sdiskpart` 元组。

2. **`for result in results:`**
   - 第 1 次循环：`result` = 第 1 个元组（C 盘）
   - 第 2 次循环：`result` = 第 2 个元组（D 盘）
   - 第 3 次循环：`result` = 第 3 个元组（E 盘）
   - 第 4 次循环：`result` = 第 4 个元组（F 盘）

3. **每次循环内部取值**
   - `result[0]` 取设备路径 `device`
   - `result[1]` 取挂载点 `mountpoint`
   - `result[2]` 取文件系统 `fstype`
   - `result[3]` 是 `opts` 挂载参数，这里没打印

4. **打印当前这一组**，然后进入下一次循环，直到 4 组全部读完。

## 四、取值方式对照

| 层级 | 写法 | 说明 |
|---|---|---|
| 外层列表 | `parts[0]` | 下标取出整个元组 |
| 内层元组 | `result[0]` | 下标访问 |
| 内层元组 | `result.device` | 属性访问 |

> 注意：它不是字典，不能写 `result['device']`。

## 五、字段顺序

| 下标 | 字段名 | 示例 |
|---:|---|---|
| 0 | device | `C:\` |
| 1 | mountpoint | `C:\` |
| 2 | fstype | `NTFS` |
| 3 | opts | `rw,fixed` |

## 六、一句话总结

> 列表装元组：循环一次自动取出一整个 `sdiskpart` 元组；元组内部用下标 `result[0]` 或属性 `result.device` 取字段。namedtuple 是带字段名的元组，本质还是元组，不是字典。
