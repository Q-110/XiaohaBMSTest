import CoreBluetooth
import Foundation

/**
 * 扫描到的 BLE 设备及其原始广播详情
 */
struct DiscoveredBLEDevice: Identifiable, Equatable, Hashable {
    let id: UUID
    var name: String
    var localName: String?
    var rssi: Int
    var isConnectable: Bool?
    var advertisedServiceUUIDs: [String]
    var manufacturerDataHex: String?
    var serviceDataHex: [String: String]
    var xiaohaBroadcast: XiaohaBroadcastInfo?
    var isPreferred: Bool
    var lastSeenAt: Date

    var displayName: String {
        if let localName, !localName.isEmpty {
            return localName
        }
        if !name.isEmpty {
            return name
        }
        return String(id.uuidString.prefix(8))
    }
}

/**
 * 已发现的 GATT 特征值展示模型
 */
struct DiscoveredCharacteristicInfo: Identifiable, Equatable {
    let id: String
    let serviceUUID: String
    let uuid: String
    let propertiesText: String
    let canRead: Bool
    let canWrite: Bool
    let canNotify: Bool
    var isNotifying: Bool
    var lastValueHex: String?
    var lastValueASCII: String?
}

/**
 * 已发现的 GATT 服务分组模型
 */
struct DiscoveredServiceInfo: Identifiable, Equatable {
    let id: String
    let uuid: String
    let isPrimary: Bool
    var characteristics: [DiscoveredCharacteristicInfo]
}

/**
 * 原始蓝牙收发日志条目
 */
struct BLELogEntry: Identifiable, Equatable {
    enum Direction: String {
        case info = "INFO"
        case adv = "ADV"
        case tx = "TX"
        case rx = "RX"
        case error = "ERR"
    }

    let id = UUID()
    let timestamp: Date
    let direction: Direction
    let tag: String
    let detail: String
}

/**
 * 当前探测连接状态
 */
enum ProbeConnectionState: Equatable {
    case idle
    case connecting
    case discovering
    case connected
    case failed(String)

    var displayText: String {
        switch self {
        case .idle:
            return "未连接"
        case .connecting:
            return "连接中"
        case .discovering:
            return "枚举服务中"
        case .connected:
            return "已连接"
        case .failed(let message):
            return "连接失败 \(message)"
        }
    }
}

/**
 * CoreBluetooth 探测引擎 负责无过滤扫描 天邦达双协议自动轮询 原始报文抓包与诊断报告生成
 */
@MainActor
final class BMSProbeManager: NSObject, ObservableObject {
    private static let maxLogCount = 300
    private static let probeTimeoutSeconds: UInt64 = 6_000_000_000
    private static let commandSpacingNanoseconds: UInt64 = 80_000_000
    private static let pollIntervalNanoseconds: UInt64 = 1_000_000_000
    private static let modbusWakeDelayNanoseconds: UInt64 = 600_000_000

    static let logTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    @Published private(set) var bluetoothState: CBManagerState = .unknown
    @Published private(set) var isScanning = false
    @Published private(set) var discoveredDevices: [DiscoveredBLEDevice] = []

    @Published private(set) var activeDevice: DiscoveredBLEDevice?
    @Published private(set) var connectionState: ProbeConnectionState = .idle
    @Published private(set) var services: [DiscoveredServiceInfo] = []
    @Published private(set) var telemetry = BMSTelemetry()
    @Published private(set) var verdict: ProbeVerdict = .pending
    @Published private(set) var pinStatus: ModbusPinStatus?
    @Published private(set) var logs: [BLELogEntry] = []

    private var centralManager: CBCentralManager!
    private var peripheralMap: [UUID: CBPeripheral] = [:]
    private var deviceMap: [UUID: DiscoveredBLEDevice] = [:]
    private var activePeripheral: CBPeripheral?
    private var characteristicMap: [String: CBCharacteristic] = [:]

    private var pendingDiscoveryServiceCount = 0
    private var hasCompletedDiscovery = false
    private var hasReceivedUnparsedNotify = false
    private var probeTimedOut = false
    private var activeProtocol: TianPowerProtocolType = .none
    private var modbusAssembler = ModbusFrameAssembler()

