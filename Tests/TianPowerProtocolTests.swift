import Foundation
import XCTest

/**
 * 天邦达双协议编解码 小哈广播解析与探测结论单元测试
 */
final class TianPowerProtocolTests: XCTestCase {
    func testParseXiaohaBroadcastNames() {
        let standard = TianPowerProtocol.parseXiaohaBroadcastName("HB8913003573SOC85")
        XCTAssertEqual(
            standard,
            XiaohaBroadcastInfo(batteryNo: "8913003573", socPercent: 85, rawName: "HB8913003573SOC85")
        )

        let doubleB = TianPowerProtocol.parseXiaohaBroadcastName("HBB8913003573SOC92")
        XCTAssertEqual(
            doubleB,
            XiaohaBroadcastInfo(batteryNo: "8913003573", socPercent: 92, rawName: "HBB8913003573SOC92")
        )

        XCTAssertNil(TianPowerProtocol.parseXiaohaBroadcastName("YuF_1234"))
        XCTAssertNil(TianPowerProtocol.parseXiaohaBroadcastName("BlueBabe-01"))
        XCTAssertNil(TianPowerProtocol.parseXiaohaBroadcastName("HBSOC80"))
        XCTAssertNil(TianPowerProtocol.parseXiaohaBroadcastName("HB8913003573SOC"))
        XCTAssertNil(TianPowerProtocol.parseXiaohaBroadcastName(""))
    }

    func testBuildFF00Requests() {
        XCTAssertEqual(
            TianPowerProtocol.hexString(from: TianPowerProtocol.buildFF00Request(.softwareVersion)),
            "55 04 81 AA"
        )
        XCTAssertEqual(
            TianPowerProtocol.hexString(from: TianPowerProtocol.buildFF00Request(.status)),
            "55 04 83 AA"
        )
        XCTAssertEqual(
            TianPowerProtocol.hexString(from: TianPowerProtocol.buildFF00Request(.cellVoltages17To24)),
            "55 04 8A AA"
        )
    }

