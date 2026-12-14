// SPDX-License-Identifier: Apache-2.0

import Darwin
import Foundation

/// Minimal blocking Unix-domain socket. Both agent channels are strictly
/// length-prefixed request/response, so a plain socket plus exact reads is all
/// the transport we need.
struct UnixSocket {
    let descriptor: Int32

    /// Wraps a descriptor that is already connected, e.g. one returned by
    /// ``UnixListener/accept()``.
    init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    init(path: String) throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw UPCoreError.io("无法创建套接字：\(String(cString: strerror(errno)))")
        }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)

        let pathBytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard pathBytes.count < capacity else {
            close(fd)
            throw UPCoreError.io("套接字路径过长：\(path)")
        }

        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: pathBytes)
            buffer[pathBytes.count] = 0
        }

        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }

        guard result == 0 else {
            let code = errno
            close(fd)
            throw UPCoreError.io("连接 \(path) 失败：\(String(cString: strerror(code)))")
        }

        var enabled: Int32 = 1
        setsockopt(fd, Int32(IPPROTO_TCP), TCP_NODELAY, &enabled, socklen_t(MemoryLayout<Int32>.size))
        descriptor = fd
    }

    func readExactly(_ count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        var buffer = [UInt8](repeating: 0, count: count)
        var filled = 0
        while filled < count {
            let read = buffer.withUnsafeMutableBytes { pointer -> Int in
                Darwin.read(descriptor, pointer.baseAddress!.advanced(by: filled), count - filled)
            }
            if read == 0 {
                throw ChannelError.closed
            }
            if read < 0 {
                if errno == EINTR { continue }
                throw UPCoreError.io("读取套接字失败：\(String(cString: strerror(errno)))")
            }
            filled += read
        }
        return Data(buffer)
    }

    func write(_ data: Data) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                let written = Darwin.write(descriptor, base.advanced(by: sent), raw.count - sent)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw UPCoreError.io("写入套接字失败：\(String(cString: strerror(errno)))")
                }
                sent += written
            }
        }
    }

    func closeSocket() {
        close(descriptor)
    }
}

enum ChannelError: Error, CustomStringConvertible {
    case closed

    var description: String { "通道已关闭" }
}

/// Listening end of a Unix-domain socket. QEMU dials in when the guest opens a
/// virtio-serial port, which guarantees the connection exists before any frame
/// is written.
struct UnixListener {
    let descriptor: Int32

    init(path: String) throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw UPCoreError.io("无法创建套接字：\(String(cString: strerror(errno)))")
        }

        unlink(path)

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)

        let pathBytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard pathBytes.count < capacity else {
            close(fd)
            throw UPCoreError.io("套接字路径过长：\(path)")
        }

        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: pathBytes)
            buffer[pathBytes.count] = 0
        }

        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }

        guard bound == 0, listen(fd, 1) == 0 else {
            let code = errno
            close(fd)
            throw UPCoreError.io("监听 \(path) 失败：\(String(cString: strerror(code)))")
        }

        descriptor = fd
    }

    func accept() throws -> UnixSocket {
        while true {
            let client = Darwin.accept(descriptor, nil, nil)
            if client >= 0 {
                return UnixSocket(descriptor: client)
            }
            if errno == EINTR { continue }
            throw UPCoreError.io("接受连接失败：\(String(cString: strerror(errno)))")
        }
    }

    func closeSocket() {
        close(descriptor)
    }
}
