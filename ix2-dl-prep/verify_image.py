#!/usr/bin/env python3
"""ix2-dl / OpenWrt 24.10.4 镜像静态校验（不依赖编译环境）

用法：
  python3 verify-image.py <tftp目录或镜像文件> [--dts <kirkwood-lenovo-ix2-dl.dts>]

检查项：
  1. uImage 头 magic / CRC / arch=ARM / type=Kernel / load=0x8000
  2. 内核大小不超过 kernel 分区 4 MiB
  3. 内嵌 DTB magic(0xd00dfeed) 与 totalsize
  4. DTS 分区表连续性、无重叠、U-Boot(0x0-0x100000) 只读保护
  5. factory.bin 中 kernel / UBI# 魔数位置与 NAND 布局一致
"""
import os
import re
import struct
import sys
import zlib

UIMAGE_MAGIC = 0x27051956
DTB_MAGIC = 0xD00DFEED
KERNEL_PART_OFF = 0x100000
KERNEL_PART_SIZE = 0x400000
UBI_PART_OFF = 0x500000
FACTORY_UBI_OFF = UBI_PART_OFF - KERNEL_PART_OFF  # 0x400000


def check_uimage(path):
    data = open(path, "rb").read()
    errs, notes = [], []
    if len(data) < 64:
        return [f"文件过短({len(data)}B)"], notes
    (magic, hcrc, ts, size, load, ep, dcrc, os_, arch, typ, comp) = struct.unpack(
        ">IIIIIIIBBBB", data[:32]
    )
    name = data[32:64].split(b"\0", 1)[0].decode("ascii", "replace")
    notes.append(f"uImage: name={name!r} size={size} load=0x{load:x} arch={arch} type={typ} comp={comp}")
    if magic != UIMAGE_MAGIC:
        errs.append(f"uImage magic 错误: 0x{magic:08x}")
    calc_h = zlib.crc32(data[:4] + b"\0" * 4 + data[8:64]) & 0xFFFFFFFF
    if hcrc != calc_h:
        errs.append(f"uImage 头 CRC 错误: 0x{hcrc:08x} != 0x{calc_h:08x}")
    if size + 64 > len(data):
        errs.append(f"uImage 声明数据 {size}B 超出文件 {len(data)}B")
    else:
        calc_d = zlib.crc32(data[64:64 + size]) & 0xFFFFFFFF
        if dcrc != calc_d:
            errs.append(f"uImage 数据 CRC 错误: 0x{dcrc:08x} != 0x{calc_d:08x}")
    if arch != 2:
        errs.append(f"arch 非 ARM(2): {arch}")
    if typ != 2:
        errs.append(f"type 非 Kernel Image(2): {typ}")
    if load != 0x8000:
        errs.append(f"load 地址非 0x8000: 0x{load:x}")
    if "initramfs" in os.path.basename(path):
        notes.append(f"initramfs 镜像 {size + 64}B，仅 TFTP 内存试跑，不写入 NAND 4MiB kernel 分区")
    elif size > KERNEL_PART_SIZE - 64:
        errs.append(f"内核 {size}B 超过 kernel 分区上限 {KERNEL_PART_SIZE - 64}B")
    else:
        notes.append(f"kernel 分区占用: {size + 64}/{KERNEL_PART_SIZE} B ({(size + 64) / 1024:.0f}/4096 KiB)")

    # 查找内嵌 DTB：从 uImage 数据尾部向前按 4 字节对齐搜索
    # 注意 DTB 紧跟数据末尾时，起始偏移未必与 (end-8) 同余，不能直接按 end-8 步进
    end = min(len(data), 64 + size)
    dtb = None
    magic_bytes = struct.pack(">I", DTB_MAGIC)
    off = data.rfind(magic_bytes, 64, end - 8)
    while off >= 64:
        if off % 4 == 0:
            totalsize = struct.unpack_from(">I", data, off + 4)[0]
            if 64 <= totalsize <= end - off:
                dtb = (off, totalsize)
                break
        off = data.rfind(magic_bytes, 64, off)
    if dtb is None:
        errs.append("未找到内嵌 DTB (magic 0xd00dfeed)")
    else:
        notes.append(f"DTB: uImage 内偏移 0x{dtb[0]:x}, totalsize={dtb[1]}B")
    return errs, notes