    func testDecodeFF00VersionStatusGeneralMosfetAndTemperatures() {
        var telemetry = BMSTelemetry()

        let swFrame = makeFF00Frame(command: 0x81, payload: Array("0.1.10".utf8) + Array(repeating: 0x00, count: 10))
        XCTAssertEqual(TianPowerProtocol.decodeFF00Response(swFrame, into: &telemetry), .decoded(.softwareVersion))
        XCTAssertEqual(telemetry.softwareVersion, "0.1.10")

        let hwFrame = makeFF00Frame(command: 0x82, payload: Array("TP-LT55".utf8) + Array(repeating: 0x00, count: 9))
        XCTAssertEqual(TianPowerProtocol.decodeFF00Response(hwFrame, into: &telemetry), .decoded(.hardwareVersion))
        XCTAssertEqual(telemetry.hardwareModel, "TP-LT55")

        let statusPayload: [UInt8] = [
            0x00, 0x44,
            0x1D, 0xE2,
            0xFF, 0xC9,
            0x00, 0x78,
            0x00, 0xF5,
            0xF9, 0xFA,
            0x00, 0x00,
            0x00, 0x63
        ]
        let statusFrame = makeFF00Frame(command: 0x83, payload: statusPayload)
        XCTAssertEqual(TianPowerProtocol.decodeFF00Response(statusFrame, into: &telemetry), .decoded(.status))
        XCTAssertEqual(telemetry.socPercent ?? 0, 68, accuracy: 0.001)
        XCTAssertEqual(telemetry.totalVoltageV ?? 0, 76.50, accuracy: 0.001)
        XCTAssertEqual(telemetry.averageTempC ?? 0, -5.5, accuracy: 0.001)
        XCTAssertEqual(telemetry.ambientTempC ?? 0, 12.0, accuracy: 0.001)
        XCTAssertEqual(telemetry.mosfetTempC ?? 0, 24.5, accuracy: 0.001)
        XCTAssertEqual(telemetry.currentA ?? 0, -15.42, accuracy: 0.001)
        XCTAssertEqual(telemetry.powerW ?? 0, 76.50 * -15.42, accuracy: 0.01)
        XCTAssertEqual(telemetry.sohPercent ?? 0, 99, accuracy: 0.001)

        let generalPayload: [UInt8] = [
            0x14, 0x04,
            0x0F, 0xA0,
            0x0A, 0xA0,
            0x00, 0x80,
            0x01, 0x00,
            0x00, 0x00,
            0x00, 0x00,
            0x00, 0x00
        ]
        let generalFrame = makeFF00Frame(command: 0x84, payload: generalPayload)
        XCTAssertEqual(TianPowerProtocol.decodeFF00Response(generalFrame, into: &telemetry), .decoded(.generalInfo))
        XCTAssertEqual(telemetry.cellCount, 20)
        XCTAssertEqual(telemetry.tempSensorCount, 4)
        XCTAssertEqual(telemetry.nominalCapacityAh ?? 0, 40.0, accuracy: 0.001)
        XCTAssertEqual(telemetry.remainingCapacityAh ?? 0, 27.2, accuracy: 0.001)
        XCTAssertEqual(telemetry.cycleCount, 128)
        XCTAssertEqual(telemetry.activeAlarms, ["压差过大告警"])

        let mosPayload: [UInt8] = [
            0x00, 0x23,
            0x00, 0x00,
            0x00, 0x00,
            0x00, 0x00,
            0x00, 0x00,
            0x00, 0x09,
            0x00, 0x00,
            0x00, 0x00
        ]
        let mosFrame = makeFF00Frame(command: 0x85, payload: mosPayload)
        XCTAssertEqual(TianPowerProtocol.decodeFF00Response(mosFrame, into: &telemetry), .decoded(.mosfetStatus))
        XCTAssertEqual(telemetry.chargingMosOn, true)
        XCTAssertEqual(telemetry.dischargingMosOn, true)
        XCTAssertEqual(telemetry.limitingCurrent, true)
        XCTAssertEqual(telemetry.balancingActive, true)
        XCTAssertTrue(telemetry.isCellBalancing(1))
        XCTAssertFalse(telemetry.isCellBalancing(2))
        XCTAssertTrue(telemetry.isCellBalancing(4))

        let tempPayload: [UInt8] = [
            0xFF, 0xE0,
            0x00, 0x00,
            0x00, 0xE1,
            0x00, 0xE6,
            0x00, 0x00,
            0x00, 0x00,
            0x00, 0x00,
            0x00, 0x00
        ]
        let tempFrame = makeFF00Frame(command: 0x87, payload: tempPayload)
        XCTAssertEqual(TianPowerProtocol.decodeFF00Response(tempFrame, into: &telemetry), .decoded(.temperatures))
        XCTAssertEqual(telemetry.displayTemperaturesC.count, 4)
        XCTAssertEqual(telemetry.displayTemperaturesC[0], -3.2, accuracy: 0.001)
        XCTAssertEqual(telemetry.displayTemperaturesC[1], 0.0, accuracy: 0.001)
        XCTAssertEqual(telemetry.displayTemperaturesC[2], 22.5, accuracy: 0.001)
        XCTAssertEqual(telemetry.displayTemperaturesC[3], 23.0, accuracy: 0.001)
    }

    func testDecodeFF00TwentyAndTwentyFourCellsDeltaAndRejectInvalidFrames() {
        var telemetry = BMSTelemetry()

        let cells1To8: [UInt16] = [3810, 3815, 3820, 3825, 3830, 3835, 3840, 3845]
        let cells9To16: [UInt16] = [3820, 3822, 3824, 3826, 3828, 3830, 3832, 3834]
        let cells17To20ZeroTail: [UInt16] = [3800, 3810, 3850, 3840, 0, 0, 0, 0]

        XCTAssertEqual(
            TianPowerProtocol.decodeFF00Response(makeFF00CellFrame(command: 0x88, millivolts: cells1To8), into: &telemetry),
            .decoded(.cellVoltages1To8)
        )
        XCTAssertEqual(
            TianPowerProtocol.decodeFF00Response(makeFF00CellFrame(command: 0x89, millivolts: cells9To16), into: &telemetry),
            .decoded(.cellVoltages9To16)
        )
        XCTAssertEqual(
            TianPowerProtocol.decodeFF00Response(makeFF00CellFrame(command: 0x8A, millivolts: cells17To20ZeroTail), into: &telemetry),
            .decoded(.cellVoltages17To24)
        )

        XCTAssertEqual(telemetry.sortedCells.count, 20)
        XCTAssertEqual(telemetry.minCell?.index, 17)
        XCTAssertEqual(telemetry.minCell?.voltageV ?? 0, 3.800, accuracy: 0.0001)
        XCTAssertEqual(telemetry.maxCell?.index, 19)
        XCTAssertEqual(telemetry.maxCell?.voltageV ?? 0, 3.850, accuracy: 0.0001)
        XCTAssertEqual(telemetry.cellDeltaV ?? 0, 0.050, accuracy: 0.0001)

        let cells17To24Full: [UInt16] = [3805, 3810, 3815, 3820, 3825, 3830, 3835, 3860]
        XCTAssertEqual(
            TianPowerProtocol.decodeFF00Response(makeFF00CellFrame(command: 0x8A, millivolts: cells17To24Full), into: &telemetry),
            .decoded(.cellVoltages17To24)
        )
        XCTAssertEqual(telemetry.sortedCells.count, 24)
        XCTAssertEqual(telemetry.maxCell?.index, 24)
        XCTAssertEqual(telemetry.maxCell?.voltageV ?? 0, 3.860, accuracy: 0.0001)

        XCTAssertEqual(TianPowerProtocol.decodeFF00Response(Data([0x55, 0x14, 0x83, 0xAA]), into: &telemetry), .invalidFrame)
        var wrongEnd = makeFF00Frame(command: 0x83, payload: Array(repeating: 0, count: 16))
        wrongEnd[19] = 0x55
        XCTAssertEqual(TianPowerProtocol.decodeFF00Response(wrongEnd, into: &telemetry), .invalidFrame)
        var wrongFunc = makeFF00Frame(command: 0x83, payload: Array(repeating: 0, count: 16))
        wrongFunc[1] = 0x04
        XCTAssertEqual(TianPowerProtocol.decodeFF00Response(wrongFunc, into: &telemetry), .invalidFrame)
    }

