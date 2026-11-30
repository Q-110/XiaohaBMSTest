import Foundation

/**
 * 小哈电池广播名称解析结果
 */
public struct XiaohaBroadcastInfo: Equatable, Hashable, Sendable {
    public let batteryNo: String
    public let socPercent: Int
    public let rawName: String

    public init(batteryNo: String, socPercent: Int, rawName: String) {
        self.batteryNo = batteryNo
        self.socPercent = socPercent
        self.rawName = rawName
    }
}

/**
 * 命中使用的 BMS 蓝牙协议类型
 */
public enum TianPowerProtocolType: String, Equatable, Sendable {
    case none
    case standardFF00
    case modbusFFD0

    public var displayName: String {
        switch self {
        case .none:
            return ""
        case .standardFF00:
            return "天邦达 FF00"
        case .modbusFFD0:
            return "天邦达 Modbus (FFD0/FFF0)"
        }
    }
}

/**
 * 实车探测自动归类结论
 */
public enum ProbeVerdict: String, Equatable, Sendable {
    case pending
    case bestCase
    case mediumCase
    case lockedCase

    public var title: String {
        switch self {
        case .pending:
            return "探测中"
        case .bestCase:
            return "最好情况"
        case .mediumCase:
            return "中等情况"
        case .lockedCase:
            return "锁死情况"
        }
    }

    public var detail: String {
        switch self {
        case .pending:
            return "正在连接或等待设备回包"
        case .bestCase:
            return "已解码天邦达保护板实时数据"
        case .mediumCase:
            return "可连接存在自定义服务但未匹配公开协议或需认证"
        case .lockedCase:
            return "不可连接或无 BMS 数据服务"
        }
    }
}

/**
 * 天邦达 FF00 标准协议命令号
 */
public enum TianPowerCommand: UInt8, CaseIterable, Sendable {
    case softwareVersion = 0x81
    case hardwareVersion = 0x82
    case status = 0x83
    case generalInfo = 0x84
    case mosfetStatus = 0x85
    case gyro = 0x86
    case temperatures = 0x87
    case cellVoltages1To8 = 0x88
    case cellVoltages9To16 = 0x89
    case cellVoltages17To24 = 0x8A
}

/**
 * 天邦达 FF00 单帧解码结果
 */
public enum FF00DecodeResult: Equatable, Sendable {
    case decoded(TianPowerCommand)
    case unsupportedCommand(UInt8)
    case invalidFrame
}

/**
 * 天邦达 Modbus-over-BLE PIN 校验状态
 */
public enum ModbusPinStatus: UInt8, Equatable, Sendable {
    case success = 0x00
    case defaultPasswordRequired = 0x01
    case timeout = 0x02
    case failed = 0x03
    case customPinRequired = 0x04

    public var descriptionText: String {
        switch self {
        case .success:
            return "PIN 校验通过"
        case .defaultPasswordRequired:
            return "需要默认配对密码 123456"
        case .timeout:
            return "PIN 配对超时"
        case .failed:
            return "PIN 校验失败"
        case .customPinRequired:
            return "需要自定义 6 位 PIN 码"
        }
    }
}

/**
 * 天邦达 Modbus-over-BLE 解析事件
 */
public enum ModbusDecodeEvent: Equatable, Sendable {
    case realtimeRegistersDecoded
    case pinStatus(ModbusPinStatus)
}

/**
 * 单串电芯电压读数
 */
public struct CellVoltageReading: Identifiable, Equatable, Hashable, Sendable {
    public let index: Int
    public let voltageV: Double
    public var id: Int { index }

    public init(index: Int, voltageV: Double) {
        self.index = index
        self.voltageV = voltageV
    }
}

/**
 * 统一电池实时遥测数据模型
 */
public struct BMSTelemetry: Equatable, Sendable {
    public var protocolType: TianPowerProtocolType = .none
    public var broadcastBatteryNo: String?
    public var broadcastSocPercent: Int?

    public var softwareVersion: String?
    public var hardwareModel: String?

    public var socPercent: Double?
    public var sohPercent: Double?
    public var totalVoltageV: Double?
    public var currentA: Double?
    public var powerW: Double?

