#!/bin/sh
# 落盘并启动后执行：配置 KSMBD 仅 SMB2/SMB3（无 SMB1）、关闭 SMB3 加密保性能
set -e

CONF=/etc/ksmbd/ksmbd.conf
mkdir -p /etc/ksmbd
[ -f "$CONF" ] || cp /etc/ksmbd/ksmbd.conf.template "$CONF"

# 全局段：KSMBD 内核态不实现 SMB1；强制最低 SMB2_10，关闭加密/签名以保住 ~40MB/s
awk '
BEGIN {
  want["server min protocol"]="SMB2_10"
  want["server max protocol"]="SMB3_11"
  want["smb3 encryption"]="disabled"
  want["server signing"]="disabled"
}
/^\[/ && in_global { emit_missing(); in_global=0 }
/^\[global\]/ { in_global=1 }
{
  if (in_global) {
    line=$0
    for (k in want) {
      if (line ~ "^[[:space:]]*" k "[[:space:]]*=") {
        print "\t" k " = " want[k]
        seen[k]=1
        next
      }
    }
    print line
  } else print $0
}
END { if (in_global) emit_missing() }
function emit_missing(  k) {
  for (k in want) if (!seen[k]) print "\t" k " = " want[k]
}
' "$CONF" > "$CONF.new" && mv "$CONF.new" "$CONF"

# 共享目录示例（按实际硬盘调整路径）
mkdir -p /mnt/sda1
uci -q delete ksmbd.share_nas
uci set ksmbd.share_nas=share
uci set ksmbd.share_nas.name='nas'
uci set ksmbd.share_nas.path='/mnt/sda1'
uci set ksmbd.share_nas.read_only='0'
uci set ksmbd.share_nas.guest_ok='1'
uci commit ksmbd

/etc/init.d/ksmbd restart
echo "KSMBD 已启动：仅 SMB2.10 / SMB3.11，smb3 encryption = disabled"
grep -E 'server (min|max) protocol|smb3 encryption|server signing' "$CONF"