    private var pollingTask: Task<Void, Never>?
    private var probeTimeoutTask: Task<Void, Never>?
    private var pendingScanOnPowerOn = false

    override init() {
        super.init()
        centralManager = CBCentralManager(delegate: self, queue: nil)
    }

    /**
     * 开始无过滤 BLE 扫描并实时刷新设备广播数据
     */
    func startScanning() {
        guard centralManager.state == .poweredOn else {
            pendingScanOnPowerOn = true
            return
        }
        pendingScanOnPowerOn = false
        isScanning = true
        centralManager.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
        )
    }

    /**
     * 停止 BLE 扫描
     */
    func stopScanning() {
        pendingScanOnPowerOn = false
        if isScanning {
            centralManager.stopScan()
            isScanning = false
        }
    }

    /**
     * 清空已扫描列表并重新扫描
     */
    func rescan() {
        deviceMap.removeAll()
        discoveredDevices = []
        stopScanning()
        startScanning()
    }

    /**
     * 连接选中的 BLE 设备并进入自动协议探测流程
     */
    func connect(to device: DiscoveredBLEDevice) {
        disconnect()
        stopScanning()

        activeDevice = device
        telemetry = BMSTelemetry()
        telemetry.broadcastBatteryNo = device.xiaohaBroadcast?.batteryNo
        telemetry.broadcastSocPercent = device.xiaohaBroadcast?.socPercent
        services = []
        characteristicMap.removeAll()
        logs.removeAll()
        pinStatus = nil
        hasCompletedDiscovery = false
        hasReceivedUnparsedNotify = false
        probeTimedOut = false
        activeProtocol = .none
        modbusAssembler.reset()

        appendLog(.adv, tag: device.displayName, detail: broadcastSummaryLine(for: device))

        if device.isConnectable == false {
            connectionState = .idle
            refreshVerdict()
            appendLog(.info, tag: "CONNECT", detail: "广播标记不可连接")
            return
        }

        guard let peripheral = peripheralMap[device.id] else {
            connectionState = .failed("设备句柄已失效")
            refreshVerdict()
            return
        }

        activePeripheral = peripheral
        peripheral.delegate = self
        connectionState = .connecting
        refreshVerdict()
        appendLog(.info, tag: "CONNECT", detail: "发起连接 \(device.displayName)")
        centralManager.connect(peripheral, options: nil)
    }

    /**
     * 断开当前连接的设备并停止轮询任务
     */
    func disconnect() {
        pollingTask?.cancel()
        pollingTask = nil
        probeTimeoutTask?.cancel()
        probeTimeoutTask = nil

        if let peripheral = activePeripheral {
            centralManager.cancelPeripheralConnection(peripheral)
        }
        activePeripheral = nil
        connectionState = .idle
    }

    /**
     * 读取指定 GATT 特征值
     */
    func readCharacteristic(id characteristicKey: String) {
        guard let peripheral = activePeripheral,
              let characteristic = characteristicMap[characteristicKey] else {
            return
        }
        appendLog(.tx, tag: characteristic.uuid.uuidString, detail: "READ")
        peripheral.readValue(for: characteristic)
    }

    /**
     * 切换指定 GATT 特征值的通知订阅状态
     */
    func toggleNotify(id characteristicKey: String) {
        guard let peripheral = activePeripheral,
              let characteristic = characteristicMap[characteristicKey] else {
            return
        }
        let targetState = !characteristic.isNotifying
        appendLog(
            .info,
            tag: characteristic.uuid.uuidString,
            detail: targetState ? "开启 Notify" : "关闭 Notify"
        )
        peripheral.setNotifyValue(targetState, for: characteristic)
    }

    /**
     * 向指定 GATT 特征值发送自定义十六进制或 ASCII 文本
     */
    func sendManualPayload(
        to characteristicKey: String,
        input: String,
        isHexMode: Bool
    ) -> Bool {
        guard let peripheral = activePeripheral,
              let characteristic = characteristicMap[characteristicKey] else {
            return false
        }
        let payload: Data
        if isHexMode {
            guard let parsed = TianPowerProtocol.data(fromHex: input) else {
                appendLog(.error, tag: "WRITE", detail: "无效十六进制输入 \(input)")
                return false
            }
            payload = parsed
        } else {
            guard !input.isEmpty, let encoded = input.data(using: .utf8) else {
                return false
            }
            payload = encoded
        }
        writePayload(payload, to: characteristic, on: peripheral)
        return true
    }

    /**
     * 清空原始日志列表
     */
    func clearLogs() {
        logs.removeAll()
    }

    /**
     * 生成包含广播包 GATT 树 判定结论与原始报文流水的 Markdown 诊断报告
     */
    func buildDiagnosticReport() -> String {
        var lines: [String] = []
        lines.append("# 小哈天邦达 BMS 蓝牙探测报告")
        lines.append("")
        lines.append("## 判定结论")
        lines.append("- 结论: \(verdict.title)")
        lines.append("- 状态: \(verdict.detail)")
        if activeProtocol != .none {
            lines.append("- 匹配协议: \(activeProtocol.displayName)")
        }
        if let pinStatus {
            lines.append("- PIN 状态: \(pinStatus.descriptionText)")
        }

        if let device = activeDevice {
            lines.append("")
            lines.append("## 设备与广播信息")
            lines.append("- 名称: \(device.displayName)")
            if let localName = device.localName, !localName.isEmpty {
                lines.append("- LocalName: \(localName)")
            }
            lines.append("- RSSI: \(device.rssi) dBm")
            if let connectable = device.isConnectable {
                lines.append("- 可连接: \(connectable ? "是" : "否")")
            }
            if let broadcast = device.xiaohaBroadcast {
                lines.append("- 小哈编号: \(broadcast.batteryNo)")
                lines.append("- 广播电量: \(broadcast.socPercent)%")
            }
            if !device.advertisedServiceUUIDs.isEmpty {
                lines.append("- 广播 Service UUIDs: \(device.advertisedServiceUUIDs.joined(separator: ", "))")
            }
            if let manufacturerHex = device.manufacturerDataHex {
                lines.append("- Manufacturer Data: `\(manufacturerHex)`")
            }
            if !device.serviceDataHex.isEmpty {
                let formattedServiceData = device.serviceDataHex
                    .sorted { lhs, rhs in lhs.key < rhs.key }
                    .map { pair in "\(pair.key)=\(pair.value)" }
                    .joined(separator: "; ")
                lines.append("- Service Data: `\(formattedServiceData)`")
            }
        }

        if telemetry.hasDecodedLiveData {
            lines.append("")
            lines.append("## 已解码实时参数")
            if let soc = telemetry.socPercent {
                lines.append(String(format: "- SOC: %.0f%%", soc))
            }
            if let voltage = telemetry.totalVoltageV {
                lines.append(String(format: "- 总电压: %.2f V", voltage))
            }
            if let current = telemetry.currentA {
                lines.append(String(format: "- 总电流: %.2f A", current))
            }
            if let power = telemetry.powerW {
                lines.append(String(format: "- 实时功率: %.1f W", power))
            }
            if let soh = telemetry.sohPercent {
                lines.append(String(format: "- SOH: %.0f%%", soh))
            }
            if let software = telemetry.softwareVersion {
                lines.append("- 软件版本: \(software)")
            }
            if let hardware = telemetry.hardwareModel {
                lines.append("- 硬件型号: \(hardware)")
            }
            if let delta = telemetry.cellDeltaV {
                lines.append(String(format: "- 单体压差: %.3f V", delta))
            }
            if !telemetry.sortedCells.isEmpty {
                let cellList = telemetry.sortedCells
                    .map { item in String(format: "#%d=%.3fV", item.index, item.voltageV) }
                    .joined(separator: " ")
                lines.append("- 单体电压: \(cellList)")
            }
        }

        lines.append("")
        lines.append("## GATT 服务结构")
        for service in services {
            lines.append("- Service `\(service.uuid)`")
            for characteristic in service.characteristics {
                var entry = "  - Char `\(characteristic.uuid)` [\(characteristic.propertiesText)]"
                if let hex = characteristic.lastValueHex {
                    entry += " val=`\(hex)`"
                }
                if let ascii = characteristic.lastValueASCII, !ascii.isEmpty {
                    entry += " ascii=\"\(ascii)\""
                }
                lines.append(entry)
            }
        }

        lines.append("")
        lines.append("## 原始通信日志")
        lines.append("```")
        for entry in logs.suffix(80) {
            let timeText = Self.logTimeFormatter.string(from: entry.timestamp)
            lines.append("[\(timeText)] [\(entry.direction.rawValue)] \(entry.tag): \(entry.detail)")
        }
        lines.append("```")
        return lines.joined(separator: "\n")
    }

    /**
     * 导出全部原始日志文本用于剪贴板复制
     */
    func buildRawLogsText() -> String {
        logs.map { entry in
            let timeText = Self.logTimeFormatter.string(from: entry.timestamp)
            return "[\(timeText)] [\(entry.direction.rawValue)] \(entry.tag): \(entry.detail)"
        }.joined(separator: "\n")
    }

    private func writePayload(_ payload: Data, to characteristic: CBCharacteristic, on peripheral: CBPeripheral) {
        let writeType: CBCharacteristicWriteType = characteristic.properties.contains(.writeWithoutResponse)
            ? .withoutResponse
            : .withResponse
        let hexText = TianPowerProtocol.hexString(from: payload)
        appendLog(.tx, tag: characteristic.uuid.uuidString, detail: hexText)
        peripheral.writeValue(payload, for: characteristic, type: writeType)
    }

    private func handleDiscoveryCompleted(for peripheral: CBPeripheral) {
        hasCompletedDiscovery = true
        connectionState = .connected
        appendLog(.info, tag: "GATT", detail: "枚举完成 共 \(services.count) 个服务")

        if let ff02 = findCharacteristic(serviceUUID: TianPowerProtocol.ff00ServiceUUID, charUUID: TianPowerProtocol.ff02WriteUUID) {
            let ff01 = findCharacteristic(serviceUUID: TianPowerProtocol.ff00ServiceUUID, charUUID: TianPowerProtocol.ff01NotifyUUID)
            let ff03 = findCharacteristic(serviceUUID: TianPowerProtocol.ff00ServiceUUID, charUUID: TianPowerProtocol.ff03NotifyAltUUID)
            if ff01 != nil || ff03 != nil {
                activeProtocol = .standardFF00
                appendLog(.info, tag: "PROBE", detail: "命中天邦达 FF00 通道")
                if let ff01 {
                    peripheral.setNotifyValue(true, for: ff01)
                }
                if let ff03 {
                    peripheral.setNotifyValue(true, for: ff03)
                }
                startProbeTimeout()
                startFF00Polling(writeCharacteristic: ff02, peripheral: peripheral)
                refreshVerdict()
                return
            }
        }

        if let ffd1 = findCharacteristic(serviceUUID: TianPowerProtocol.modbusWriteServiceUUID, charUUID: TianPowerProtocol.modbusWriteCharUUID),
           let fff1 = findCharacteristic(serviceUUID: TianPowerProtocol.modbusNotifyServiceUUID, charUUID: TianPowerProtocol.modbusNotifyCharUUID) {
            activeProtocol = .modbusFFD0
            appendLog(.info, tag: "PROBE", detail: "命中天邦达 Modbus FFD0/FFF0 通道")
            peripheral.setNotifyValue(true, for: fff1)
            startProbeTimeout()
            startModbusPolling(writeCharacteristic: ffd1, peripheral: peripheral)
            refreshVerdict()
            return
        }

        appendLog(.info, tag: "PROBE", detail: "未命中公开天邦达服务 启动通用订阅与读取探测")
        for service in services {
            let normalizedService = TianPowerProtocol.normalizedUUID(service.uuid)
            let isStandardAccess = normalizedService == "1800" || normalizedService == "1801"
            for characteristicInfo in service.characteristics {
                guard let characteristic = characteristicMap[characteristicInfo.id] else {
                    continue
                }
                if !isStandardAccess && characteristicInfo.canNotify {
                    peripheral.setNotifyValue(true, for: characteristic)
                }
                if characteristicInfo.canRead {
                    peripheral.readValue(for: characteristic)
                }
            }
        }
        refreshVerdict()
    }

    private func startFF00Polling(writeCharacteristic: CBCharacteristic, peripheral: CBPeripheral) {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let self, !Task.isCancelled else {
                return
            }
            for initCommand in TianPowerProtocol.ff00InitCommands {
                guard !Task.isCancelled, self.activePeripheral?.identifier == peripheral.identifier else {
                    return
                }
                let frame = TianPowerProtocol.buildFF00Request(initCommand)
                self.writePayload(frame, to: writeCharacteristic, on: peripheral)
                try? await Task.sleep(nanoseconds: Self.commandSpacingNanoseconds)
            }
            while !Task.isCancelled {
                guard self.activePeripheral?.identifier == peripheral.identifier else {
                    return
                }
                for pollCommand in TianPowerProtocol.ff00PollingCommands {
                    guard !Task.isCancelled, self.activePeripheral?.identifier == peripheral.identifier else {
                        return
                    }
                    let frame = TianPowerProtocol.buildFF00Request(pollCommand)
                    self.writePayload(frame, to: writeCharacteristic, on: peripheral)
                    try? await Task.sleep(nanoseconds: Self.commandSpacingNanoseconds)
                }
                try? await Task.sleep(nanoseconds: Self.pollIntervalNanoseconds)
            }
        }
    }

    private func startModbusPolling(writeCharacteristic: CBCharacteristic, peripheral: CBPeripheral) {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let self, !Task.isCancelled, self.activePeripheral?.identifier == peripheral.identifier else {
                return
            }
            self.writePayload(TianPowerProtocol.modbusWakePayload, to: writeCharacteristic, on: peripheral)
            try? await Task.sleep(nanoseconds: Self.modbusWakeDelayNanoseconds)
            let readFrame = TianPowerProtocol.buildModbusReadRequest()
            while !Task.isCancelled {
                guard self.activePeripheral?.identifier == peripheral.identifier else {
                    return
                }
                self.writePayload(readFrame, to: writeCharacteristic, on: peripheral)
                try? await Task.sleep(nanoseconds: Self.pollIntervalNanoseconds)
            }
        }
    }

    private func startProbeTimeout() {
        probeTimeoutTask?.cancel()
        probeTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.probeTimeoutSeconds)
            guard let self, !Task.isCancelled else {
                return
            }
            if !self.telemetry.hasDecodedLiveData {
                self.probeTimedOut = true
                self.appendLog(.info, tag: "PROBE", detail: "公开协议探测超时未收到有效遥测回包")
                self.refreshVerdict()
            }
        }
    }

    private func findCharacteristic(serviceUUID: String, charUUID: String) -> CBCharacteristic? {
        let targetService = TianPowerProtocol.normalizedUUID(serviceUUID)
        let targetChar = TianPowerProtocol.normalizedUUID(charUUID)
        for service in services where TianPowerProtocol.normalizedUUID(service.uuid) == targetService {
            for item in service.characteristics where TianPowerProtocol.normalizedUUID(item.uuid) == targetChar {
                return characteristicMap[item.id]
            }
        }
        return nil
    }

    private func refreshVerdict() {
        let requiresPin = pinStatus != nil && pinStatus != .success
        verdict = TianPowerProtocol.evaluateVerdict(
            isConnectable: activeDevice?.isConnectable,
            isConnected: connectionState == .connected || connectionState == .discovering,
            discoveredServiceUUIDs: services.map { service in service.uuid },
            hasDecodedTelemetry: telemetry.hasDecodedLiveData,
            requiresPinAuth: requiresPin,
            hasCompletedDiscovery: hasCompletedDiscovery,
            hasReceivedUnparsedNotify: hasReceivedUnparsedNotify,
            probeTimedOut: probeTimedOut
        )
    }

    private func appendLog(_ direction: BLELogEntry.Direction, tag: String, detail: String) {
        logs.append(BLELogEntry(timestamp: Date(), direction: direction, tag: tag, detail: detail))
        if logs.count > Self.maxLogCount {
            logs.removeFirst(logs.count - Self.maxLogCount)
        }
    }

    private func updateCharacteristicSnapshot(_ characteristic: CBCharacteristic, data: Data?) {
        guard let service = characteristic.service else {
            return
        }
        let serviceKey = service.uuid.uuidString
        let charKey = characteristicKey(serviceUUID: serviceKey, charUUID: characteristic.uuid.uuidString)
        guard let serviceIndex = services.firstIndex(where: { item in item.id == serviceKey }),
              let charIndex = services[serviceIndex].characteristics.firstIndex(where: { item in item.id == charKey }) else {
            return
        }
        services[serviceIndex].characteristics[charIndex].isNotifying = characteristic.isNotifying
        if let data {
            services[serviceIndex].characteristics[charIndex].lastValueHex = TianPowerProtocol.hexString(from: data)
            services[serviceIndex].characteristics[charIndex].lastValueASCII = printableASCII(from: data)
        }
    }

    private func characteristicKey(serviceUUID: String, charUUID: String) -> String {
        "\(serviceUUID)/\(charUUID)"
    }

    private func describeProperties(_ properties: CBCharacteristicProperties) -> String {
        var labels: [String] = []
        if properties.contains(.read) { labels.append("R") }
        if properties.contains(.write) { labels.append("W") }
        if properties.contains(.writeWithoutResponse) { labels.append("WNR") }
        if properties.contains(.notify) { labels.append("N") }
        if properties.contains(.indicate) { labels.append("I") }
        return labels.joined(separator: "/")
    }

    private func printableASCII(from data: Data) -> String? {
        let bytes = [UInt8](data)
        guard !bytes.isEmpty else {
            return nil
        }
        let printableCount = bytes.filter { byte in byte >= 0x20 && byte <= 0x7E }.count
        guard printableCount >= max(2, bytes.count / 2) else {
            return nil
        }
        let characters = bytes.map { byte -> Character in
            (byte >= 0x20 && byte <= 0x7E) ? Character(UnicodeScalar(byte)) : "."
        }
        return String(characters)
    }

    private func broadcastSummaryLine(for device: DiscoveredBLEDevice) -> String {
        var parts: [String] = ["RSSI=\(device.rssi)"]
        if let connectable = device.isConnectable {
            parts.append("可连接=\(connectable ? "是" : "否")")
        }
        if let broadcast = device.xiaohaBroadcast {
            parts.append("小哈SOC=\(broadcast.socPercent)%")
        }
        if !device.advertisedServiceUUIDs.isEmpty {
            parts.append("UUIDs=\(device.advertisedServiceUUIDs.joined(separator: ","))")
        }
        if let manufacturerHex = device.manufacturerDataHex {
            parts.append("Mfr=\(manufacturerHex)")
        }
        return parts.joined(separator: " | ")
    }

    private func publishSortedDevices() {
        discoveredDevices = deviceMap.values.sorted { lhs, rhs in
            if lhs.isPreferred != rhs.isPreferred {
                return lhs.isPreferred && !rhs.isPreferred
            }
            return lhs.rssi > rhs.rssi
        }
    }
}