    public var averageTempC: Double?
    public var ambientTempC: Double?
    public var mosfetTempC: Double?
    public var temperaturesC: [Double] = []

    public var cellCount: Int?
    public var tempSensorCount: Int?
    public var nominalCapacityAh: Double?
    public var fullChargeCapacityAh: Double?
    public var remainingCapacityAh: Double?
    public var cycleCount: Int?

    public var chargingMosOn: Bool?
    public var dischargingMosOn: Bool?
    public var limitingCurrent: Bool?
    public var balancingActive: Bool?
    public var balancingCellMask: UInt16?

    public var voltageProtectionMask: UInt16?
    public var currentProtectionMask: UInt16?
    public var temperatureProtectionMask: UInt16?
    public var hardwareErrorMask: UInt16?
    public var activeAlarms: [String] = []

    public var cellVoltagesV: [Int: Double] = [:]
    public var lastUpdatedAt: Date?

    public init() {}

    public var hasDecodedLiveData: Bool {
        totalVoltageV != nil || currentA != nil || socPercent != nil || !cellVoltagesV.isEmpty
    }

    public var displayTemperaturesC: [Double] {
        guard !temperaturesC.isEmpty else {
            return []
        }
        if let sensorCount = tempSensorCount, sensorCount > 0 {
            let limit = min(sensorCount, temperaturesC.count)
            return Array(temperaturesC.prefix(limit))
        }
        var endIndex = temperaturesC.count
        while endIndex > 0 && temperaturesC[endIndex - 1] == 0 {
            endIndex -= 1
        }
        return Array(temperaturesC.prefix(endIndex))
    }

    public var sortedCells: [CellVoltageReading] {
        cellVoltagesV
            .sorted { lhs, rhs in lhs.key < rhs.key }
            .map { pair in CellVoltageReading(index: pair.key, voltageV: pair.value) }
    }

    public var maxCell: CellVoltageReading? {
        sortedCells.max { lhs, rhs in lhs.voltageV < rhs.voltageV }
    }

    public var minCell: CellVoltageReading? {
        sortedCells.min { lhs, rhs in lhs.voltageV < rhs.voltageV }
    }

    public var cellDeltaV: Double? {
        guard let high = maxCell, let low = minCell else {
            return nil
        }
        return high.voltageV - low.voltageV
    }

    public var averageCellV: Double? {
        let values = cellVoltagesV.values
        guard !values.isEmpty else {
            return nil
        }
        let total = values.reduce(0, +)
        return total / Double(values.count)
    }

    /**
     * 判断指定电芯串号当前是否处于均衡状态
     */
    public func isCellBalancing(_ cellIndex: Int) -> Bool {
        guard let mask = balancingCellMask, cellIndex >= 1, cellIndex <= 16 else {
            return false
        }
        return (mask & (UInt16(1) << (cellIndex - 1))) != 0
    }
}

/**
 * 天邦达 BMS 双协议编解码 小哈广播解析与探测结论推导
 */
public enum TianPowerProtocol {
    public static let ff00ServiceUUID = "FF00"
    public static let ff01NotifyUUID = "FF01"
    public static let ff02WriteUUID = "FF02"
    public static let ff03NotifyAltUUID = "FF03"

    public static let modbusWriteServiceUUID = "FFD0"
    public static let modbusWriteCharUUID = "FFD1"
    public static let modbusNotifyServiceUUID = "FFF0"
    public static let modbusNotifyCharUUID = "FFF1"

    public static let modbusWakePayload = Data("$CheckPinCode$ ".utf8)
    public static let modbusRealtimeStartAddress: UInt16 = 0x0300
    public static let modbusRealtimeRegisterCount: UInt16 = 0x0028

    public static let packetStart: UInt8 = 0x55
    public static let functionRequest: UInt8 = 0x04
    public static let functionResponse: UInt8 = 0x14
    public static let packetEnd: UInt8 = 0xAA
    public static let ff00ResponseLength = 20

    public static let ff00InitCommands: [TianPowerCommand] = [
        .softwareVersion,
        .hardwareVersion
    ]

