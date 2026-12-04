#!/sbin/sh
# ============================================================
# G0245D vendor 分区成形脚本 v2（TWRP 内运行）
#
# 背景：条目 37（last_parti 占位，范围 874864..1048570 = 678.5 MiB）
#       类型 GUID 全零，sgdisk 视为 unused，既不能 --typecode 也不能
#       --new 到该槽位（实测两种方式均被拒）。因此改用 host 侧精确
#       生成的 GPT 镜像（work/gpt-snapshot/gpt-full-new.bin /
#       gpt-tail-new.bin，与原盘仅差 34 字节：条目37 类型GUID=
#       8300 Linux filesystem + 名字=vendor + 主/备两处 CRC），
#       本脚本 dd 写回并多重校验。
#
# 前置：adb push work/gpt-snapshot/gpt-full-new.bin gpt-tail-new.bin /sdcard/
# 用法：
#   sh /sdcard/twrp-form-vendor.sh            # 只写 GPT
#   sh /sdcard/twrp-form-vendor.sh --format   # 写 GPT + 格式化 ext4
# ============================================================

SDE=/dev/block/bootdevice/sde
[ -b "$SDE" ] || SDE=/dev/block/sde
[ -b "$SDE" ] || { echo "FATAL: 找不到 sde"; exit 1; }

SGDISK=$(command -v sgdisk); [ -z "$SGDISK" ] && SGDISK=/system/bin/sgdisk
[ -x "$SGDISK" ] || { echo "FATAL: 无 sgdisk"; exit 1; }
[ -d /sdcard ] || { echo "FATAL: 请挂载 /sdcard"; exit 1; }

NEW1=/sdcard/gpt-full-new.bin
NEW2=/sdcard/gpt-tail-new.bin
[ -f "$NEW1" ] && [ -f "$NEW2" ] || { echo "FATAL: 缺 $NEW1/$NEW2（先 adb push）"; exit 1; }

TS=$(date +%s)
BK1=/sdcard/gpt-backup-head-$TS.bin
BK2=/sdcard/gpt-backup-tail-$TS.bin

echo "=== [1/6] 备份当前 GPT ==="
dd if=$SDE of=$BK1 bs=4096 count=10 || exit 1
dd if=$SDE of=$BK2 bs=4096 skip=1048530 count=46 || exit 1
sha1sum $BK1 $BK2
echo "（host 侧已有 2026-12-04 22:45 全量快照: work/gpt-snapshot/）"

echo "=== [2/6] 写入前断言：当前盘无 vendor 分区 ==="
if $SGDISK --print $SDE 2>/dev/null | grep -qw vendor; then
    echo "FATAL: 已存在 vendor 分区，勿重复执行"; exit 1
fi
$SGDISK --print $SDE > /tmp/gpt-before.txt || { echo "FATAL: GPT 读取失败"; exit 1; }
grep -q weakbat /tmp/gpt-before.txt || { echo "FATAL: 布局异常（无 weakbat）"; exit 1; }

echo "=== [3/6] dd 写入新 GPT（仅元数据区 LBA0-9 / LBA1048530-1048575） ==="
dd if=$NEW1 of=$SDE bs=4096 seek=0 count=10 conv=notrunc || { echo "FATAL: 头部写入失败"; exit 1; }
dd if=$NEW2 of=$SDE bs=4096 seek=1048530 count=46 conv=notrunc || { echo "FATAL: 尾部写入失败"; exit 1; }

echo "=== [4/6] 校验 ==="
head -c 40960 $SDE | sha1sum
head -c 40960 $NEW1 | sha1sum
$SGDISK --verify $SDE || { echo "FATAL: verify 未通过"; exit 1; }
$SGDISK --print $SDE > /tmp/gpt-after.txt
grep -E '^  37 ' /tmp/gpt-after.txt | grep -qw vendor || { echo "FATAL: 37号不是 vendor"; exit 1; }
grep -E '^  37 ' /tmp/gpt-after.txt | grep -qE '874864 +1048570' || { echo "FATAL: 37号范围不符"; exit 1; }
grep -E '^  37 ' /tmp/gpt-after.txt | grep -q ' 8300 ' || { echo "FATAL: 类型不是 8300"; exit 1; }
diff <(grep -E '^  (1[0-9]|[1-9]|2[0-9]|3[0-6]) ' /tmp/gpt-before.txt) \
     <(grep -E '^  (1[0-9]|[1-9]|2[0-9]|3[0-6]) ' /tmp/gpt-after.txt) \
  || { echo "FATAL: 分区 1-36 发生变化！"; exit 1; }
echo "校验通过：1-36 不变，37 = vendor/8300/678.5MiB"

echo "=== [5/6] 刷新内核分区视图 ==="
blockdev --rereadpt $SDE 2>/dev/null; partprobe $SDE 2>/dev/null
sleep 2
ls -l /dev/block/bootdevice/by-name/vendor 2>/dev/null || \
{ echo "NOTE: 内核未刷新，重启 TWRP 后再格式化"; }

if [ "$1" = "--format" ]; then
    echo "=== [6/6] 格式化 ext4 ==="
    DEV=/dev/block/bootdevice/by-name/vendor
    [ -b "$DEV" ] || DEV=/dev/block/sde37
    [ -b "$DEV" ] || { echo "FATAL: vendor 块设备不存在"; exit 1; }
    mke2fs -F -t ext4 -b 4096 -L vendor "$DEV" || { echo "FATAL: mke2fs 失败"; exit 1; }
    mkdir -p /tmp/vtest && mount -t ext4 "$DEV" /tmp/vtest && { ls -la /tmp/vtest; umount /tmp/vtest; echo "格式化+挂载 OK"; }
else
    echo "=== [6/6] 跳过格式化（--format 可开启） ==="
fi
echo "完成。备份: $BK1 $BK2"
