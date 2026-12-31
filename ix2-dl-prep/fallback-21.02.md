# 回退方案：21.02 社区成品（仅当 24.10.4 编译/试跑失败时）

## 适用条件

- 24.10.4 镜像编译不出来，或内存试跑出现无法校准的硬件问题；
- 能接受内核 5.4.143、2021 年停更、opkg 源失效。

## 成品来源（jdwl1o1/openwrt-len-ix2，2021-09-08）

- initramfs：`openwrt-21-02-defconfig-kirkwood-lenovo_ix2-dl-initramfs-uImage`（4,113,288 B）
- full sysupgrade：`openwrt-21-02-full-kirkwood-lenovo_ix2-dl-squashfs-sysupgrade.bin`（9,657,107 B，内含 KSMBD/NFS/SFTP/netatalk）
- 下载：`https://github.com/jdwl1o1/openwrt-len-ix2/releases/tag/21.02-release-ix2-dl`

## 注意：分区与 24.10.4 不同

21.02 社区版 kernel 分区是 **3MB（0x100000/0x300000）**、ubi 从 **0x400000** 开始；
因此若走回退，U-Boot 必须改回 3MB 读法（与 24.10 的 4MB 不兼容）：

```
setenv mainlineLinux yes
setenv arcNumber 1682
setenv console 'console=ttyS0,115200'
setenv mtdparts 'mtdparts=orion_nand:0x100000@0x0(u-boot)ro,0x20000@0xa0000(u-boot environment)ro,0x20000@0xc0000(u-boot environment2)ro,0x300000@0x100000(kernel),0x3f800000@0x400000(ubi)'
setenv owrt_bootargs_root 'root='
setenv owrtboot 'nand read.e 0x800000 0x100000 0x300000; setenv bootargs ${console} ${mtdparts} ${owrt_bootargs_root}; bootm 0x800000'
setenv bootcmd 'run owrtboot'
saveenv
```

TFTP 内存试跑与落盘步骤同 `uboot-commands.txt`（镜像名换成 21.02 的文件名）。
落盘后若装包：默认 `21.02-SNAPSHOT` opkg 源已失效，需改指 `downloads.openwrt.org/releases/21.02.7/packages/arm_xscale/base` 等归档源，或离线传 ipk。

## SMB3 配置

21.02 内核态 KSMBD 同样无 SMB1，配置键名与 24.10.4 一致（`smb3 encryption = disabled`、`server min protocol = SMB2_10`），可复用 `smb3-config.sh`。
