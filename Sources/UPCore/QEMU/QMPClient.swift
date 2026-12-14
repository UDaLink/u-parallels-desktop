// SPDX-License-Identifier: Apache-2.0

import Darwin
import Foundation

/// Minimal QMP client over a Unix socket. QEMU only exposes graceful shutdown,
/// pause/resume and synthetic keys through QMP; the protocol is line-delimited
/// JSON, so a blocking reader on a background queue is enough.
final class QMPClient: @unchecked Sendable {
    private let fd: Int32
    private let lock = NSLock()
    private var buffer = Data()

    init(socketPath: String) throws {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw UPCoreError.io("无法创建 QMP 套接字")
        }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            close(descriptor)
            throw UPCoreError.io("QMP 套接字路径过长")
        }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: pathBytes.count + 1) { destination in
                for (index, byte) in pathBytes.enumerated() {
                    destination[index] = CChar(bitPattern: byte)
                }
                destination[pathBytes.count] = 0
            }
        }

        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                connect(descriptor, socketAddress, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            close(descriptor)
            throw UPCoreError.io("无法连接 QMP：\(String(cString: strerror(errno)))")
        }
        self.fd = descriptor
    }

    deinit {
        close(fd)
    }

    func handshake() throws {
        _ = try readLine()
        _ = try execute("qmp_capabilities")
    }

    @discardableResult
    func execute(_ command: String, arguments: [String: Any]? = nil) throws -> [String: Any] {
        lock.lock()
        defer { lock.unlock() }

        var payload: [String: Any] = ["execute": command]
        if let arguments {
            payload["arguments"] = arguments
        }
        let data = try JSONSerialization.data(withJSONObject: payload)
        var line = data
        line.append(0x0A)
        try writeAll(line)

        while true {
            let responseLine = try readLineLocked()
            guard let responseData = responseLine.data(using: .utf8),
                let object = try JSONSerialization.jsonObject(with: responseData) as? [String: Any]
            else {
                continue
            }
            if let error = object["error"] as? [String: Any] {
                let description = error["desc"] as? String ?? "QMP 命令失败"
                throw UPCoreError.io(description)
            }
            if object["return"] != nil {
                return object
            }
            // Asynchronous events are ignored here; process state is tracked by
            // the backend itself.
        }
    }

    func sendKey(_ qcode: String) throws {
        try execute("send-key", arguments: ["keys": [["type": "qcode", "data": qcode]]])
    }

    func quit() {
        try? execute("quit")
    }

    // MARK: - Socket IO

    private func writeAll(_ data: Data) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var offset = 0
            while offset < rawBuffer.count {
                let written = write(fd, base.advanced(by: offset), rawBuffer.count - offset)
                if written <= 0 {
                    throw UPCoreError.io("QMP 写入失败")
                }
                offset += written
            }
        }
    }

    private func readLine() throws -> String {
        lock.lock()
        defer { lock.unlock() }
        return try readLineLocked()
    }

    private func readLineLocked() throws -> String {
        while true {
            if let newline = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[..<newline]
                buffer.removeSubrange(...newline)
                return String(decoding: lineData, as: UTF8.self)
            }
            var chunk = [UInt8](repeating: 0, count: 4096)
            let count = read(fd, &chunk, chunk.count)
            guard count > 0 else {
                throw UPCoreError.io("QMP 连接已关闭")
            }
            buffer.append(contentsOf: chunk[0..<count])
        }
    }
}