    public static let ff00PollingCommands: [TianPowerCommand] = [
        .status,
        .generalInfo,
        .mosfetStatus,
        .temperatures,
        .cellVoltages1To8,
        .cellVoltages9To16,
        .cellVoltages17To24
    ]

    private static let standardNonDataServices: Set<String> = [
        "1800",
        "1801",
        "180A"
    ]

    private static let xiaohaNameRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: "^HBB?(.+)SOC(\\d+)$", options: [])
    }()

    private static let voltageProtectionLabels: [String] = [
        "单体过压保护",
        "单体欠压保护",
        "总压过压保护",
        "总压欠压保护",
        "单体过压告警",
        "单体欠压告警",
        "总压过压告警",
        "总压欠压告警",
        "压差过大告警",
        "",
        "",
        "",
        "",
        "",
        "系统即将休眠",
        ""
    ]

    private static let currentProtectionLabels: [String] = [
        "充电过流保护",
        "短路保护",
        "放电过流1保护",
        "放电过流2保护",
        "充电过流告警",
        "放电过流告警",
        "陀螺仪锁定告警",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        "",
        ""
    ]

    private static let temperatureProtectionLabels: [String] = [
        "充电过温保护",
        "充电低温保护",
        "放电过温保护",
        "放电低温保护",
        "环境过温保护",
        "环境低温保护",
        "MOS过温保护",
        "MOS低温保护",
        "充电过温告警",
        "充电低温告警",
        "放电过温告警",
        "放电低温告警",
        "环境过温告警",
        "环境低温告警",
        "MOS过温告警",
        "MOS低温告警"
    ]

    private static let hardwareErrorLabels: [String] = [
        "压差异常告警",
        "充电MOS损坏告警",
        "外部SD卡故障",
        "SPI通信故障",
        "EEPROM故障",
        "LED告警启用",
        "蜂鸣器告警启用",
        "低电量告警",
        "MOS过温保护",
        "MOS过温告警",
        "限流板故障",
        "采样故障",
        "电池故障",
        "NTC故障",
        "充电MOS故障",
        "放电MOS故障"
    ]

    /**
     * 解析小哈电池广播名中的电池编号与 SOC 电量
     */
    public static func parseXiaohaBroadcastName(_ name: String) -> XiaohaBroadcastInfo? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let fullRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard let match = xiaohaNameRegex.firstMatch(in: trimmed, options: [], range: fullRange),
              match.numberOfRanges == 3,
              let batteryRange = Range(match.range(at: 1), in: trimmed),
              let socRange = Range(match.range(at: 2), in: trimmed),
              let socPercent = Int(trimmed[socRange]) else {
            return nil
        }
        return XiaohaBroadcastInfo(
            batteryNo: String(trimmed[batteryRange]),
            socPercent: socPercent,
            rawName: trimmed
        )
    }

    /**
     * 判断设备名是否属于小哈或天邦达优先候选前缀
     */
    public static func isPreferredDeviceName(_ name: String) -> Bool {
        let upper = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return upper.hasPrefix("HB") || upper.hasPrefix("TP") || upper.hasPrefix("TBD") || upper.hasPrefix("BAT1")
    }

    /**
     * 将短 UUID 或标准 128 位蓝牙基 UUID 归一化为大写短形式
     */
    public static func normalizedUUID(_ uuid: String) -> String {
        let upper = uuid.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let baseSuffix = "-0000-1000-8000-00805F9B34FB"
        if upper.count == 36, upper.hasPrefix("0000"), upper.hasSuffix(baseSuffix) {
            let start = upper.index(upper.startIndex, offsetBy: 4)
            let end = upper.index(upper.startIndex, offsetBy: 8)
            return String(upper[start..<end])
        }
        return upper
    }

    /**
     * 构建天邦达 FF00 4 字节请求帧
     */
    public static func buildFF00Request(_ command: TianPowerCommand) -> Data {
        Data([packetStart, functionRequest, command.rawValue, packetEnd])
    }

    /**
     * 解码天邦达 FF00 20 字节响应帧并更新遥测模型
     */
    @discardableResult
    public static func decodeFF00Response(
        _ data: Data,
        into telemetry: inout BMSTelemetry,
        now: Date = Date()
    ) -> FF00DecodeResult {
        let bytes = [UInt8](data)
        guard bytes.count == ff00ResponseLength,
              bytes[0] == packetStart,
              bytes[1] == functionResponse,
              bytes[ff00ResponseLength - 1] == packetEnd else {
            return .invalidFrame
        }

        let rawCommand = bytes[2]
        guard let command = TianPowerCommand(rawValue: rawCommand) else {
            return .unsupportedCommand(rawCommand)
        }

        telemetry.protocolType = .standardFF00
        telemetry.lastUpdatedAt = now

        switch command {
        case .softwareVersion:
            telemetry.softwareVersion = readNullTerminatedASCII(bytes, start: 3, length: 16)
        case .hardwareVersion:
            telemetry.hardwareModel = readNullTerminatedASCII(bytes, start: 3, length: 16)
        case .status:
            let soc = Double(readUInt16BE(bytes, offset: 3))
            let voltage = Double(readUInt16BE(bytes, offset: 5)) * 0.01
            let avgTemp = Double(readInt16BE(bytes, offset: 7)) * 0.1
            let ambTemp = Double(readInt16BE(bytes, offset: 9)) * 0.1
            let mosTemp = Double(readInt16BE(bytes, offset: 11)) * 0.1
            let current = Double(readInt16BE(bytes, offset: 13)) * 0.01
            let soh = Double(readUInt16BE(bytes, offset: 17))

            telemetry.socPercent = soc
            telemetry.totalVoltageV = voltage
            telemetry.averageTempC = avgTemp
            telemetry.ambientTempC = ambTemp
            telemetry.mosfetTempC = mosTemp
            telemetry.currentA = current
            telemetry.powerW = voltage * current
            telemetry.sohPercent = soh
        case .generalInfo:
            telemetry.cellCount = Int(bytes[3])
            telemetry.tempSensorCount = Int(bytes[4])
            telemetry.nominalCapacityAh = Double(readUInt16BE(bytes, offset: 5)) * 0.01
            telemetry.remainingCapacityAh = Double(readUInt16BE(bytes, offset: 7)) * 0.01
            telemetry.cycleCount = Int(readUInt16BE(bytes, offset: 9))

            let voltageMask = readUInt16BE(bytes, offset: 11)
            let currentMask = readUInt16BE(bytes, offset: 13)
            let tempMask = readUInt16BE(bytes, offset: 15)
            let errorMask = readUInt16BE(bytes, offset: 17)
            telemetry.voltageProtectionMask = voltageMask
            telemetry.currentProtectionMask = currentMask
            telemetry.temperatureProtectionMask = tempMask
            telemetry.hardwareErrorMask = errorMask
            telemetry.activeAlarms = decodeAlarmLabels(
                voltageMask: voltageMask,
                currentMask: currentMask,
                tempMask: tempMask,
                errorMask: errorMask
            )
        case .mosfetStatus:
            let mosMask = readUInt16BE(bytes, offset: 3)
            telemetry.chargingMosOn = (mosMask & 0x0001) != 0
            telemetry.dischargingMosOn = (mosMask & 0x0002) != 0
            telemetry.limitingCurrent = (mosMask & 0x0010) != 0 || (mosMask & 0x0020) != 0
            let balancingMask = readUInt16BE(bytes, offset: 13)
            telemetry.balancingCellMask = balancingMask
            telemetry.balancingActive = balancingMask != 0
        case .gyro:
            break
        case .temperatures:
            var parsedTemps: [Double] = []
            parsedTemps.reserveCapacity(8)
            for slotIndex in 0..<8 {
                let rawTemp = readInt16BE(bytes, offset: 3 + slotIndex * 2)
                parsedTemps.append(Double(rawTemp) * 0.1)
            }
            telemetry.temperaturesC = parsedTemps
        case .cellVoltages1To8, .cellVoltages9To16, .cellVoltages17To24:
            let chunkIndex = Int(command.rawValue - TianPowerCommand.cellVoltages1To8.rawValue)
            let baseCellNumber = chunkIndex * 8
            for slotIndex in 0..<8 {
                let cellNumber = baseCellNumber + slotIndex + 1
                let millivolts = readUInt16BE(bytes, offset: 3 + slotIndex * 2)
                if millivolts > 0 {
                    telemetry.cellVoltagesV[cellNumber] = Double(millivolts) * 0.001
                } else {
                    telemetry.cellVoltagesV.removeValue(forKey: cellNumber)
                }
            }
        }

        return .decoded(command)
    }

    /**
     * 计算标准 CRC-16 Modbus 校验值
     */
    public static func modbusCRC16(_ data: Data) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in data {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                if (crc & 0x0001) != 0 {
                    crc = (crc >> 1) ^ 0xA001
                } else {
                    crc >>= 1
                }
            }
        }
        return crc
    }

    /**
     * 构建 Modbus-over-BLE 0x03 读保持寄存器请求帧
     */
    public static func buildModbusReadRequest(
        unit: UInt8 = 0xFF,
        startAddress: UInt16 = modbusRealtimeStartAddress,
        registerCount: UInt16 = modbusRealtimeRegisterCount
    ) -> Data {
        var frame = Data([
            unit,
            0x03,
            UInt8((startAddress >> 8) & 0xFF),
            UInt8(startAddress & 0xFF),
            UInt8((registerCount >> 8) & 0xFF),
            UInt8(registerCount & 0xFF)
        ])
        let crc = modbusCRC16(frame)
        frame.append(UInt8(crc & 0xFF))
        frame.append(UInt8((crc >> 8) & 0xFF))
        return frame
    }

    /**
     * 解码天邦达 Modbus 0x0300 实时寄存器完整响应帧
     */
    @discardableResult
    public static func decodeModbusRealtimeFrame(
        _ frame: Data,
        into telemetry: inout BMSTelemetry,
        now: Date = Date()
    ) -> Bool {
        let bytes = [UInt8](frame)
        guard bytes.count >= 5, bytes[0] == 0xFF, bytes[1] == 0x03 else {
            return false
        }
        let byteCount = Int(bytes[2])
        guard byteCount >= 74, byteCount % 2 == 0, bytes.count == 3 + byteCount + 2 else {
            return false
        }

        let payloadSlice = frame.prefix(3 + byteCount)
        let expectedCRC = modbusCRC16(payloadSlice)
        let actualCRC = UInt16(bytes[3 + byteCount]) | (UInt16(bytes[4 + byteCount]) << 8)
        guard expectedCRC == actualCRC else {
            return false
        }

        let regBytes = Array(bytes[3..<(3 + byteCount)])
        let current = Double(readInt16BE(regBytes, offset: 0)) * 0.01
        let voltage = Double(readUInt16BE(regBytes, offset: 2)) * 0.01
        let soc = Double(readUInt16BE(regBytes, offset: 4))
        let soh = Double(readUInt16BE(regBytes, offset: 6))
        let remainingAh = Double(readUInt16BE(regBytes, offset: 8)) * 0.1
        let fullChargeAh = Double(readUInt16BE(regBytes, offset: 10)) * 0.1
        let ratedAh = Double(readUInt16BE(regBytes, offset: 12)) * 0.1
        let cycles = Int(readUInt16BE(regBytes, offset: 14))
        let tempCount = Int(readUInt16BE(regBytes, offset: 16))

        telemetry.protocolType = .modbusFFD0
        telemetry.lastUpdatedAt = now
        telemetry.currentA = current
        telemetry.totalVoltageV = voltage
        telemetry.powerW = voltage * current
        telemetry.socPercent = soc
        telemetry.sohPercent = soh
        telemetry.remainingCapacityAh = remainingAh
        telemetry.fullChargeCapacityAh = fullChargeAh
        telemetry.nominalCapacityAh = ratedAh
        telemetry.cycleCount = cycles
        telemetry.tempSensorCount = tempCount

        var parsedCells: [Int: Double] = [:]
        for slotIndex in 0..<16 {
            let millivolts = readUInt16BE(regBytes, offset: 30 + slotIndex * 2)
            if millivolts > 0 {
                parsedCells[slotIndex + 1] = Double(millivolts) * 0.001
            }
        }
        telemetry.cellVoltagesV = parsedCells
        telemetry.cellCount = parsedCells.count

        let packTemp1 = Double(readInt16BE(regBytes, offset: 64)) * 0.1
        let packTemp2 = Double(readInt16BE(regBytes, offset: 66)) * 0.1
        let packTemp3 = Double(readInt16BE(regBytes, offset: 68)) * 0.1
        let mosTemp = Double(readInt16BE(regBytes, offset: 70)) * 0.1
        let ambTemp = Double(readInt16BE(regBytes, offset: 72)) * 0.1

        telemetry.temperaturesC = [packTemp1, packTemp2, packTemp3]
        telemetry.averageTempC = (packTemp1 + packTemp2 + packTemp3) / 3.0
        telemetry.mosfetTempC = mosTemp
        telemetry.ambientTempC = ambTemp
        return true
    }

    /**
     * 识别 Modbus 协议返回的 PIN 握手状态帧
     */
    public static func parseModbusPinStatus(_ data: Data) -> ModbusPinStatus? {
        let bytes = [UInt8](data)
        let prefix: [UInt8] = [0xFF, 0xFF, 0x01, 0x01, 0x08]
        guard bytes.count >= 6 else {
            return nil
        }
        for startOffset in 0...(bytes.count - 6) {
            if Array(bytes[startOffset..<(startOffset + 5)]) == prefix,
               let status = ModbusPinStatus(rawValue: bytes[startOffset + 5]) {
                return status
            }
        }
        return nil
    }

    /**
     * 根据连接能力 GATT 服务与解码结果推导最好 中等 锁死结论
     */
    public static func evaluateVerdict(
        isConnectable: Bool?,
        isConnected: Bool,
        discoveredServiceUUIDs: [String],
        hasDecodedTelemetry: Bool,
        requiresPinAuth: Bool,
        hasCompletedDiscovery: Bool,
        hasReceivedUnparsedNotify: Bool,
        probeTimedOut: Bool
    ) -> ProbeVerdict {
        if hasDecodedTelemetry {
            return .bestCase
        }
        if requiresPinAuth {
            return .mediumCase
        }
        if isConnectable == false && !isConnected {
            return .lockedCase
        }
        guard hasCompletedDiscovery else {
            return .pending
        }

        let normalizedServices = Set(discoveredServiceUUIDs.map { normalizedUUID($0) })
        let customServices = normalizedServices.subtracting(standardNonDataServices)
        if customServices.isEmpty {
            return .lockedCase
        }

        let matchedKnownProtocol = customServices.contains(ff00ServiceUUID)
            || (customServices.contains(modbusWriteServiceUUID) && customServices.contains(modbusNotifyServiceUUID))
        if matchedKnownProtocol && !probeTimedOut && !hasReceivedUnparsedNotify {
            return .pending
        }
        return .mediumCase
    }

    /**
     * 将二进制数据格式化为大写十六进制文本
     */
    public static func hexString(from data: Data, separator: String = " ") -> String {
        data.map { byte in String(format: "%02X", byte) }.joined(separator: separator)
    }

    /**
     * 将十六进制字符串解析为二进制数据
     */
    public static func data(fromHex hex: String) -> Data? {
        let cleaned = hex
            .replacingOccurrences(of: "0x", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
        guard !cleaned.isEmpty, cleaned.count % 2 == 0 else {
            return nil
        }
        var output = Data()
        output.reserveCapacity(cleaned.count / 2)
        var cursor = cleaned.startIndex
        while cursor < cleaned.endIndex {
            let nextCursor = cleaned.index(cursor, offsetBy: 2)
            guard let byte = UInt8(cleaned[cursor..<nextCursor], radix: 16) else {
                return nil
            }
            output.append(byte)
            cursor = nextCursor
        }
        return output
    }

    private static func readUInt16BE(_ bytes: [UInt8], offset: Int) -> UInt16 {
        (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
    }

    private static func readInt16BE(_ bytes: [UInt8], offset: Int) -> Int16 {
        Int16(bitPattern: readUInt16BE(bytes, offset: offset))
    }

    private static func readNullTerminatedASCII(_ bytes: [UInt8], start: Int, length: Int) -> String? {
        let end = min(bytes.count, start + length)
        let slice = bytes[start..<end]
        let validBytes = slice.prefix { byte in byte != 0 }
        guard !validBytes.isEmpty,
              let text = String(bytes: validBytes, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return nil
        }
        return text
    }

    private static func decodeAlarmLabels(
        voltageMask: UInt16,
        currentMask: UInt16,
        tempMask: UInt16,
        errorMask: UInt16
    ) -> [String] {
        var alarms: [String] = []
        alarms.append(contentsOf: decodeBitmask(voltageMask, labels: voltageProtectionLabels))
        alarms.append(contentsOf: decodeBitmask(currentMask, labels: currentProtectionLabels))
        alarms.append(contentsOf: decodeBitmask(tempMask, labels: temperatureProtectionLabels))
        alarms.append(contentsOf: decodeBitmask(errorMask, labels: hardwareErrorLabels))
        return alarms
    }

    private static func decodeBitmask(_ mask: UInt16, labels: [String]) -> [String] {
        guard mask != 0 else {
            return []
        }
        var matched: [String] = []
        for bitIndex in 0..<min(16, labels.count) {
            if (mask & (UInt16(1) << bitIndex)) != 0 {
                let label = labels[bitIndex]
                if !label.isEmpty {
                    matched.append(label)
                }
            }
        }
        return matched
    }
}

/**
 * Modbus-over-BLE 分包重组与帧校验缓冲器
 */
public struct ModbusFrameAssembler: Sendable {
    private var buffer = Data()

    public init() {}

    /**
     * 重置分包缓存
     */
    public mutating func reset() {
        buffer.removeAll(keepingCapacity: false)
    }

    /**
     * 追加收到的蓝牙通知字节并尝试提取完整的 PIN 状态或 Modbus 响应帧
     */
    public mutating func append(
        _ chunk: Data,
        into telemetry: inout BMSTelemetry,
        now: Date = Date()
    ) -> [ModbusDecodeEvent] {
        guard !chunk.isEmpty else {
            return []
        }
        buffer.append(chunk)
        if buffer.count > 512 {
            buffer = Data(buffer.suffix(256))
        }

        var events: [ModbusDecodeEvent] = []
        while buffer.count >= 2 {
            let bytes = [UInt8](buffer)

            if bytes[0] == 0xFF && bytes[1] == 0xFF {
                let pinPrefix: [UInt8] = [0xFF, 0xFF, 0x01, 0x01, 0x08]
                let checkCount = min(bytes.count, pinPrefix.count)
                if Array(bytes.prefix(checkCount)) == Array(pinPrefix.prefix(checkCount)) {
                    guard bytes.count >= 6 else {
                        break
                    }
                    if let status = ModbusPinStatus(rawValue: bytes[5]) {
                        events.append(.pinStatus(status))
                        buffer.removeFirst(6)
                        continue
                    }
                }
            }

            if bytes[0] == 0xFF && bytes[1] == 0x03 {
                guard bytes.count >= 3 else {
                    break
                }
                let byteCount = Int(bytes[2])
                if byteCount < 2 || byteCount > 240 || byteCount % 2 != 0 {
                    buffer.removeFirst()
                    continue
                }
                let totalLength = 3 + byteCount + 2
                guard bytes.count >= totalLength else {
                    break
                }
                let candidate = Data(bytes.prefix(totalLength))
                if TianPowerProtocol.decodeModbusRealtimeFrame(candidate, into: &telemetry, now: now) {
                    events.append(.realtimeRegistersDecoded)
                    buffer.removeFirst(totalLength)
                    continue
                }
                buffer.removeFirst()
                continue
            }

            buffer.removeFirst()
        }
        return events
    }
}