extension BMSProbeManager: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let newState = central.state
        Task { @MainActor in
            self.bluetoothState = newState
            if newState == .poweredOn && self.pendingScanOnPowerOn {
                self.startScanning()
            } else if newState != .poweredOn {
                self.isScanning = false
            }
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let rssiValue = RSSI.intValue == 127 ? -100 : RSSI.intValue
        let peripheralName = peripheral.name ?? ""
        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let connectableNumber = advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber
        let isConnectable = connectableNumber?.boolValue
        let serviceUUIDList = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?
            .map { uuid in uuid.uuidString } ?? []
        let manufacturerHex = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data)
            .map { rawData in TianPowerProtocol.hexString(from: rawData) }
        var serviceDataMap: [String: String] = [:]
        if let rawServiceData = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] {
            for (uuidKey, payload) in rawServiceData {
                serviceDataMap[uuidKey.uuidString] = TianPowerProtocol.hexString(from: payload)
            }
        }

        let effectiveName = (localName?.isEmpty == false ? localName! : peripheralName)
        let xiaohaBroadcast = TianPowerProtocol.parseXiaohaBroadcastName(effectiveName)
        let isPreferred = xiaohaBroadcast != nil || TianPowerProtocol.isPreferredDeviceName(effectiveName)

        let snapshot = DiscoveredBLEDevice(
            id: peripheral.identifier,
            name: peripheralName,
            localName: localName,
            rssi: rssiValue,
            isConnectable: isConnectable,
            advertisedServiceUUIDs: serviceUUIDList,
            manufacturerDataHex: manufacturerHex,
            serviceDataHex: serviceDataMap,
            xiaohaBroadcast: xiaohaBroadcast,
            isPreferred: isPreferred,
            lastSeenAt: Date()
        )

        Task { @MainActor in
            self.peripheralMap[peripheral.identifier] = peripheral
            self.deviceMap[peripheral.identifier] = snapshot
            self.publishSortedDevices()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            guard self.activePeripheral?.identifier == peripheral.identifier else {
                return
            }
            self.connectionState = .discovering
            self.appendLog(.info, tag: "CONNECT", detail: "已建立连接 开始枚举全部 GATT 服务")
            self.refreshVerdict()
            peripheral.discoverServices(nil)
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        let errorText = error?.localizedDescription ?? "未知错误"
        Task { @MainActor in
            guard self.activePeripheral?.identifier == peripheral.identifier else {
                return
            }
            self.connectionState = .failed(errorText)
            self.appendLog(.error, tag: "CONNECT", detail: errorText)
            self.refreshVerdict()
        }
    }

    nonisolated func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        let reasonText = error?.localizedDescription ?? "已断开"
        Task { @MainActor in
            guard self.activePeripheral?.identifier == peripheral.identifier else {
                return
            }
            self.pollingTask?.cancel()
            self.pollingTask = nil
            self.probeTimeoutTask?.cancel()
            self.probeTimeoutTask = nil
            self.connectionState = .idle
            self.appendLog(.info, tag: "DISCONNECT", detail: reasonText)
            self.refreshVerdict()
        }
    }
}

