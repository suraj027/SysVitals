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
        var dataSize: UInt32 = 0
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
        // Check if app is sandboxed — IOServiceOpen will terminate a sandboxed process
        guard !Self.isSandboxed else { return nil }

        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSMC")
        )
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        let result = IOServiceOpen(service, mach_task_self_, 0, &connection)
        guard result == kIOReturnSuccess else { return nil }
    }

    private static var isSandboxed: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    deinit {
        if connection != 0 {
            IOServiceClose(connection)
        }
    }

    // MARK: - Public API

    /// Returns all SMC key names that start with the given prefix.
    func allKeys(prefix: String = "") -> [String] {
        // Read "#KEY" to get the total key count
        guard let info = getKeyInfo(key: "#KEY"),
              let bytes = readBytes(key: "#KEY", dataSize: UInt32(info.dataSize)),
              bytes.count >= 4 else { return [] }

        let count = Int(UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16
                      | UInt32(bytes[2]) << 8  | UInt32(bytes[3]))

        var keys: [String] = []
        for i in 0..<count {
            var input = SMCKeyData()
            var output = SMCKeyData()
            input.data8 = 8  // kSMCGetKeyFromIndex
            input.data32 = UInt32(i)

            guard call(input: &input, output: &output) else { continue }

            let keyChars = [
                UInt8((output.key >> 24) & 0xFF),
                UInt8((output.key >> 16) & 0xFF),
                UInt8((output.key >> 8) & 0xFF),
                UInt8(output.key & 0xFF)
            ]
            if let keyStr = String(bytes: keyChars, encoding: .ascii) {
                if prefix.isEmpty || keyStr.hasPrefix(prefix) {
                    keys.append(keyStr)
                }
            }
        }
        return keys
    }

    /// Returns raw debug info for a key: data type string, size, and raw bytes.
    func debugKey(key: String) -> (type: String, size: UInt32, bytes: [UInt8])? {
        guard let info = getKeyInfo(key: key) else { return nil }
        guard let bytes = readBytes(key: key, dataSize: info.dataSize) else { return nil }

        let typeStr = String(bytes: [
            UInt8((info.dataType >> 24) & 0xFF),
            UInt8((info.dataType >> 16) & 0xFF),
            UInt8((info.dataType >> 8) & 0xFF),
            UInt8(info.dataType & 0xFF)
        ], encoding: .ascii) ?? "????"
        return (type: typeStr, size: info.dataSize, bytes: bytes)
    }

    /// Reads a temperature value for the given SMC key (e.g. "TC0P").
    func readTemperature(key: String) -> Double? {
        guard let info = getKeyInfo(key: key) else { return nil }
        guard let bytes = readBytes(key: key, dataSize: UInt32(info.dataSize)) else { return nil }
        return decodeTemperature(bytes: bytes, dataType: info.dataType)
    }

    /// Reads temperature by directly requesting 4 bytes as a float, bypassing key type
    /// discovery. Used for SMC keys where getKeyInfo returns dataType = 0 (e.g. restricted
    /// battery sensors on Apple Silicon that still return valid float data when read directly).
    func readTemperatureForced(key: String) -> Double? {
        guard let bytes = readBytes(key: key, dataSize: 4), bytes.count == 4 else { return nil }
        let bitsLE = UInt32(bytes[0]) | UInt32(bytes[1]) << 8
                   | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
        let temp = Double(Float(bitPattern: bitsLE))
        guard temp > 0 && temp < 150 else { return nil }
        return temp
    }

    // MARK: - SMC Communication

    private func getKeyInfo(key: String) -> (dataSize: UInt32, dataType: UInt32)? {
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
        input.keyInfo.dataSize = dataSize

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
            // Float32 — little-endian on Apple Silicon, big-endian on Intel
            guard bytes.count >= 4 else { return nil }
            // Try little-endian first (Apple Silicon)
            let bitsLE = UInt32(bytes[0]) | UInt32(bytes[1]) << 8
                       | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
            let tempLE = Double(Float(bitPattern: bitsLE))
            if tempLE > 0 && tempLE < 150 {
                value = tempLE
            } else {
                // Fallback: big-endian (Intel)
                let bitsBE = UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16
                           | UInt32(bytes[2]) << 8  | UInt32(bytes[3])
                value = Double(Float(bitPattern: bitsBE))
            }

        case "ioft":
            // IOKit fixed-point 16.16 (little-endian UInt32)
            guard bytes.count >= 4 else { return nil }
            let raw = UInt32(bytes[0]) | UInt32(bytes[1]) << 8
                    | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
            value = Double(raw) / 65536.0

        case "sp78":
            // Signed fixed-point 7.8 (big-endian)
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bytes[0]) << 8 | Int16(bytes[1])
            value = Double(raw) / 256.0

        case "sp87":
            // Signed fixed-point 8.7 (big-endian)
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bytes[0]) << 8 | Int16(bytes[1])
            value = Double(raw) / 128.0

        case "ui8 ":
            // Unsigned 8-bit integer — raw value is degrees Celsius
            guard bytes.count >= 1 else { return nil }
            value = Double(bytes[0])

        case "ui16":
            // Unsigned 16-bit — encoded as 1/100 Kelvin (big-endian), used by Apple Silicon battery sensors
            guard bytes.count >= 2 else { return nil }
            let rawBE = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
            let celsiusBE = Double(rawBE) / 100.0 - 273.15
            if celsiusBE > 0 && celsiusBE < 150 {
                value = celsiusBE
            } else {
                // Try little-endian
                let rawLE = UInt16(bytes[0]) | UInt16(bytes[1]) << 8
                let celsiusLE = Double(rawLE) / 100.0 - 273.15
                value = celsiusLE
            }

        case "si16":
            // Signed 16-bit — encoded as 1/100 Kelvin (big-endian)
            guard bytes.count >= 2 else { return nil }
            let rawBE = Int16(bytes[0]) << 8 | Int16(bytes[1])
            value = Double(rawBE) / 100.0 - 273.15

        default:
            return nil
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
