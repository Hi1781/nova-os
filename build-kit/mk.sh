#!/bin/bash
# NOVA OS 0.1 一键构建：混合 ISO + RAW 镜像 + SHA256
# 环境：Ubuntu 22.04，root 权限，可联网
set -euo pipefail
cd "$(dirname "$0")"
HERE=$PWD; WORK=$HERE/work; R=$WORK/rootfs; OUT=$HERE/../dist
K=5.15.0-208-generic
mkdir -p "$WORK" "$OUT" "$HERE/dl"

echo "== 0/7 工具链"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
  xorriso isolinux mtools dosfstools squashfs-tools grub-pc-bin grub-efi-amd64-bin \
  grub-common busybox-static cpio gdisk debootstrap

echo "== 1/7 根文件系统"
if [ ! -d "$R" ]; then
  debootstrap --variant=minbase --include=sudo,iproute2,kmod,systemd-sysv,udev \
    jammy "$R" http://mirrors.aliyun.com/ubuntu
fi
apt-get download "linux-image-$K" "linux-modules-$K" 2>/dev/null || true
dpkg-deb -x dl/linux-image-${K}_*.deb "$R"
dpkg-deb -x dl/linux-modules-${K}_*.deb "$R"
# 修复 usrmerge：模块包会把 /lib 变成实体目录
if [ -d "$R/lib" ] && [ ! -L "$R/lib" ]; then cp -a "$R/lib/." "$R/usr/lib/"; rm -rf "$R/lib"; ln -s usr/lib "$R/lib"; fi

echo "== 2/7 NOVA 覆盖层"
cp -a overlay/. "$R/"
chmod 755 "$R/usr/local/bin/nova-shell"
install -d "$R/etc/nova" "$R/var/lib/nova/layers" "$R/opt/nova"
echo "NOVA-PC" > "$R/etc/hostname"
printf 'PRETTY_NAME="NOVA OS 0.1 (初光)"\nNAME="NOVA OS"\nVERSION_ID="0.1"\nID=nova\nID_LIKE=ubuntu\n' > "$R/etc/os-release"
chroot "$R" id -u nova >/dev/null 2>&1 || chroot "$R" useradd -m -s /usr/local/bin/nova-shell -G sudo nova
echo "nova:nova" | chroot "$R" chpasswd
echo "nova ALL=(ALL) NOPASSWD:ALL" > "$R/etc/sudoers.d/nova"; chmod 440 "$R/etc/sudoers.d/nova"
install -d "$R/etc/systemd/system/getty@tty1.service.d" "$R/etc/systemd/system/serial-getty@ttyS0.service.d"
printf '[Service]\nExecStart=\nExecStart=-/sbin/agetty --autologin nova --noclear %%I $TERM\nType=simple\n' \
  > "$R/etc/systemd/system/getty@tty1.service.d/autologin.conf"
printf '[Service]\nExecStart=\nExecStart=-/sbin/agetty --autologin nova --keep-baud 115200,38400,9600 ttyS0 $TERM\nType=simple\n' \
  > "$R/etc/systemd/system/serial-getty@ttyS0.service.d/autologin.conf"
chroot "$R" systemctl enable getty@tty1 serial-getty@ttyS0 >/dev/null 2>&1 || true
chroot "$R" systemctl set-default multi-user.target >/dev/null 2>&1 || true
printf '# NOVA OS · 根分区由引导参数挂载\ntmpfs /tmp tmpfs defaults,nosuid,nodev 0 0\n' > "$R/etc/fstab"

echo "== 3/7 initramfs"
I=$WORK/irfs; rm -rf "$I"
mkdir -p "$I/bin" "$I/proc" "$I/sys" "$I/dev" "$I/run" "$I/newroot" "$I/mnt" "$I/ro" "$I/rw" "$I/usr/sbin" "$I/lib/x86_64-linux-gnu" "$I/lib64" "$I/lib/modules/$K"
cp /usr/bin/busybox "$I/bin/busybox"; chmod 755 "$I/bin/busybox"; ln -sf busybox "$I/bin/sh"
cp /usr/sbin/switch_root "$I/usr/sbin/"
cp /lib/x86_64-linux-gnu/libc.so.6 "$I/lib/x86_64-linux-gnu/"
cp /lib64/ld-linux-x86-64.so.2 "$I/lib64/"
echo "$K" > "$I/lib/modules/VERSION"
( cd "$R/lib/modules/$K" && for p in kernel/fs kernel/drivers/block kernel/drivers/ata kernel/drivers/scsi \
    kernel/drivers/virtio kernel/drivers/usb/core kernel/drivers/usb/host kernel/drivers/usb/storage kernel/lib; do
    [ -d "$p" ] && find "$p" -name '*.ko' -print0 | xargs -0 --no-run-if-empty cp --parents -t "$I/lib/modules/$K" || true
  done )