extension BMSProbeManager: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let discoveredServices = peripheral.services ?? []
        let errorText = error?.localizedDescription
        Task { @MainActor in
            guard self.activePeripheral?.identifier == peripheral.identifier else {
                return
            }
            if let errorText {
                self.appendLog(.error, tag: "GATT", detail: "服务枚举失败 \(errorText)")
            }
            self.services = discoveredServices.map { service in
                DiscoveredServiceInfo(
                    id: service.uuid.uuidString,
                    uuid: service.uuid.uuidString,
                    isPrimary: service.isPrimary,
                    characteristics: []
                )
            }
            self.pendingDiscoveryServiceCount = discoveredServices.count
            if discoveredServices.isEmpty {
                self.handleDiscoveryCompleted(for: peripheral)
                return
            }
            for service in discoveredServices {
                peripheral.discoverCharacteristics(nil, for: service)
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        let serviceUUID = service.uuid.uuidString
        let discoveredChars = service.characteristics ?? []
        let errorText = error?.localizedDescription
        Task { @MainActor in
            guard self.activePeripheral?.identifier == peripheral.identifier else {
                return
            }
            if let errorText {
                self.appendLog(.error, tag: "GATT", detail: "\(serviceUUID) 特征枚举失败 \(errorText)")
            }
            var mappedChars: [DiscoveredCharacteristicInfo] = []
            for characteristic in discoveredChars {
                let charKey = self.characteristicKey(serviceUUID: serviceUUID, charUUID: characteristic.uuid.uuidString)
                self.characteristicMap[charKey] = characteristic
                let props = characteristic.properties
                mappedChars.append(
                    DiscoveredCharacteristicInfo(
                        id: charKey,
                        serviceUUID: serviceUUID,
                        uuid: characteristic.uuid.uuidString,
                        propertiesText: self.describeProperties(props),
                        canRead: props.contains(.read),
                        canWrite: props.contains(.write) || props.contains(.writeWithoutResponse),
                        canNotify: props.contains(.notify) || props.contains(.indicate),
                        isNotifying: characteristic.isNotifying,
                        lastValueHex: nil,
                        lastValueASCII: nil
                    )
                )
            }
            if let serviceIndex = self.services.firstIndex(where: { item in item.id == serviceUUID }) {
                self.services[serviceIndex].characteristics = mappedChars
            }

            self.pendingDiscoveryServiceCount = max(0, self.pendingDiscoveryServiceCount - 1)
            if self.pendingDiscoveryServiceCount == 0 {
                self.handleDiscoveryCompleted(for: peripheral)
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        let errorText = error?.localizedDescription
        Task { @MainActor in
            guard self.activePeripheral?.identifier == peripheral.identifier else {
                return
            }
            self.updateCharacteristicSnapshot(characteristic, data: nil)
            if let errorText {
                self.appendLog(.error, tag: characteristic.uuid.uuidString, detail: "Notify 状态变更失败 \(errorText)")
            } else {
                self.appendLog(
                    .info,
                    tag: characteristic.uuid.uuidString,
                    detail: characteristic.isNotifying ? "Notify 已开启" : "Notify 已关闭"
                )
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        let payload = characteristic.value
        let errorText = error?.localizedDescription
        Task { @MainActor in
            guard self.activePeripheral?.identifier == peripheral.identifier else {
                return
            }
            if let errorText {
                self.appendLog(.error, tag: characteristic.uuid.uuidString, detail: "读取失败 \(errorText)")
                return
            }
            guard let payload else {
                return
            }
            self.updateCharacteristicSnapshot(characteristic, data: payload)
            let hexText = TianPowerProtocol.hexString(from: payload)
            self.appendLog(.rx, tag: characteristic.uuid.uuidString, detail: hexText)

            let normalizedChar = TianPowerProtocol.normalizedUUID(characteristic.uuid.uuidString)
            if self.activeProtocol == .standardFF00
                && (normalizedChar == TianPowerProtocol.ff01NotifyUUID || normalizedChar == TianPowerProtocol.ff03NotifyAltUUID) {
                var updatedTelemetry = self.telemetry
                let decodeResult = TianPowerProtocol.decodeFF00Response(payload, into: &updatedTelemetry)
                switch decodeResult {
                case .decoded:
                    self.telemetry = updatedTelemetry
                    self.probeTimeoutTask?.cancel()
                case .unsupportedCommand, .invalidFrame:
                    self.hasReceivedUnparsedNotify = true
                }
                self.refreshVerdict()
                return
            }

            if self.activeProtocol == .modbusFFD0 && normalizedChar == TianPowerProtocol.modbusNotifyCharUUID {
                var updatedTelemetry = self.telemetry
                let events = self.modbusAssembler.append(payload, into: &updatedTelemetry)
                for event in events {
                    switch event {
                    case .realtimeRegistersDecoded:
                        self.telemetry = updatedTelemetry
                        self.probeTimeoutTask?.cancel()
                    case .pinStatus(let status):
                        self.pinStatus = status
                        self.appendLog(.info, tag: "MODBUS", detail: status.descriptionText)
                    }
                }
                self.refreshVerdict()
                return
            }

            if characteristic.isNotifying {
                self.hasReceivedUnparsedNotify = true
                self.refreshVerdict()
            }
        }
    }

    nonisolated func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        let errorText = error?.localizedDescription
        Task { @MainActor in
            guard self.activePeripheral?.identifier == peripheral.identifier else {
                return
            }
            if let errorText {
                self.appendLog(.error, tag: characteristic.uuid.uuidString, detail: "写入失败 \(errorText)")
            }
        }
    }
}
