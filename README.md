# XiaohaBMSTest（小哈天邦达 BMS 独立蓝牙探测工具）

单 Target iOS 蓝牙实测工具（仅占 1 个免费 Apple ID App ID，可与「誉风监控 + 灵动岛」共 3 个名额同时安装在 iPhone）。

## 功能范围

- **无过滤 BLE 扫描**：默认优先置顶小哈/天邦达前缀（`HB`/`TP`/`TBD`/`BAT1`），可切换查看全部蓝牙设备，展示 RSSI、广播电量与「可连接 / 仅广播」状态。
- **天邦达双协议自动探测与实时解码**：
  - 标准帧协议（Service `FF00` / Write `FF02` / Notify `FF01`、`FF03`）：轮询 `0x81`–`0x8A`，解码总电压、电流、功率、SOC/SOH、容量、循环、MOS 开关与均衡、多路温度及 1–24 串单体电压。
  - Modbus-over-BLE 协议（Write `FFD1` @ `FFD0` / Notify `FFF1` @ `FFF0`）：自动发送 `$CheckPinCode$ ` 唤醒并轮询 `0x0300` 实时寄存器，支持通知分包拼装与 PIN 握手识别。
- **GATT 服务枚举与原始抓包**：未命中公开协议时自动订阅自定义可通知特征值并读取可读特征值，支持手动发送 Hex / ASCII 指令与一键复制 Markdown 诊断报告。

## 一、GitHub Actions 云端打包无签名 IPA

1. 在 GitHub 新建一个独立仓库（例如 `XiaohaBMSTest`）。
2. 将本目录推送到 `main` 分支：
   ```powershell
   cd F:\webSpace\my-project\XiaohaBMSTest
   git init -b main
   git add .
   git commit -m "init XiaohaBMSTest"
   git remote add origin https://github.com/<你的用户名>/XiaohaBMSTest.git
   git push -u origin main
   ```
3. 打开仓库 **Actions** 页面，等待 `Build XiaohaBMSTest Unsigned IPA` 运行完成，在底部 **Artifacts** 下载 `XiaohaBMSTest-unsigned-ipa.zip`，解压得到 `XiaohaBMSTest-unsigned.ipa`。

## 二、Windows Sideloadly 免费安装到 iPhone

1. 打开 Sideloadly，连上 iPhone，将 `XiaohaBMSTest-unsigned.ipa` 拖入窗口并输入 Apple ID，点击 **Start** 安装。
2. 首次安装后若弹出未受信任提示，在 `设置 → 通用 → VPN与设备管理` 中信任开发者证书，并允许应用使用蓝牙。

## 三、实车测试步骤

1. 唤醒小哈 72114 电池（拧电门或插拔充电器），打开 **小哈BMS探测**。
2. 在扫描列表点击目标电池（通常以 `HB...SOCxx` 或 `TP` 开头）：
   - **最好情况**：顶部显示绿色「最好情况」，实时数据页秒级刷新电压、电流、功率、温度与每串单体电压。
   - **中等情况 / 锁死情况**：顶部显示对应判定标签，点击 **一键复制诊断报告** 保存或发回分析。
