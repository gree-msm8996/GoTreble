# GoTreble 分区表修改工具

本目录提供 Gree 机型在 TWRP 下将保留分区 `last_parti` 改为 `vendor` 分区的工具。每个机型使用独立的 GPT 元数据镜像，**不同机型之间不可混用**。

## G0345D

### 分区背景

根据设备 `sde` 分区表（`twrp-g0345d/sde.txt`）：

- sde：4.0 GiB，逻辑/物理扇区 4096 字节，共 1,048,576 扇区
- 编号 34：`last_parti`，范围 `879664..1048570`，大小 659.8 MiB
- 原条目类型 GUID 全零，sgdisk 视为 unused，直接 `--typecode` / `--new` 会被拒绝

### 文件说明

- `g0345d/twrp-form-vendor.sh`：TWRP 内执行的分区表写入脚本
- `g0345d/gpt-full-new.bin`：sde 前 10 个扇区（LBA 0-9）的新内容
- `g0345d/gpt-tail-new.bin`：sde 第 1048530-1048575 扇区的新内容

新 GPT 从设备当前分区表精确生成，只改动：

1. 条目 34 类型 GUID 改为 Linux filesystem（`0FC63DAF-8483-4772-8E79-3D69D8477DE4`，sgdisk 显示 `8300`）
2. 条目 34 名称 `last_parti` 改为 `vendor`
3. 重新计算主/备分区表 CRC 与主/备 GPT 头 CRC

以下内容保持不变：

- 分区 1-33 的 GUID、类型、起止扇区、属性、名称
- 条目 34 的起止扇区 `879664..1048570`、唯一 GUID、属性
- 主/备 GPT 磁盘 GUID `98101b32-bbe2-4bf2-a06e-2bb33d000c20`

文件校验：

```text
d082bce9a746bf3c559f58f2436bbb76d3b1595f58501ed53c6aa4e50af63294  g0345d/gpt-full-new.bin
52cdcf5450842e738ad4525de378d9fb6c8edb2ffb2abc0069d37e6c5bc221c4  g0345d/gpt-tail-new.bin
cdc1d785a28078bafd4dd8acd54c4e2f225efa4482547eb6eb3d6b1ba3260d4e  g0345d/twrp-form-vendor.sh
```

### 使用方法

前提：G0345D 已启动 TWRP，adb 可连接，`/sdcard` 已挂载。

在 PC 上进入工作目录 `/home/sjll/G0215D`，推送文件：

```bash
adb push GoTreble/g0345d/gpt-full-new.bin GoTreble/g0345d/gpt-tail-new.bin GoTreble/g0345d/twrp-form-vendor.sh /sdcard/
```

在 TWRP 中执行脚本：

```bash
adb shell sh /sdcard/twrp-form-vendor.sh
```

脚本会：

1. 备份当前 GPT 头/尾到 `/sdcard/gpt-backup-head-<时间戳>.bin`、`/sdcard/gpt-backup-tail-<时间戳>.bin`
2. 检查当前不存在 `vendor`，且 33 号为 `weakbat`、34 号为 `last_parti(879664..1048570)`
3. 写入新的 GPT 头/尾元数据
4. 回读头/尾 SHA1 校验，执行 `sgdisk --verify`
5. 检查 34 号变为 `vendor / 8300 / 879664..1048570`，并确认 1-33 号无变化
6. 刷新内核分区视图

成功时会看到：

```text
校验通过：1-33 不变，34 = vendor/8300/879664..1048570 (659.8 MiB)
```

### 结果确认

```bash
adb shell 'sgdisk --print /dev/block/bootdevice/sde | tail -5'
adb shell 'ls -l /dev/block/bootdevice/by-name/vendor'
```

如果 `vendor` 块设备尚未出现，在 TWRP 界面重启一次 recovery 后再次检查。

### 注意事项

- 脚本只修改 GPT 元数据，**不会格式化分区**；原 `last_parti` 内的文件系统数据仍原样保留，如需挂载为 ext4，请通过 TWRP 界面或上层流程另行处理。
- 脚本检测到已存在 `vendor` 会直接退出，避免重复执行破坏 GPT。
- 备份文件可用于恢复 GPT 元数据（把 `<时间戳>` 替换为脚本输出中的实际值）：

```bash
adb shell 'dd if=/sdcard/gpt-backup-head-<时间戳>.bin of=/dev/block/bootdevice/sde bs=4096 seek=0 count=10 conv=notrunc'
adb shell 'dd if=/sdcard/gpt-backup-tail-<时间戳>.bin of=/dev/block/bootdevice/sde bs=4096 skip=1048530 count=46 conv=notrunc'
```

## G0245D

`g0245d/` 保留原有工具：该机型对应条目 37，分区范围 `874864..1048570`（678.5 MiB），使用 `g0245d/twrp-form-vendor.sh` 及同目录的 GPT 镜像，不要与 G0345D 的文件混用。
