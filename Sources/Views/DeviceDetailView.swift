import SwiftUI
import UIKit

/**
 * 设备探测详情页三栏页签
 */
private enum DetailTab: String, CaseIterable, Identifiable {
    case telemetry = "实时数据"
    case gatt = "GATT 服务"
    case logs = "原始日志"

    var id: String { rawValue }
}

/**
 * 设备探测与实时参数展示详情页
 */
struct DeviceDetailView: View {
    @ObservedObject var probeManager: BMSProbeManager
    let targetDevice: DiscoveredBLEDevice

    @State private var selectedTab: DetailTab = .telemetry
    @State private var copiedReport = false
    @State private var copiedLogs = false
    @State private var manualWriteTarget: DiscoveredCharacteristicInfo?
    @State private var manualInputText = ""
    @State private var manualIsHexMode = true

    var body: some View {
        VStack(spacing: 12) {
            headerPanel

            Picker("视图切换", selection: $selectedTab) {
                ForEach(DetailTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            Group {
                switch selectedTab {
                case .telemetry:
                    telemetryContent
                case .gatt:
                    gattContent
                case .logs:
                    logsContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(red: 0.05, green: 0.09, blue: 0.17).ignoresSafeArea())
        .navigationTitle(targetDevice.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if probeManager.connectionState == .idle {
                    Button("重连") {
                        probeManager.connect(to: targetDevice)
                    }
                } else {
                    Button("断开") {
                        probeManager.disconnect()
                    }
                }
            }
        }
        .sheet(item: $manualWriteTarget) { characteristic in
            manualWriteSheet(for: characteristic)
        }
        .onAppear {
            probeManager.connect(to: targetDevice)
        }
        .onDisappear {
            probeManager.disconnect()
        }
    }

    private var headerPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StatusBadge(text: probeManager.verdict.title, tint: verdictColor)
                Text(probeManager.connectionState.displayText)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                if probeManager.telemetry.protocolType != .none {
                    StatusBadge(text: probeManager.telemetry.protocolType.displayName, tint: .cyan)
                }
                Spacer(minLength: 4)
            }

            Text(probeManager.verdict.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)

            if let pinStatus = probeManager.pinStatus {
                Text(pinStatus.descriptionText)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.orange)
            }

            Button {
                UIPasteboard.general.string = probeManager.buildDiagnosticReport()
                copiedReport = true
                Task {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    copiedReport = false
                }
            } label: {
                HStack {
                    Image(systemName: copiedReport ? "checkmark" : "doc.on.doc")
                    Text(copiedReport ? "已复制诊断报告" : "一键复制诊断报告")
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(Color.accentColor.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
                .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal)
    }

    private var telemetryContent: some View {
        let data = probeManager.telemetry
        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                LazyVGrid(columns: columns, spacing: 10) {
                    MetricTile(title: "总电压", value: formatDouble(data.totalVoltageV, "%.2f V"))
                    MetricTile(title: "总电流", value: formatDouble(data.currentA, "%.2f A"))
                    MetricTile(title: "实时功率", value: formatDouble(data.powerW, "%.1f W"))
                    MetricTile(title: "SOC", value: formatDouble(data.socPercent, "%.0f%%"))
                    MetricTile(title: "SOH", value: formatDouble(data.sohPercent, "%.0f%%"))
                    MetricTile(title: "剩余容量", value: formatDouble(data.remainingCapacityAh, "%.2f Ah"))
                    MetricTile(title: "标称容量", value: formatDouble(data.nominalCapacityAh, "%.2f Ah"))
                    MetricTile(title: "循环次数", value: data.cycleCount.map { count in "\(count)" } ?? "")
                    if let broadcastSoc = data.broadcastSocPercent {
                        MetricTile(title: "广播电量", value: "\(broadcastSoc)%")
                    }
                    if let cellCount = data.cellCount, cellCount > 0 {
                        MetricTile(title: "电芯串数", value: "\(cellCount)S")
                    }
                }

                if data.chargingMosOn != nil || data.dischargingMosOn != nil || data.balancingActive != nil || data.softwareVersion != nil || data.hardwareModel != nil {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("保护板状态")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)

                        HStack(spacing: 8) {
                            if let charging = data.chargingMosOn {
                                StatusBadge(text: charging ? "充电 MOS 开" : "充电 MOS 关", tint: charging ? .green : .gray)
                            }
                            if let discharging = data.dischargingMosOn {
                                StatusBadge(text: discharging ? "放电 MOS 开" : "放电 MOS 关", tint: discharging ? .green : .gray)
                            }
                            if let limiting = data.limitingCurrent, limiting {
                                StatusBadge(text: "限流中", tint: .orange)
                            }
                            if let balancing = data.balancingActive {
                                StatusBadge(text: balancing ? "均衡中" : "未均衡", tint: balancing ? .cyan : .gray)
                            }
                        }

                        if data.hardwareModel != nil || data.softwareVersion != nil {
                            HStack(spacing: 16) {
                                if let hardware = data.hardwareModel {
                                    Text("型号 \(hardware)")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                if let software = data.softwareVersion {
                                    Text("固件 \(software)")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                }

                if !data.activeAlarms.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("当前告警")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange)
                        Text(data.activeAlarms.joined(separator: " / "))
                            .font(.footnote)
                            .foregroundStyle(.white)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                }

                if data.averageTempC != nil || data.ambientTempC != nil || data.mosfetTempC != nil || !data.displayTemperaturesC.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("温度")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)

                        HStack(spacing: 12) {
                            TemperatureChip(title: "平均", value: formatDouble(data.averageTempC, "%.1f°C"))
                            TemperatureChip(title: "环境", value: formatDouble(data.ambientTempC, "%.1f°C"))
                            TemperatureChip(title: "MOS", value: formatDouble(data.mosfetTempC, "%.1f°C"))
                        }

                        if !data.displayTemperaturesC.isEmpty {
                            let tempColumns = [
                                GridItem(.flexible(), spacing: 8),
                                GridItem(.flexible(), spacing: 8),
                                GridItem(.flexible(), spacing: 8),
                                GridItem(.flexible(), spacing: 8)
                            ]
                            LazyVGrid(columns: tempColumns, spacing: 8) {
                                ForEach(data.displayTemperaturesC.indices, id: \.self) { sensorIndex in
                                    TemperatureChip(
                                        title: "T\(sensorIndex + 1)",
                                        value: String(format: "%.1f°C", data.displayTemperaturesC[sensorIndex])
                                    )
                                }
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                }

                if !data.sortedCells.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("单体电压")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)

                        HStack(spacing: 12) {
                            MetricSummaryItem(
                                title: "最高",
                                value: data.maxCell.map { cell in String(format: "#%d %.3fV", cell.index, cell.voltageV) } ?? ""
                            )
                            MetricSummaryItem(
                                title: "最低",
                                value: data.minCell.map { cell in String(format: "#%d %.3fV", cell.index, cell.voltageV) } ?? ""
                            )
                            MetricSummaryItem(
                                title: "压差",
                                value: formatDouble(data.cellDeltaV, "%.3fV")
                            )
                        }

                        let cellColumns = [
                            GridItem(.flexible(), spacing: 8),
                            GridItem(.flexible(), spacing: 8),
                            GridItem(.flexible(), spacing: 8),
                            GridItem(.flexible(), spacing: 8)
                        ]
                        LazyVGrid(columns: cellColumns, spacing: 8) {
                            ForEach(data.sortedCells) { cell in
                                let isMax = data.maxCell?.index == cell.index
                                let isMin = data.minCell?.index == cell.index
                                let isBalancing = data.isCellBalancing(cell.index)
                                CellVoltageCard(
                                    index: cell.index,
                                    voltageV: cell.voltageV,
                                    isMax: isMax,
                                    isMin: isMin,
                                    isBalancing: isBalancing
                                )
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 20)
        }
    }

    private var gattContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(probeManager.services) { service in
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Service \(service.uuid)")
                            .font(.subheadline.monospaced().weight(.semibold))
                            .foregroundStyle(.cyan)

                        ForEach(service.characteristics) { characteristic in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(characteristic.uuid)
                                        .font(.caption.monospaced().weight(.medium))
                                        .foregroundStyle(.white)
                                    Spacer()
                                    Text(characteristic.propertiesText)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }

                                if let hexValue = characteristic.lastValueHex {
                                    Text(hexValue)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.green)
                                        .textSelection(.enabled)
                                }

                                if let asciiValue = characteristic.lastValueASCII, !asciiValue.isEmpty {
                                    Text(asciiValue)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }

                                HStack(spacing: 8) {
                                    if characteristic.canRead {
                                        Button("读") {
                                            probeManager.readCharacteristic(id: characteristic.id)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                    if characteristic.canNotify {
                                        Button(characteristic.isNotifying ? "退订" : "订阅") {
                                            probeManager.toggleNotify(id: characteristic.id)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                    }
                                    if characteristic.canWrite {
                                        Button("写") {
                                            manualWriteTarget = characteristic
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.mini)
                                    }
                                }
                            }
                            .padding(10)
                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 20)
        }
    }

    private var logsContent: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button(copiedLogs ? "已复制" : "复制日志") {
                    UIPasteboard.general.string = probeManager.buildRawLogsText()
                    copiedLogs = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        copiedLogs = false
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("清空") {
                    probeManager.clearLogs()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()
            }
            .padding(.horizontal)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(probeManager.logs.reversed()) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(BMSProbeManager.logTimeFormatter.string(from: entry.timestamp))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Text(entry.direction.rawValue)
                                    .font(.caption2.monospaced().weight(.bold))
                                    .foregroundStyle(logColor(entry.direction))
                                Text(entry.tag)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Text(entry.detail)
                                .font(.caption.monospaced())
                                .foregroundStyle(.white)
                                .textSelection(.enabled)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 20)
            }
        }
    }

    private func manualWriteSheet(for characteristic: DiscoveredCharacteristicInfo) -> some View {
        let modbusReadHex = TianPowerProtocol.hexString(from: TianPowerProtocol.buildModbusReadRequest())
        return NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("特征值 \(characteristic.uuid)")
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)

                Picker("格式", selection: $manualIsHexMode) {
                    Text("Hex").tag(true)
                    Text("ASCII").tag(false)
                }
                .pickerStyle(.segmented)

                TextField(manualIsHexMode ? "55 04 83 AA" : "$CheckPinCode$ ", text: $manualInputText)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)

                HStack(spacing: 8) {
                    Button("FF00 状态") {
                        manualIsHexMode = true
                        manualInputText = "55 04 83 AA"
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Modbus 唤醒") {
                        manualIsHexMode = false
                        manualInputText = "$CheckPinCode$ "
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Modbus 0300") {
                        manualIsHexMode = true
                        manualInputText = modbusReadHex
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button {
                    let sent = probeManager.sendManualPayload(
                        to: characteristic.id,
                        input: manualInputText,
                        isHexMode: manualIsHexMode
                    )
                    if sent {
                        manualWriteTarget = nil
                    }
                } label: {
                    Text("发送")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Spacer()
            }
            .padding()
            .navigationTitle("发送指令")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        manualWriteTarget = nil
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var verdictColor: Color {
        switch probeManager.verdict {
        case .pending:
            return .blue
        case .bestCase:
            return .green
        case .mediumCase:
            return .orange
        case .lockedCase:
            return .red
        }
    }

    private func logColor(_ direction: BLELogEntry.Direction) -> Color {
        switch direction {
        case .info:
            return .cyan
        case .adv:
            return .purple
        case .tx:
            return .yellow
        case .rx:
            return .green
        case .error:
            return .red
        }
    }

    private func formatDouble(_ value: Double?, _ format: String) -> String {
        guard let value else {
            return ""
        }
        return String(format: format, value)
    }
}

private struct MetricTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .frame(minHeight: 24, alignment: .leading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct TemperatureChip: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.footnote.monospacedDigit().weight(.medium))
                .foregroundStyle(.white)
                .frame(minHeight: 18, alignment: .leading)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct MetricSummaryItem: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .frame(minHeight: 16, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CellVoltageCard: View {
    let index: Int
    let voltageV: Double
    let isMax: Bool
    let isMin: Bool
    let isBalancing: Bool

    private var borderColor: Color {
        if isMax { return .orange }
        if isMin { return .cyan }
        if isBalancing { return .green }
        return Color.white.opacity(0.1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text("#\(index)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                if isBalancing {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 5, height: 5)
                }
            }
            Text(String(format: "%.3fV", voltageV))
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(borderColor, lineWidth: 1)
        )
    }
}