chroot "$R" depmod -b /work/irfs "$K" 2>/dev/null || true
install -m 755 overlay/initramfs/init "$I/init"
mkdir -p "$WORK/iso/nova"
( cd "$I" && find . -print0 | cpio --null -o -H newc 2>/dev/null | gzip -9 > "$WORK/iso/nova/initrd.img" )

echo "== 4/7 squashfs"
cp "$R/boot/vmlinuz-$K" "$WORK/iso/nova/vmlinuz"
mksquashfs "$R" "$WORK/iso/nova/rootfs.squashfs" -comp zstd -b 256K -noappend -wildcards \
  -e 'proc/*' -e 'sys/*' -e 'dev/*' -e 'tmp/*' -e 'var/lib/apt/lists/*' -e 'var/cache/apt/*' \
  -e 'usr/share/doc/*' -e 'usr/share/man/*' -e 'usr/share/locale/*' -e 'work/*' >/dev/null

echo "== 5/7 混合 ISO（El Torito BIOS + UEFI）"
install -d "$WORK/iso/boot/grub"
cat > "$WORK/iso/boot/grub/grub.cfg" <<EOF
set timeout=4
set default=0
insmod all_video
insmod gfxterm
terminal_output gfxterm
menuentry "NOVA OS 0.1 初光  ·  启动" {
    linux /nova/vmlinuz console=tty0 console=ttyS0,115200 root=/dev/ram0 rw
    initrd /nova/initrd.img
}
menuentry "NOVA OS 0.1  ·  安全模式" {
    linux /nova/vmlinuz console=tty0 console=ttyS0,115200 root=/dev/ram0 rw nomodeset
    initrd /nova/initrd.img
}
EOF
TMPDIR=/tmp grub-mkrescue --compress=xz -o "$OUT/nova-os-0.1-x86_64.iso" "$WORK/iso" -- -volid NOVA_0_1 >/dev/null

echo "== 6/7 RAW 磁盘镜像（GPT + ESP + 根分区，UEFI 引导）"
cat > /tmp/grub-efi.cfg <<EOF
set timeout=3
set default=0
search --label NOVA-ESP --set=root
menuentry "NOVA OS 0.1 初光 · 启动" {
    linux /nova/vmlinuz console=tty0 console=ttyS0,115200 root=/dev/ram0 rw
    initrd /nova/initrd.img
}
EOF
grub-mkstandalone -O x86_64-efi -o /tmp/BOOTX64.EFI \
  --modules="part_gpt part_msdos fat ext2 normal linux search search_label configfile echo" \
  "boot/grub/grub.cfg=/tmp/grub-efi.cfg"
IMG=$OUT/nova-os-0.1-x86_64.img
rm -f "$IMG"; truncate -s 1100M "$IMG"
sgdisk -Z "$IMG" >/dev/null
sgdisk -n 1:2048:+380M -t 1:EF00 -c 1:NOVA-ESP  "$IMG" >/dev/null
sgdisk -n 2:0:0      -t 2:8300 -c 2:NOVA-ROOT "$IMG" >/dev/null
P2=$(sgdisk -p "$IMG" | awk '/^ +2 /{print $2}')
mkfs.vfat -F32 -n NOVA-ESP --offset 2048 "$IMG" >/dev/null
O=$((2048*512))
mmd -i "$IMG@@$O" ::/EFI ::/EFI/BOOT ::/nova
mcopy -i "$IMG@@$O" /tmp/BOOTX64.EFI ::/EFI/BOOT/BOOTX64.EFI
mcopy -i "$IMG@@$O" "$WORK/iso/nova/vmlinuz"    ::/nova/vmlinuz
mcopy -i "$IMG@@$O" "$WORK/iso/nova/initrd.img" ::/nova/initrd.img
SECT=$((1100*1024*1024/512)); PARTB=$(( (SECT-P2)*512 ))
SZ=$(( PARTB/4096*4096 - 4096*8 ))
rm -f "$WORK/rootfs.ext4"; truncate -s $SZ "$WORK/rootfs.ext4"
mke2fs -q -t ext4 -L NOVA-ROOT "$WORK/rootfs.ext4" >/dev/null
printf 'mkdir /nova\nwrite %s /nova/rootfs.squashfs\n' "$WORK/iso/nova/rootfs.squashfs" > /tmp/dbg.cmd
debugfs -w -f /tmp/dbg.cmd "$WORK/rootfs.ext4" >/dev/null 2>&1
dd if="$WORK/rootfs.ext4" of="$IMG" bs=512 seek=$P2 conv=notrunc status=none

echo "== 7/7 SHA256"
( cd "$OUT" && sha256sum nova-os-0.1-x86_64.iso nova-os-0.1-x86_64.img | tee SHA256SUMS.txt )
echo "完成：$OUT"
