#!/bin/sh
# 在 initramfs 串口 Shell 中一次性粘贴执行，把全部输出回传用于校准 DTS/分区
echo "===== IX2DL DIAG START ====="
echo "--- BOARD ---"
cat /tmp/sysinfo/board_name 2>/dev/null; cat /tmp/sysinfo/model 2>/dev/null
cat /etc/os-release 2>/dev/null | head -6
uname -a
echo "--- CMDLINE ---"
cat /proc/cmdline
echo "--- MTD ---"
cat /proc/mtd
echo "--- BLOCK ---"
cat /proc/partitions 2>/dev/null
ls -l /dev/sd* 2>/dev/null
echo "--- MEM ---"
cat /proc/meminfo | head -4
echo "--- NET ---"
ifconfig 2>/dev/null
cat /sys/class/net/eth0/address 2>/dev/null
echo "--- HWMON (adt7473) ---"
for d in /sys/class/hwmon/hwmon*; do
  echo "[$d]"; cat "$d/name" 2>/dev/null
  for f in "$d"/temp*_input "$d"/fan*_input "$d"/pwm*; do
    [ -f "$f" ] && echo "$(basename "$f")=$(cat "$f")"
  done
done
echo "--- DMESG KEY ---"
dmesg 2>/dev/null | grep -Ei 'sata|nand|orion_nand|egiga|eth0|adt7473|hwmon|ubi|usb|i2c|rtc|error|warn|fail' | tail -90
echo "--- UBOOT ENV (fw_printenv) ---"
fw_printenv 2>/dev/null | grep -E '^(bootargs|bootcmd|mtdparts|console|mainlineLinux|arcNumber|owrtboot|ipaddr|serverip)=' 
echo "===== IX2DL DIAG END ====="
