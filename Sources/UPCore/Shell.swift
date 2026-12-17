// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Thin wrapper around `Process` for the few system tools we must call
/// (`diskutil`, `hdiutil`). Output is captured; failures carry stderr so the UI
/// can show something actionable instead of "command failed".
public enum Shell {
    public struct Result: Sendable {
        public let status: Int32
        public let stdout: String
        public let stderr: String
    }

    public static func run(
        _ executable: String,
        _ arguments: [String],
        environment: [String: String]? = nil
    ) throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment {
            var merged = ProcessInfo.processInfo.environment
            merged.merge(environment) { _, new in new }
            process.environment = merged
        }

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
        } catch {
            throw UPCoreError.io("无法执行 \(executable)：\(error.localizedDescription)")
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return Result(
            status: process.terminationStatus,
            stdout: String(decoding: outData, as: UTF8.self),
            stderr: String(decoding: errData, as: UTF8.self)
        )
    }

    public static func runChecked(
        _ executable: String,
        _ arguments: [String],
        context: String,
        environment: [String: String]? = nil
    ) throws -> Result {
        let result = try run(executable, arguments, environment: environment)
        guard result.status == 0 else {
            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw UPCoreError.io("\(context)失败（\(result.status)）：\(detail)")
        }
        return result
    }
}
