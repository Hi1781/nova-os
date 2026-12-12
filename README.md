NOVA OS
===

> 一个能同时原生运行 Windows / macOS / Linux / Android 四套系统的桌面操作系统。
> 当前版本 **0.1「初光」**：真实可启动的 x86_64 系统镜像，不是网页外壳，也不是单文件安装器。

## 这是什么

NOVA 想做的事只有一件：**让一台电脑同时是 Windows、macOS、Linux 和 Android，而且软件是原生跑起来的，不是模拟。**

- 主系统（NOVA 自己）常驻运行，开机直接进主系统；
- 主系统里有一个「工作台」，四套系统在同一屏里管理，随时切换、挂起、恢复；
- 软件可以直接在主系统里轻量运行（`exe / msi / msix / apk / aab / dmg / pkg / deb / rpm / pkg.tar.zst / AppImage / snap / flatpak` 十三种安装包）；
- 也可以进到对应的整机系统里，用那套系统自己的方式运行。

### 现在这个版本（0.1）到底做到了什么

| 能力 | 状态 |
| --- | --- |
| 真实内核启动、BIOS + UEFI 双启 | 已实测（qemu，串口日志留档） |
| 混合 ISO（ISO9660 + El Torito）+ RAW 磁盘镜像 | 已产出并校验 |
| 首次启动引导（5 步：语言 / 名称 / 时区 / 密码 / 完成） | 真实写入本机 |
| 锁屏 + 主桌面 + 工作台 + 设置 + 终端 + 文件库 + 装机工具 | 文本界面可用 |
| 改主机名 / 时区 / 密码，开机自动登录 | 真改，重启生效 |
| 真 bash、真目录浏览、真磁盘检测 | 可用 |
| `deb` 原生直通（dpkg） | 可用 |
| 图形界面（玻璃拟态桌面） | 目前只有 `web/` 里的 HTML 原型 |
| 自研内核 | 0.1 用的是 Linux 5.15（见「路线」） |
| Wine 翻译层 / ART 容器 / macOS 整机层 | 未打包进镜像 |
| 装机工具整盘重装流程 | 只有磁盘检测与说明 |

**不粉饰**：0.1 是「能开机、能登录、能进桌面、能动手改」的最小真系统，不是完成品。四系统同屏、十三种安装包直跑，都还是路线图上的事。

---

## 实测记录

```
BIOS 起 ISO：
  grub-pc → kernel 5.15.0-208 → initramfs → 找到 /nova/rootfs.squashfs
  → squashfs + overlay → switch_root → systemd → Hostname set to <NOVA-PC>
  → ttyS0 自动登录 → 首次启动引导 → 锁屏 → 主桌面

UEFI 起 RAW 镜像：
  OVMF → ESP 内 EFI/BOOT/BOOTX64.EFI → /nova/vmlinuz → 同上
```

自测命令：

```bash
# BIOS（ISO）
qemu-system-x86_64 -m 1024 -cdrom nova-os-0.1-x86_64.iso -boot d

# UEFI（RAW 镜像）
qemu-system-x86_64 -m 1024 -bios /usr/share/qemu/OVMF.fd \
  -drive file=nova-os-0.1-x86_64.img,format=raw,if=virtio
```

---

## 镜像与校验

| 文件 | 大小 | 说明 |
| --- | --- | --- |
| `nova-os-0.1-x86_64.iso` | 107 MB | ISO9660 + El Torito，BIOS/UEFI 双启，dd 进 U 盘即插即用 |
| `nova-os-0.1-x86_64.img` | 1.1 GB | GPT：ESP 380 MB + 根分区 687 MB，dd 进硬盘或 U 盘（UEFI 引导） |

```
0706abf4c3412e48032f49cd1fcb31b790c17afa4c54cb3293005cf1ed2ac17c  nova-os-0.1-x86_64.iso
704b73885ef6b3e1369bc39400a7bd1538b7fe9a1621d135cdff7204be23f95b  nova-os-0.1-x86_64.img
```

镜像不进仓库（GitHub 单文件 100 MB 限制），用 `build-kit/mk.sh` 一条命令重建。

