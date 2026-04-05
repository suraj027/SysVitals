//
//  SMCService.swift
//  SysVitals
//
//  Reads hardware sensor data from the Apple SMC (System Management Controller).
//  Requires App Sandbox to be disabled or have appropriate entitlements.
//

import Foundation
import IOKit

final class SMCService {

    // MARK: - SMC Struct Layout (must match kernel's SMCKeyData_t)

    private typealias SMCBytes = (
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
    )

    private struct Vers {
        var major: UInt8 = 0
        var minor: UInt8 = 0
        var build: UInt8 = 0
        var reserved: UInt8 = 0
        var release: UInt16 = 0
    }

    private struct PLimitData {
        var version: UInt16 = 0
        var length: UInt16 = 0
        var cpuPLimit: UInt32 = 0
        var gpuPLimit: UInt32 = 0
        var memPLimit: UInt32 = 0
    }

    private struct KeyInfo {
        var dataSize: IOByteCount = 0  // UInt on 64-bit
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
    }

    private struct SMCKeyData {
        var key: UInt32 = 0
        var vers = Vers()
        var pLimitData = PLimitData()
        var keyInfo = KeyInfo()
        var padding: UInt16 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: SMCBytes = (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,
                               0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)
    }

    // SMC call constants
    private static let selectorKernel: UInt32 = 2
    private static let cmdReadKey: UInt8 = 5
    private static let cmdGetKeyInfo: UInt8 = 9

    // MARK: - Properties

    private var connection: io_connect_t = 0

    // MARK: - Lifecycle

    /// Returns nil if SMC cannot be opened (e.g. sandbox restriction).
    init?() {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSMC")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        let result = IOServiceOpen(service, mach_task_self_, 0, &connection)
        guard result == kIOReturnSuccess else { return nil }
    }

    deinit {
        if connection != 0 {
            IOServiceClose(connection)
        }
    }

    // MARK: - Public API

    /// Reads a temperature value for the given SMC key (e.g. "TC0P").
    func readTemperature(key: String) -> Double? {
        guard let info = getKeyInfo(key: key) else { return nil }
        guard let bytes = readBytes(key: key, dataSize: UInt32(info.dataSize)) else { return nil }
        return decodeTemperature(bytes: bytes, dataType: info.dataType)
    }

    // MARK: - SMC Communication

    private func getKeyInfo(key: String) -> (dataSize: IOByteCount, dataType: UInt32)? {
        var input = SMCKeyData()
        var output = SMCKeyData()

        input.key = fourCC(key)
        input.data8 = Self.cmdGetKeyInfo

        guard call(input: &input, output: &output) else { return nil }
        return (output.keyInfo.dataSize, output.keyInfo.dataType)
    }

    private func readBytes(key: String, dataSize: UInt32) -> [UInt8]? {
        var input = SMCKeyData()
        var output = SMCKeyData()

        input.key = fourCC(key)
        input.data8 = Self.cmdReadKey
        input.keyInfo.dataSize = IOByteCount(dataSize)

        guard call(input: &input, output: &output) else { return nil }

        // Extract bytes from the tuple using Mirror
        let mirror = Mirror(reflecting: output.bytes)
        return mirror.children.prefix(Int(dataSize)).compactMap { $0.value as? UInt8 }
    }

    private func call(input: inout SMCKeyData, output: inout SMCKeyData) -> Bool {
        var outputSize = MemoryLayout<SMCKeyData>.stride

        let result = IOConnectCallStructMethod(
            connection,
            Self.selectorKernel,
            &input,
            MemoryLayout<SMCKeyData>.stride,
            &output,
            &outputSize
        )
        return result == kIOReturnSuccess
    }

    // MARK: - Data Conversion

    private func decodeTemperature(bytes: [UInt8], dataType: UInt32) -> Double? {
        let typeStr = String(bytes: [
            UInt8((dataType >> 24) & 0xFF),
            UInt8((dataType >> 16) & 0xFF),
            UInt8((dataType >> 8) & 0xFF),
            UInt8(dataType & 0xFF)
        ], encoding: .ascii) ?? ""

        var value: Double?

        switch typeStr {
        case "flt ":
            // Float32 (big-endian from SMC)
            guard bytes.count >= 4 else { return nil }
            let bits = UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16
                     | UInt32(bytes[2]) << 8  | UInt32(bytes[3])
            value = Double(Float(bitPattern: bits))

        case "sp78":
            // Signed fixed-point 7.8
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bytes[0]) << 8 | Int16(bytes[1])
            value = Double(raw) / 256.0

        case "sp87":
            // Signed fixed-point 8.7
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bytes[0]) << 8 | Int16(bytes[1])
            value = Double(raw) / 128.0

        default:
            // Fallback: try sp78
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bytes[0]) << 8 | Int16(bytes[1])
            value = Double(raw) / 256.0
        }

        // Sanity check: valid temperature range
        guard let temp = value, temp > 0, temp < 150 else { return nil }
        return temp
    }

    private func fourCC(_ key: String) -> UInt32 {
        var result: UInt32 = 0
        for byte in key.utf8.prefix(4) {
            result = (result << 8) | UInt32(byte)
        }
        return result
    }
}