def check_factory(path):
    data = open(path, "rb").read()
    errs, notes = [], []
    notes.append(f"factory.bin 大小: {len(data)}B ({len(data) / 1048576:.2f} MiB)")
    if len(data) < 64:
        return [f"文件过短({len(data)}B)"], notes
    magic = struct.unpack_from(">I", data, 0)[0]
    if magic != UIMAGE_MAGIC:
        errs.append(f"factory.bin 起始非 uImage: 0x{magic:08x}")
    if len(data) < FACTORY_UBI_OFF + 4:
        errs.append("factory.bin 未包含 UBI 起始区")
    else:
        ubi = data[FACTORY_UBI_OFF:FACTORY_UBI_OFF + 4]
        if ubi != b"UBI#":
            errs.append(f"offset 0x{FACTORY_UBI_OFF:x} 非 UBI# 魔数: {ubi!r}")
        else:
            notes.append(f"UBI 镜像起点 0x{FACTORY_UBI_OFF:x} -> NAND 0x{UBI_PART_OFF:x} 正确")
    return errs, notes


def check_dts(path):
    text = open(path, encoding="utf-8").read()
    errs, notes = [], []
    parts = []
    for m in re.finditer(r"partition@([0-9a-fA-F]+)\s*\{([^}]*)\}", text):
        off = int(m.group(1), 16)
        body = m.group(2)
        label = re.search(r'label\s*=\s*"([^"]+)"', body)
        reg = re.search(r"reg\s*=\s*<\s*(0x[0-9a-fA-F]+|\d+)\s+(0x[0-9a-fA-F]+|\d+)\s*>", body)
        if not (label and reg):
            continue
        start = int(reg.group(1), 0)
        size = int(reg.group(2), 0)
        ro = "read-only" in body
        if start != off:
            errs.append(f"分区 {label.group(1)} reg 起始 0x{start:x} 与节点名 0x{off:x} 不符")
        parts.append((start, size, label.group(1), ro))
    parts.sort()
    if not parts:
        return ["未解析到任何分区"], notes
    pos = 0
    for start, size, label, ro in parts:
        if start < pos:
            errs.append(f"分区 {label} 与前序分区重叠")
        elif start > pos and start > 0x100000:
            errs.append(f"分区间隙: 0x{pos:x} -> 0x{start:x}")
        pos = start + size
        notes.append(f"  {label:12s} 0x{start:08x} + 0x{size:08x} {'RO' if ro else 'RW'}")
    if pos > 0x40000000:
        errs.append(f"分区总长 0x{pos:x} 超过 1GiB NAND")
    uboot = next((p for p in parts if p[2] == "uboot"), None)
    if not uboot or uboot[0] != 0 or uboot[1] > 0x100000 or not uboot[3]:
        errs.append("U-Boot 分区起点 0x0、只读且不超过 0x100000")
    kern = next((p for p in parts if p[2] == "kernel"), None)
    if not kern or kern[0] != KERNEL_PART_OFF or kern[1] != KERNEL_PART_SIZE:
        errs.append(f"kernel 分区应为 0x{KERNEL_PART_OFF:x}/0x{KERNEL_PART_SIZE:x}")
    for p in parts:
        if p[2] not in ("uboot", "uboot_env", "uboot_env2") and p[0] < 0x100000:
            errs.append(f"分区 {p[2]} 落入 U-Boot 保留区 0x0-0x100000")
    if text.count("{") != text.count("}"):
        errs.append("DTS 花括号不平衡")
    labels = re.findall(r"^\s*([A-Za-z_][A-Za-z0-9_]*)\s*:", text, re.M)
    dup = {x for x in labels if labels.count(x) > 1}
    if dup:
        errs.append(f"DTS 重复标签: {sorted(dup)}")
    return errs, notes


def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        return 2
    target = args[0]
    dts = None
    if "--dts" in args:
        dts = args[args.index("--dts") + 1]
    files = [target] if os.path.isfile(target) else sorted(
        os.path.join(target, f) for f in os.listdir(target)
    )
    if not files:
        print("没有可校验的文件")
        return 1
    total_err = 0
    for f in files:
        errs, notes = [], []
        name = os.path.basename(f)
        if name.endswith("-initramfs-uImage") or name.endswith("-initramfs-uImage.bin"):
            errs, notes = check_uimage(f)
        elif name.endswith("-factory.bin"):
            errs, notes = check_factory(f)
        elif name.endswith("-sysupgrade.bin"):
            notes.append(f"sysupgrade.bin 大小: {os.path.getsize(f)}B（tar 归档，含 kernel + rootfs）")
        if dts and name.endswith("-initramfs-uImage"):
            de, dn = check_dts(dts)
            errs += de
            notes += ["DTS 分区表:"] + dn
        print(f"\n=== {name} ===")
        for n in notes:
            print("  OK  " + n)
        for e in errs:
            print("  ERR " + e)
        total_err += len(errs)
    print(f"\n结论: {'通过' if total_err == 0 else f'失败 ({total_err} 项)'}")
    return 0 if total_err == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
