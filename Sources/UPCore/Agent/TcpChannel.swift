// SPDX-License-Identifier: Apache-2.0

import Darwin
import Foundation

/// Host end of the U Tools channel.
///
/// The guest dials `10.0.2.2:<port>` through QEMU's user-mode network, which
/// slirp routes to `127.0.0.1` on this Mac. A plain loopback TCP socket keeps
/// the channel usable after either side restarts, unlike a virtio-serial port
/// whose state depends on the order in which QEMU and the guest open it.
public enum AgentChannel {
    public static let controlPort: UInt16 = 55_101
    public static let dataPort: UInt16 = 55_102
}

struct TcpSocket {
    let descriptor: Int32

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

struct TcpListener {
    let descriptor: Int32

    init(port: UInt16) throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw UPCoreError.io("无法创建套接字：\(String(cString: strerror(errno)))")
        }

        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)

        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        guard bound == 0, listen(fd, 1) == 0 else {
            let code = errno
            close(fd)
            throw UPCoreError.io("监听 127.0.0.1:\(port) 失败：\(String(cString: strerror(code)))")
        }

        descriptor = fd
    }

    func accept() throws -> TcpSocket {
        while true {
            let client = Darwin.accept(descriptor, nil, nil)
            if client >= 0 {
                var enabled: Int32 = 1
                setsockopt(
                    client, Int32(IPPROTO_TCP), TCP_NODELAY, &enabled,
                    socklen_t(MemoryLayout<Int32>.size))
                return TcpSocket(descriptor: client)
            }
            if errno == EINTR { continue }
            throw UPCoreError.io("接受连接失败：\(String(cString: strerror(errno)))")
        }
    }

    func closeSocket() {
        close(descriptor)
    }
}
