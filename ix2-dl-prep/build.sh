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

echo "[5/6] 编译 initramfs-uImage（仅内存试跑用）"
make -j"$(nproc)" CONFIG_TARGET_ROOTFS_INITRAMFS=y
# OpenWrt 设备 ID 为 lenovo_ix2-dl，文件名用下划线，勿写成 lenovo-ix2-dl
cp bin/targets/kirkwood/generic/*lenovo_ix2-dl-initramfs-uImage "$PREP/tftp/"

echo "[6/6] 编译 sysupgrade.bin / factory.bin（落盘用）"
# V=s 保证镜像阶段若失败能输出完整命令和错误（增量阶段日志量很小）
make -j"$(nproc)" V=s CONFIG_TARGET_ROOTFS_INITRAMFS=n || {
  echo "      [诊断] bin/targets/kirkwood/generic 内容："
  ls -lh bin/targets/kirkwood/generic/ || true
  exit 1
}
cp bin/targets/kirkwood/generic/*lenovo_ix2-dl-sysupgrade.bin "$PREP/tftp/"
cp bin/targets/kirkwood/generic/*lenovo_ix2-dl-factory.bin "$PREP/tftp/" 2>/dev/null || echo "      未生成 factory.bin（仅 sysupgrade.bin）"

python3 "$PREP/verify_image.py" "$PREP/tftp" --dts "$TOPDIR/target/linux/kirkwood/files-6.6/arch/arm/boot/dts/marvell/kirkwood-lenovo-ix2-dl.dts"
echo "完成。TFTP 目录：$PREP/tftp"
