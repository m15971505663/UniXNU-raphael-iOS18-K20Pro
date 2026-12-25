# AGENTS.md — UniXNU-raphael-iOS18-K20Pro

> iOS 18.7.8 (22H352, iPhone11,8 userland) + Heartwood xnu-11215.81.4 on Redmi K20 Pro / Mi 9T Pro (`raphael`, SM8150, Adreno 640).

## 仓库定位与远端

- 本项目是 `jackyhowh/UniXNU-raphael` fork（iOS18 线）的 raphael 适配 fork。
- `origin`：`m15971505663/UniXNU-raphael-iOS18-K20Pro`（主提交目标）。
- `upstream`：`Gsjsjzhznsz/UniXNU-raphael-iOS18-K20Pro`（仅同步参考）。
- 分支 `main`；提交前保持 `git status` 干净，小步提交并写清验证结果。

## 目录速览

| 路径 | 用途 |
|---|---|
| `xnu/patches-11215/` | Heartwood 补丁系列（当前最新编号到 0307 左右；raphael 0260 board/keys/touch、0261 A640 GPU、0262 RTC/battery、0224/0282 fb screenshot、0302 geoblock、0303 usbctl 等） |
| `xnu/gpu-abi/` | 内核-用户态 GPU ABI |
| `tools/raphael/` | `mkboot-raphael.sh`、`touch-test/`、`chlorophyll/`、`bgmtl-env/`、`usblink.sh`、`mkadt.py`、`raphael-base.adt`（12964B 已知可启动）、`shot2png.py`（在 `tools/macos/`）、`check-patch-series.py` 等 |
| `tools/renegade/` | iOS root 构建器（Renegade / PAC strip / jailbreak 等；Linux 构建需 root + loop mount） |
| `tools/mkadt.py`, `tools/adt-gpufw.py` | Apple Device Tree 生成 / GPU 固件写入 ADT |
| `patches/`, `board.toml`, `scripts/` | Project Aloha UEFI + UniXNU + DarwinBoot 固件构建（Android boot header v0 / FAT32 ramdisk） |
| `.github/workflows/` | CI：`xnu.yml`（macOS runner 内核）、`firmware-only.yml`、`ios18-root.yml`、`ios18-root-mirror.yml`、`bgmtl-env.yml`、`macos15-*.yml`（实验） |
| `docs/` | `IOS18.md`、`DUALBOOT-STATUS-20261119.md`、`STORAGE-AND-PERSISTENCE.md`、`PLAN-B-REC-IOS18.md`、`HANDOVER-GPU-SCANOUT.md`、`FORK-SCAN-AND-BUGS.md`、`USBCTL.md`、`GEOBLOCK.md` 等 |

## 构建与 CI

- **内核**：只能在 GitHub Actions `macos-15-intel` 上构建（`xnu.yml`，默认 macOS 15.3 / DEVELOPMENT / SWEET）。
  ```bash
  gh workflow run xnu.yml -R m15971505663/UniXNU-raphael-iOS18-K20Pro
  # 产物 artifact: xnu-kernel
  ```
  本地只做语法/补丁检查：`python3 tools/raphael/check-patch-series.py`。
- **Firmware**：`firmware-only.yml`（Ubuntu runner）依赖 `kernel_run_id`，输出 base boot image（`variant=full`）。
- **打包 boot 镜像**：`tools/raphael/mkboot-raphael.sh BASE.img KERNEL ADT OUT.img`（Linux/WSL；需要 `mtools`；ADT 优先用 `tools/raphael/raphael-base.adt`，不要随意用 12604B 新生版本）。
- **rootfs**：`ios18-root.yml`（Ubuntu 24.04 runner；输入 `size`、`ssh_pubkey`、`gpu_firmware_url`、`jobs`）。
  - **`ssh_pubkey` 必须填写自己的公钥**；留空则镜像不安装 `authorized_keys`、不启动 dropbear。
  - 默认 `size=215437m` 是全 userdata 稀疏根卷；小卷用 `20g`。
  - `ios18-root-mirror.yml` 将 root artifact 切成 1.9GiB release chunks。