    func testModbusCRC16RealtimeDecodeReassemblyAndPinRecognition() {
        XCTAssertEqual(TianPowerProtocol.modbusCRC16(Data("123456789".utf8)), 0x4B37)

        let readReq = TianPowerProtocol.buildModbusReadRequest()
        XCTAssertEqual(readReq.count, 8)
        let reqBody = readReq.prefix(6)
        let expectedReqCRC = TianPowerProtocol.modbusCRC16(reqBody)
        XCTAssertEqual(readReq[6], UInt8(expectedReqCRC & 0xFF))
        XCTAssertEqual(readReq[7], UInt8((expectedReqCRC >> 8) & 0xFF))

        var registers = Array(repeating: UInt16(0), count: 40)
        registers[0] = 0xFB2C
        registers[1] = 0x1461
        registers[2] = 58
        registers[3] = 100
        registers[4] = 0x04B1
        registers[5] = 0x0829
        registers[6] = 0x0829
        registers[7] = 31
        registers[8] = 3
        for cellOffset in 0..<16 {
            registers[15 + cellOffset] = UInt16(3262 + cellOffset)
        }
        registers[32] = 150
        registers[33] = 160
        registers[34] = 160
        registers[35] = 130
        registers[36] = 170

        var frame = Data([0xFF, 0x03, 80])
        for regValue in registers {
            frame.append(UInt8((regValue >> 8) & 0xFF))
            frame.append(UInt8(regValue & 0xFF))
        }
        let crc = TianPowerProtocol.modbusCRC16(frame)
        frame.append(UInt8(crc & 0xFF))
        frame.append(UInt8((crc >> 8) & 0xFF))

        var assembler = ModbusFrameAssembler()
        var telemetry = BMSTelemetry()
        var stream = Data([0x00])
        stream.append(frame)

        var collectedEvents: [ModbusDecodeEvent] = []
        var cursor = 0
        while cursor < stream.count {
            let endIndex = min(stream.count, cursor + 20)
            let chunk = stream.subdata(in: cursor..<endIndex)
            collectedEvents.append(contentsOf: assembler.append(chunk, into: &telemetry))
            cursor = endIndex
        }

        XCTAssertEqual(collectedEvents, [.realtimeRegistersDecoded])
        XCTAssertEqual(telemetry.protocolType, .modbusFFD0)
        XCTAssertEqual(telemetry.currentA ?? 0, -12.36, accuracy: 0.001)
        XCTAssertEqual(telemetry.totalVoltageV ?? 0, 52.17, accuracy: 0.001)
        XCTAssertEqual(telemetry.socPercent ?? 0, 58, accuracy: 0.001)
        XCTAssertEqual(telemetry.sohPercent ?? 0, 100, accuracy: 0.001)
        XCTAssertEqual(telemetry.remainingCapacityAh ?? 0, 120.1, accuracy: 0.001)
        XCTAssertEqual(telemetry.fullChargeCapacityAh ?? 0, 208.9, accuracy: 0.001)
        XCTAssertEqual(telemetry.nominalCapacityAh ?? 0, 208.9, accuracy: 0.001)
        XCTAssertEqual(telemetry.cycleCount, 31)
        XCTAssertEqual(telemetry.sortedCells.count, 16)
        XCTAssertEqual(telemetry.cellVoltagesV[1] ?? 0, 3.262, accuracy: 0.0001)
        XCTAssertEqual(telemetry.mosfetTempC ?? 0, 13.0, accuracy: 0.001)
        XCTAssertEqual(telemetry.ambientTempC ?? 0, 17.0, accuracy: 0.001)

        let pinFrame = Data([0xFF, 0xFF, 0x01, 0x01, 0x08, 0x04])
        XCTAssertEqual(TianPowerProtocol.parseModbusPinStatus(pinFrame), .customPinRequired)
        let firstPinHalf = assembler.append(pinFrame.prefix(3), into: &telemetry)
        XCTAssertTrue(firstPinHalf.isEmpty)
        let pinEvents = assembler.append(pinFrame.suffix(3), into: &telemetry)
        XCTAssertEqual(pinEvents, [.pinStatus(.customPinRequired)])
    }

