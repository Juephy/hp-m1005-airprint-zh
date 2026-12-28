# HP LaserJet M1005 × ESP32-S3 AirPrint 中文固件 + 电脑端 600dpi RAW 转发

基于 [marion001/ESP32s3_N16R8-AirPrint](https://github.com/marion001/ESP32s3_N16R8-AirPrint)（commit `fa38783`，`23/12/2026`）的定制资料：

- 简体中文 Web UI 固件（保留原越南语 / 英语选项与文案不变）
- Windows 端 RAW-9100 转发工具（解决 M1005 在 Windows 下不出纸、以及 600dpi 图片打印问题）
- 局域网手机上传打印服务（600dpi，经 Windows 驱动渲染后转发）
- 前端源码补丁（可直接合入上游）

> 适用设备：HP LaserJet M1005（USB ID `03f0:3b17`，XQX 语言）+ ESP32-S3 N16R8 开发板。
> 固件 env：`hp`（`hp_p1006` profile）。

---

## 1. 固件 `firmware/`

| 文件 | 说明 |
| --- | --- |
| `firmware.bin` | 2,222,272 字节，在官方 `hp_p1006/firmware.bin` 基础上加入简体中文前端 |
| `bootloader.bin` / `partitions.bin` / `ota_data_initial.bin` | 首次烧录 / 专用烧录模式所需 |
| `flash.bat` | Windows 烧录脚本：`flash.bat COM10` |
| `manifest.json` / `version.json` / `SHA256SUMS` | 版本与校验信息 |

### 新增内容

- 语言选项：`Tiếng Việt` / `English` / `中文`（侧栏按钮），原 `VI | EN` 切换逻辑与 vi/en 文案逐字保留，选择持久化到 `localStorage`。
- 简体中文词典覆盖全部界面菜单、状态提示、错误信息、纸张名称、测试页、指示灯与按键指南；后端返回的越南语/英语消息由 `localizeServerMessage()` 在中文模式下映射为中文。
- 未改动固件 C 侧打印协议逻辑；固件内置的独立兜底 HTML 页（`/diagnostics` 等）仍为原越南语，正常加载主 Web UI 时不会出现。

### 烧录（USB 专用烧录模式）

本固件未走云端 OTA（上游 OTA 固定拉取 GitHub `version.json`，且 `normal` 模式不开放 8080 本地 OTA 端口）。

1. 数据线接 ESP32-S3 的 **UART/COM** 口，设备管理器确认端口号（如 `COM10`）。
2. 进入下载模式：**按住 BOOT → 短按 RST → 松开 BOOT**。
3. 执行 `flash.bat COM10`，等价于：

   ```bat
   esptool --chip esp32s3 --port COM10 --baud 460800 write_flash ^
     --flash_mode dio --flash_freq 80m --flash_size 16MB ^
     0x0 bootloader.bin 0x8000 partitions.bin 0xf000 ota_data_initial.bin 0x20000 firmware.bin
   ```

4. 完成后按 RST 或重新上电。默认保留已保存的 Wi-Fi / IP / 打印机名称（烧录范围不含 NVS 0x9000）。
5. 浏览器访问设备 IP（默认示例 `http://192.168.110.207/`），按 `Ctrl+F5` 强制刷新，点侧栏 **中文** 切换。

---

## 2. 电脑端 RAW-9100 转发 `pc-proxy/`

### 为什么需要

Windows 自带的 HP LaserJet M1005 Class Driver 走 RAW 9100 发给 ESP32 的 XQX 数据有两处不规范，M1005 会静默丢弃：

- 页头 `0x20000006=4`（手动进纸）而非 `7`（自动），`0x20000000=0` 而非 `1`；
- 每个 64 KiB JBIG 块重复携带 20 字节 BIH 与首块标志，后续块应改为 `0x40000003=1`。

`m1005_raw_proxy.py` 监听 `127.0.0.1:19101`，缓存一整个 Windows 打印任务，把 XQX 帧头重写为 foo2xqx / 固件规范格式，再转发到 ESP32 的 `:9100`。这样 Windows 驱动以 **600dpi** 渲染的图片可以正常打印。

### 文件

| 文件 | 说明 |
| --- | --- |
| `m1005_raw_proxy.py` | 转发器源码（仅标准库） |
| `m1005_raw_proxy.exe` | PyInstaller 单文件版 |
| `setup_local_proxy.ps1` / `.bat` | 安装驱动、添加本地端口打印机（`HP M1005 ESP32 RAW9100`）、启动转发器并打印测试页；需管理员运行 |
| `pc2_package/README.txt`、`m1005_pc2_package.zip` | 第二台电脑的免安装包（内含 Class Driver、exe 与安装脚本） |
| `phone_print_server.py` | 手机浏览器上传图片 → Windows 驱动 600dpi 渲染 → 转发器 → ESP32（HTTP 8080） |
| `setup_phone_print.ps1` / `.bat`、`print_image.ps1` | 手机打印服务的一键安装与渲染脚本 |
| `add_raw_printer.ps1` / `.bat` | 已有驱动时单独添加 RAW 打印机端口 |

### 使用前修改

脚本与源码里的以下值写死为作者环境，换网络 / 换机器需修改：

- `m1005_raw_proxy.py`：`PRINTER_IP = "192.168.110.207"`、`LISTEN_PORT = 19101`
- `setup_local_proxy.ps1`：`$printerIp`、`$name`、`$drv`
- `setup_local_proxy.ps1` / `setup_phone_print.ps1`：`$pythonw` 路径（默认指向 `C:\Users\LENOVO\.workbuddy\binaries\python\...\pythonw.exe`，有 `m1005_raw_proxy.exe` 时不会用到）

### 安装（本机）

1. 把 `pc-proxy/` 放在任意目录（不要只拷 `.bat`）。
2. 右键 `setup_local_proxy.bat` → 以管理员身份运行。
3. 打印时选择打印机 **HP M1005 ESP32 RAW9100**；照片/图片打印建议在驱动里选 600dpi。
4. 日志：同目录 `m1005_raw_proxy.log`。

### 手机 600dpi 打印

1. 管理员运行 `setup_phone_print.bat`。
2. 手机浏览器打开 `http://<电脑IP>:8080/`，上传图片打印。
3. 依赖本机同一局域网、电脑保持开机、`m1005_raw_proxy` 正在监听 19101。

---

## 3. 源码补丁 `source-patch/zh-i18n.patch`

针对上游 `fa38783` 的 `web/src/**` 改动（22 个文件，+939 / -136）：

```bash
git apply source-patch/zh-i18n.patch
cd web && npm ci && npm run check && npm test && npm run build
# 回到仓库根，重新生成内嵌前端资源并构建
python tools/gen_web.py
python -m platformio run -e hp
```

补丁只涉及前端 `web/src`，不修改固件 C 代码。

---

## 4. 已知限制

- 上游 Web UI 上传图片打印仍受固件端固定 300dpi 渲染限制；600dpi 需通过 `pc-proxy` 走 Windows 驱动。
- 手机打印服务仅支持图片（JPG/PNG 等，经 `print_image.ps1` 渲染）。
- `ota.notes` 来自上游 `version.json`，未翻译。
- 固件 C 侧兜底页面未汉化。

## 5. 致谢与许可

- 固件来自 [marion001/ESP32s3_N16R8-AirPrint](https://github.com/marion001/ESP32s3_N16R8-AirPrint)，遵循 GPLv3（见 `LICENSE`）；`tools`、`components` 等版权归原作者。
- 转发器与手机打印脚本为本仓库新增，按现状提供，无担保。

---

## English summary (for upstream author)

This repository contains a community customization of `marion001/ESP32s3_N16R8-AirPrint` (commit `fa38783`, profile `hp` for HP LaserJet M1005):

- `firmware/`: prebuilt `hp` firmware with an added **Simplified Chinese** Web UI (existing Vietnamese/English strings and behaviour unchanged). `source-patch/zh-i18n.patch` contains the `web/src` changes only, ready to apply on top of `fa38783`.
- `pc-proxy/`: a Windows RAW-9100 relay (`m1005_raw_proxy.py`) that normalizes the XQX framing emitted by the Windows HP LaserJet M1005 Class Driver (`0x20000006=7`, `0x20000000=1`, later 64 KiB JBIG blocks use `0x40000003=1`) before forwarding to the ESP32 `:9100`, plus a small LAN web page that prints images at 600 dpi through the Windows driver.

Feedback / motivation: the M1005 prints fine from the ESP32 bridge, but direct jobs from Windows are silently dropped by the printer because of the non-canonical XQX headers; normalizing them makes Windows and 600 dpi photo printing work reliably. The Chinese UI is a pure i18n addition and does not touch the C firmware or printing logic.
