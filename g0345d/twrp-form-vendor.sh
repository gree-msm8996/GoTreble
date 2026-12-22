#!/sbin/sh
# ============================================================
# G0345D vendor 分区成形脚本（TWRP 内运行）
#
# 背景：条目 34（last_parti，范围 879664..1048570 = 659.8 MiB）
#       类型 GUID 全零，sgdisk 将其视为 unused，既不能 --typecode
#       也不能 --new 到该槽位。因此使用 host 侧从设备当前 GPT 精确
#       生成的 GPT 镜像（gpt-full-new.bin / gpt-tail-new.bin），
#       与原盘仅差：条目 34 类型 GUID = Linux filesystem (8300) +
#       名字 = vendor + 主/备分区表 CRC 与主/备 GPT 头 CRC，
#       分区 1-33 及条目 34 的起止范围保持不变。
#
# 前置：adb push gpt-full-new.bin gpt-tail-new.bin /sdcard/
# 用法：
#   sh /sdcard/twrp-form-vendor.sh
#
# 说明：本脚本只修改 sde 的 GPT 元数据，不格式化分区。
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
dd if="$SDE" of="$BK1" bs=4096 count=10 || exit 1
dd if="$SDE" of="$BK2" bs=4096 skip=1048530 count=46 || exit 1
sha1sum "$BK1" "$BK2" || exit 1

echo "=== [2/6] 写入前断言：当前盘为 G0345D 原始布局且无 vendor ==="
if $SGDISK --print "$SDE" 2>/dev/null | awk '$NF == "vendor" {found=1} END {exit !found}'; then
    echo "FATAL: 已存在 vendor 分区，勿重复执行"; exit 1
fi
$SGDISK --print "$SDE" > /tmp/gpt-before.txt || { echo "FATAL: GPT 读取失败"; exit 1; }
awk '$1 == "33" && $NF == "weakbat" {ok=1} END {exit !ok}' /tmp/gpt-before.txt || {
    echo "FATAL: 布局异常（33 号不是 weakbat）"; exit 1
}
awk '$1 == "34" && $NF == "last_parti" && $0 ~ /879664 +1048570/ {ok=1} END {exit !ok}' /tmp/gpt-before.txt || {
    echo "FATAL: 34 号不是预期的 last_parti(879664..1048570)"; exit 1
}

echo "=== [3/6] dd 写入新 GPT（仅元数据区 LBA0-9 / LBA1048530-1048575） ==="
dd if="$NEW1" of="$SDE" bs=4096 seek=0 count=10 conv=notrunc || { echo "FATAL: 头部写入失败"; exit 1; }
dd if="$NEW2" of="$SDE" bs=4096 seek=1048530 count=46 conv=notrunc || { echo "FATAL: 尾部写入失败"; exit 1; }
sync

echo "=== [4/6] 校验 ==="
H1=$(dd if="$SDE" bs=4096 count=10 2>/dev/null | sha1sum | awk '{print $1}')
H2=$(sha1sum "$NEW1" | awk '{print $1}')
[ "$H1" = "$H2" ] || { echo "FATAL: 头部 GPT 回读校验失败"; exit 1; }
T1=$(dd if="$SDE" bs=4096 skip=1048530 count=46 2>/dev/null | sha1sum | awk '{print $1}')
T2=$(sha1sum "$NEW2" | awk '{print $1}')
[ "$T1" = "$T2" ] || { echo "FATAL: 尾部 GPT 回读校验失败"; exit 1; }

$SGDISK --verify "$SDE" || { echo "FATAL: verify 未通过"; exit 1; }
$SGDISK --print "$SDE" > /tmp/gpt-after.txt || { echo "FATAL: GPT 读取失败"; exit 1; }
P34=$(awk '$1 == "34" {print; exit}' /tmp/gpt-after.txt)
echo "$P34"
echo "$P34" | grep -qw vendor || { echo "FATAL: 34 号不是 vendor"; exit 1; }
echo "$P34" | grep -qE '879664 +1048570' || { echo "FATAL: 34 号范围不符"; exit 1; }
echo "$P34" | grep -qE ' 8300 ' || { echo "FATAL: 34 号类型不是 8300"; exit 1; }

awk '$1 ~ /^[0-9]+$/ && $1 <= 33' /tmp/gpt-before.txt > /tmp/gpt-before-1-33.txt
awk '$1 ~ /^[0-9]+$/ && $1 <= 33' /tmp/gpt-after.txt  > /tmp/gpt-after-1-33.txt
diff /tmp/gpt-before-1-33.txt /tmp/gpt-after-1-33.txt || {
    echo "FATAL: 分区 1-33 发生变化！"; exit 1
}
echo "校验通过：1-33 不变，34 = vendor/8300/879664..1048570 (659.8 MiB)"

echo "=== [5/6] 刷新内核分区视图 ==="
blockdev --rereadpt "$SDE" 2>/dev/null
partprobe "$SDE" 2>/dev/null
sleep 2
ls -l /dev/block/bootdevice/by-name/vendor 2>/dev/null || \
    ls -l /dev/block/sde34 2>/dev/null || \
    echo "NOTE: 内核未刷新，重启 TWRP 后再检查 vendor 块设备"

echo "=== [6/6] 完成（未格式化） ==="
echo "GPT 已写入；如后续需要挂载 vendor，请在 TWRP 界面中格式化该分区。"
echo "备份: $BK1 $BK2"