    func testEvaluateVerdictScenarios() {
        let best = TianPowerProtocol.evaluateVerdict(
            isConnectable: true,
            isConnected: true,
            discoveredServiceUUIDs: ["1800", "FF00"],
            hasDecodedTelemetry: true,
            requiresPinAuth: false,
            hasCompletedDiscovery: true,
            hasReceivedUnparsedNotify: false,
            probeTimedOut: false
        )
        XCTAssertEqual(best, .bestCase)

        let mediumCustomService = TianPowerProtocol.evaluateVerdict(
            isConnectable: true,
            isConnected: true,
            discoveredServiceUUIDs: ["1800", "1801", "FEE8"],
            hasDecodedTelemetry: false,
            requiresPinAuth: false,
            hasCompletedDiscovery: true,
            hasReceivedUnparsedNotify: false,
            probeTimedOut: false
        )
        XCTAssertEqual(mediumCustomService, .mediumCase)

        let mediumPinRequired = TianPowerProtocol.evaluateVerdict(
            isConnectable: true,
            isConnected: true,
            discoveredServiceUUIDs: ["FFD0", "FFF0"],
            hasDecodedTelemetry: false,
            requiresPinAuth: true,
            hasCompletedDiscovery: true,
            hasReceivedUnparsedNotify: false,
            probeTimedOut: false
        )
        XCTAssertEqual(mediumPinRequired, .mediumCase)

        let mediumTimedOut = TianPowerProtocol.evaluateVerdict(
            isConnectable: true,
            isConnected: true,
            discoveredServiceUUIDs: ["1800", "FF00"],
            hasDecodedTelemetry: false,
            requiresPinAuth: false,
            hasCompletedDiscovery: true,
            hasReceivedUnparsedNotify: false,
            probeTimedOut: true
        )
        XCTAssertEqual(mediumTimedOut, .mediumCase)

        let lockedNotConnectable = TianPowerProtocol.evaluateVerdict(
            isConnectable: false,
            isConnected: false,
            discoveredServiceUUIDs: [],
            hasDecodedTelemetry: false,
            requiresPinAuth: false,
            hasCompletedDiscovery: false,
            hasReceivedUnparsedNotify: false,
            probeTimedOut: false
        )
        XCTAssertEqual(lockedNotConnectable, .lockedCase)

        let lockedStandardOnly = TianPowerProtocol.evaluateVerdict(
            isConnectable: true,
            isConnected: true,
            discoveredServiceUUIDs: ["1800", "1801", "180A"],
            hasDecodedTelemetry: false,
            requiresPinAuth: false,
            hasCompletedDiscovery: true,
            hasReceivedUnparsedNotify: false,
            probeTimedOut: false
        )
        XCTAssertEqual(lockedStandardOnly, .lockedCase)
    }

    private func makeFF00Frame(command: UInt8, payload: [UInt8]) -> Data {
        var bytes: [UInt8] = [0x55, 0x14, command]
        bytes.append(contentsOf: payload)
        bytes.append(0xAA)
        return Data(bytes)
    }

    private func makeFF00CellFrame(command: UInt8, millivolts: [UInt16]) -> Data {
        var payload: [UInt8] = []
        for mvValue in millivolts {
            payload.append(UInt8((mvValue >> 8) & 0xFF))
            payload.append(UInt8(mvValue & 0xFF))
        }
        return makeFF00Frame(command: command, payload: payload)
    }
}
