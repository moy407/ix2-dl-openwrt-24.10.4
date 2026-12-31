#!/bin/bash
# 在 Linux 编译沙箱中运行：一键完成 ix2-dl / OpenWrt 24.10.4 适配与编译
# 用法：bash build.sh /path/to/openwrt-24.10.4 [--mirror]
set -e
# Windows/MSYS2 沙盘需要原生符号链接，否则 ln -s 会退化成复制并导致宿主工具链失效
export MSYS=winsymlinks:nativestrict

TOPDIR="${1:-./openwrt-24.10.4}"
PREP="$(cd "$(dirname "$0")" && pwd)"
PATCH="$PREP/../ix2-dl-24.10.4.patch"
MIRROR="${2:-}"

[ -d "$TOPDIR" ] || { echo "找不到源码目录: $TOPDIR"; exit 1; }
[ -f "$PATCH" ] || { echo "找不到补丁: $PATCH"; exit 1; }
TOPDIR="$(cd "$TOPDIR" && pwd)"
PATCH="$(cd "$(dirname "$PATCH")" && pwd)/$(basename "$PATCH")"
cd "$TOPDIR"

# MSYS2/Windows 沙盘适配：启用原生符号链接，并绕过 NTFS 大小写不敏感检查
case "$(uname -s)" in
  MSYS*|MINGW*|CYGWIN*)
    export MSYS=winsymlinks:nativestrict
    mkdir -p tmp/test.FS
    mkdir -p staging_dir/host/bin
    ln -sf /usr/bin/gcc staging_dir/host/bin/gcc
    ln -sf /usr/bin/g++ staging_dir/host/bin/g++
    # tar 解包时可能遇到指向后续文件的悬空符号链接，Windows 原生 symlink 不允许
    printf '#!/bin/sh\nMSYS=winsymlinks:lnk exec /usr/bin/tar "$@"\n' > staging_dir/host/bin/tar
    chmod +x staging_dir/host/bin/tar
    ;;
esac

if [ "$MIRROR" = "--mirror" ]; then
  echo "[1/6] 使用 GitHub 镜像 feeds"
  cp "$PREP/feeds.conf.mirror" feeds.conf.default
else
  echo "[1/6] 使用默认 feeds.conf.default（如卡住请重跑并加 --mirror）"
fi

echo "[2/6] 更新 / 安装 feeds"
./scripts/feeds update -a
./scripts/feeds install -a

echo "[3/6] 应用 ix2-dl 适配补丁"
if git apply --reverse --check "$PATCH" 2>/dev/null; then
  echo "      补丁已应用，跳过"
elif git apply --check "$PATCH"; then
  git apply "$PATCH"
else
  echo "补丁无法应用，存在冲突"; exit 1
fi

echo "[4/6] 生成 .config（kirkwood/generic + lenovo_ix2-dl）"
cat "$PREP/config.fragment" >> .config
make defconfig
grep -q 'CONFIG_TARGET_kirkwood_generic_DEVICE_lenovo_ix2-dl=y' .config || {
  echo "设备未进入 .config，请检查补丁与目标名"; exit 1;
}

mkdir -p "$PREP/tftp"

# 注意：OpenWrt 的 kernel-defaults.mk 用 ifneq ($(CONFIG_TARGET_ROOTFS_INITRAMFS),)
# 判断分支，命令行传 CONFIG_TARGET_ROOTFS_INITRAMFS=n 会被当成非空而误入 initramfs 分支，
# 生成 "{ ; ..." 非法 shell 语句。因此必须先编普通镜像，再单独编 initramfs，且永不传 =n。
echo "[5/6] 编译 sysupgrade.bin / factory.bin（落盘用，.config 默认不启用 initramfs）"
make -j"$(nproc)"
# 实际文件名含 rootfs 类型段，例如 ...-lenovo_ix2-dl-squashfs-sysupgrade.bin，
# 故用设备前缀整体匹配，避免猜错中间段
echo "      [落盘镜像清单]"
ls -lh bin/targets/kirkwood/generic/*lenovo_ix2-dl*
cp bin/targets/kirkwood/generic/*lenovo_ix2-dl* "$PREP/tftp/"

echo "[6/6] 编译 initramfs-uImage（仅内存试跑用）"
make -j"$(nproc)" V=s CONFIG_TARGET_ROOTFS_INITRAMFS=y
cp bin/targets/kirkwood/generic/*lenovo_ix2-dl*initramfs-uImage "$PREP/tftp/"

python3 "$PREP/verify_image.py" "$PREP/tftp" --dts "$TOPDIR/target/linux/kirkwood/files-6.6/arch/arm/boot/dts/marvell/kirkwood-lenovo-ix2-dl.dts"
echo "完成。TFTP 目录：$PREP/tftp"
