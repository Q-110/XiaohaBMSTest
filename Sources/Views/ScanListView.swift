import CoreBluetooth
import SwiftUI

/**
 * 扫描筛选模式
 */
enum ScanFilterMode: String, CaseIterable, Identifiable {
    case preferred = "小哈 / 天邦达"
    case all = "全部蓝牙"

    var id: String { rawValue }
}

/**
 * BLE 设备扫描列表主页面
 */
struct ScanListView: View {
    @ObservedObject var probeManager: BMSProbeManager
    @State private var filterMode: ScanFilterMode = .preferred
    @State private var selectedDevice: DiscoveredBLEDevice?

    private var visibleDevices: [DiscoveredBLEDevice] {
        switch filterMode {
        case .preferred:
            return probeManager.discoveredDevices.filter { device in device.isPreferred }
        case .all:
            return probeManager.discoveredDevices
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("扫描过滤", selection: $filterMode) {
                    ForEach(ScanFilterMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                if let stateAlert = bluetoothAlertText {
                    Text(stateAlert)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                }

                List(visibleDevices) { device in
                    Button {
                        selectedDevice = device
                    } label: {
                        DeviceScanRow(device: device)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.white.opacity(0.06))
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .background(Color(red: 0.05, green: 0.09, blue: 0.17).ignoresSafeArea())
            .navigationTitle("小哈 BMS 探测")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(probeManager.isScanning ? "停止" : "扫描") {
                        if probeManager.isScanning {
                            probeManager.stopScanning()
                        } else {
                            probeManager.startScanning()
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("刷新") {
                        probeManager.rescan()
                    }
                }
            }
            .navigationDestination(item: $selectedDevice) { device in
                DeviceDetailView(probeManager: probeManager, targetDevice: device)
            }
            .onAppear {
                probeManager.startScanning()
            }
        }
    }

    private var bluetoothAlertText: String? {
        switch probeManager.bluetoothState {
        case .poweredOn, .unknown, .resetting:
            return nil
        case .poweredOff:
            return "系统蓝牙已关闭"
        case .unauthorized:
            return "未授予蓝牙权限"
        case .unsupported:
            return "当前设备不支持低功耗蓝牙"
        @unknown default:
            return nil
        }
    }
}

/**
 * 扫描列表中单台蓝牙设备的行视图
 */
private struct DeviceScanRow: View {
    let device: DiscoveredBLEDevice

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text(device.displayName)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text("\(device.rssi) dBm")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                if let connectable = device.isConnectable {
                    StatusBadge(
                        text: connectable ? "可连接" : "仅广播",
                        tint: connectable ? .green : .red
                    )
                }
                if let broadcast = device.xiaohaBroadcast {
                    StatusBadge(text: "广播 \(broadcast.socPercent)%", tint: .cyan)
                }
                if !device.advertisedServiceUUIDs.isEmpty {
                    Text(device.advertisedServiceUUIDs.joined(separator: ", "))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if let manufacturerHex = device.manufacturerDataHex {
                Text("MFR \(manufacturerHex)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }
}

/**
 * 紧凑状态胶囊标签
 */
struct StatusBadge: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.16), in: Capsule())
    }
}