```bash
sudo dd if=nova-os-0.1-x86_64.iso of=/dev/sdX bs=4M status=progress oflag=sync
```

---

## 架构

```
            ┌──────────────────────────── 主系统 NOVA ────────────────────────────┐
            │ nova-shell：首次引导 / 锁屏 / 主桌面 / 工作台 / 设置 / 终端 / 文件库  │
            ├─────────────────────────┬───────────────────────────────────────────┤
   轻量层    │ 原生直通 (deb/rpm/…)     │ 翻译层 (exe/msi) · 容器 (apk/aab)          │
            ├─────────────────────────┴───────────────────────────────────────────┤
   整机层    │ KVM + VFIO 显卡直通：Windows 11 · macOS(OpenCore) · Ubuntu · Android  │
            └─────────────────────────────────────────────────────────────────────┘
                 Linux 内核（0.1 复用 5.15；路线 A 将替换为自研 nova-kernel）
```

启动链路（0.1 已实现）：

```
UEFI/BIOS → grub → /nova/vmlinuz + /nova/initrd.img
        → initramfs：识别介质（iso9660 / ext4 / vfat）
        → 挂 squashfs 为只读下层 + tmpfs 为上层 → overlay
        → switch_root → systemd → agetty 自动登录 → nova-shell
```

---

## 目录结构

```
.
├── build-kit/
│   ├── mk.sh                        # 一键重建 ISO + IMG + SHA256
│   └── overlay/
│       ├── usr/local/bin/nova-shell  # 主系统（首次引导/锁屏/桌面/工作台，纯 bash）
│       └── initramfs/init            # 自写 initramfs
├── docs/
│   ├── 镜像说明.md
│   ├── 镜像构建详解.md
│   └── SHA256SUMS.txt
├── web/                              # 界面原型（单文件 HTML）
├── ROADMAP.md
└── LICENSE
```

`nova-shell` 与 `initramfs/init` 是整个系统里「属于 NOVA 自己的部分」，其余是 Ubuntu base 与 Linux 内核。

---

## 硬件与限制

- **架构**：仅 x86_64 + UEFI/BIOS。
- **macOS 整机层**：只可能跑在 Intel/AMD x86_64 上，靠 OpenCore 接管原版镜像；Apple Silicon 无解；NVIDIA 新卡无驱动，需要 AMD 卡或核显。
- **显卡直通**：整机层要独占 GPU（VFIO），同屏多系统时降级为共享帧。
- **不分发苹果代码**：装机流程只做「接管你自备的原版镜像 + 生成 OpenCore 配置（SMBIOS/kext）」。

---

## 路线

0.1 用的是 **路线 B（复用 Linux 内核 + 自研用户态）**，因为这是两年内能出 1.0 的唯一现实路径。

目标是 **路线 A（自研内核）**：nova-kernel 自研调度、内存、驱动框架，用户态全自研。这是五年量级的工程，从 0.2 起以「内核旁路」方式逐步替换：先换调度器与内存管理，再换驱动框架，最后换 IPC 与图形栈。

详细里程碑见 [ROADMAP.md](ROADMAP.md)。

---

## 构建

```bash
sudo ./build-kit/mk.sh
# 产物：nova-os-0.1-x86_64.iso / .img / SHA256SUMS.txt
```

环境：Ubuntu 22.04、root、可访问 Ubuntu 镜像源。全链路不含私有二进制。

---

## 许可证

**GNU Affero General Public License v3.0**，见 [LICENSE](LICENSE)。

选 AGPL 而不是 MIT/Apache 的原因很直接：NOVA 要做的是「一个系统」，如果允许闭源套壳成一个卖钱的发行版、再把改动藏起来，那这个项目就失去意义。AGPL 保证任何分发（包括作为网络服务提供）都必须开放对应源码。

---

## 参与

- 提 Issue 说清楚：你想要的四系统场景、你的硬件（CPU / 显卡 / 是否需要 macOS）、以及你能接受的性能损失。
- 提 PR 前先看 `docs/镜像构建详解.md`。构建链路是「内核包 + base 根文件系统 + 我们的 overlay」，改 overlay 就能改系统行为。