- 触发推送路径：对 `xnu/patches-11215/**`、`wifi/lx/**`、`tools/mk-ath10k.py`、`tools/geoblock/**`、`.github/workflows/xnu.yml` 的 push 会自动跑 `xnu.yml`（注意修改 workflow 文件需要 `workflow` scope 的 GitHub token）。
- 不要在仓库提交 Apple IPSW/rootfs/Apple DeviceTree/macOS SDK 私有头/Qualcomm 固件；仓库不包含它们。

## 必须遵守的约定 / 安全规则

1. **任何写手机分区的操作必须先确认**：`fastboot flash/erase/format`、改 GPT、刷 rootfs/recovery/boot；首次验证优先 `fastboot boot` 临时启动。
2. **禁止 `fastboot fetch`**（在 raphael ABL 上会挂死 bootloader）；读取 `getvar all` 重定向到文件，不要接 `| head`。
3. **禁止运行作者遗留的含硬编码路径/口令脚本**：`tools/raphael/wifi-test-run.sh`、`capfast.py`；只用自己的密钥与清理后的脚本。
4. `geoblock`（`sweet_geoblock`）默认屏蔽中国大陆 IPv4/IPv6；境内日用必须关闭/确认（`geoblock=0`）。
5. 不改/不使用 `tools/renegade/chlorophyll/prebuilt/` 及 `berga_tools.py` 等未从源码验证的二进制，除非核对上游 release SHA256 或自行构建。
6. 不传播 Apple 镜像与私有数据；仅自有设备授权研究。
7. 涉及 GPU scanout/合成改动前读 `docs/HANDOVER-GPU-SCANOUT.md`、`docs/FORK-SCAN-AND-BUGS.md`，按证据链迭代。

## 设备与调试要点

- 设备 `raphael`（SM8150，主测试机 K20 Pro 尊享版）；当前测试机为 Android 11 / MIUI 12.5.6，解锁 BL。
- 临时 TWRP：`fastboot boot twrp-3.7.0_9-0-raphael.img`（当前固件可用）；`3.7.1_12-1` 在当前 Android 11 固件会落到 Android。
- USB 调试链路：内核 CDC-ECM (`sweetusb=2`) → 主机 192.168.7.1 / 手机 192.168.7.2；`tools/raphael/usblink.sh up/log/ssh`（SSH 默认密钥 `~/.ssh/raphael_ios_ed25519` 或 `RAPHAEL_SSH_KEY`）。
- 内核日志：UDP 5140（`tools/raphael/usblink.sh log`）；iOS 无 dmesg。
- 软件截图：`kern.sweet_fb_shot`（补丁 0224 + 0282；root-only；`kern.sweet_fb_shot_scale` 2..8，默认 3）→ `python3 tools/macos/shot2png.py RAW OUT.png`；rootfs 有 `sweetshot`/`sweettouch` 时优先。
- 常见启动参数见 `docs/IOS18.md`、`docs/HANDOVER-GPU-SCANOUT.md`；硬件事实见 `README.md`、`docs/IOS18.md`、`docs/HANDOVER-*`。
- 当前 Android 备份（本机操作机 `备份/raphael-backup-20261225-234843/`）不在本仓库，勿移入仓库。

## 当前优先方向（按功能清单）

1. Wi-Fi Settings 灰：`IO80211SkywalkInterface` / CoreWiFi 能力位 / stub 补全（参考 docs/DUALBOOT-STATUS）。
2. 显示/合成稳定性：scanout 黑块、帧率/帧同步（0282/0283/0284 等）。
3. 从 HakiOS/ios-raphael 移植缺失子系统：蜂窝、音频、相机、蓝牙、传感器（需适配 xnu-11215 与 boot 链）。
4. 双系统/存储：iOS18 root 与 `darwin` 资源偏移冲突（Plan-B/`iosroot`），HFS+ 无 journal 风险。
5. 每次改动记录：镜像 SHA256、CI run、boot-args、实机现象与结论。

## 参考

- 项目工作区总指导：`/home/zengfan/文档/默认项目/k20pro/AGENTS.md`
- 四仓库代码阅读报告：`/home/zengfan/文档/默认项目/k20pro/代码阅读报告/`
- 日用功能验收清单：`/home/zengfan/文档/默认项目/k20pro/功能清单.md`
- 刷机/调试/救砖 skills：`k20pro-raphael-debug`、`k20pro-raphael-unbrick`
