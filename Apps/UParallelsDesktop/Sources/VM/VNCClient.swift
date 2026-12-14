// SPDX-License-Identifier: Apache-2.0

import CoreGraphics
import Darwin
import Foundation

/// Minimal RFB (VNC) client for QEMU's local Unix-socket server. It speaks the
/// raw encoding only: on a Unix socket that is effectively shared memory speed,
/// and it avoids pulling a compression library into the host.
final class VNCClient: @unchecked Sendable {
    var onFrame: ((CGImage) -> Void)?
    var onError: ((String) -> Void)?
    var onConnected: ((Int, Int) -> Void)?

    private let fd: Int32
    private let sendLock = NSLock()
    private let stateLock = NSLock()
    private var running = true
    private var thread: Thread?

    private var width = 0
    private var height = 0
    private var bytesPerPixel = 4
    private var framebuffer = Data()
    private var lastImage: CGImage?

    init(socketPath: String) throws {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else {
            throw VNCError.socket("无法创建 VNC 套接字")
        }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            close(descriptor)
            throw VNCError.socket("VNC 套接字路径过长")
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
            throw VNCError.socket("无法连接 VNC：\(String(cString: strerror(errno)))")
        }
        self.fd = descriptor
    }

    deinit {
        stop()
    }

    func start() {
        let thread = Thread { [weak self] in
            self?.run()
        }
        thread.name = "VNCClient"
        self.thread = thread
        thread.start()
    }

    /// Returns the most recent frame, so a view created after the initial
    /// framebuffer update still has something to draw.
    func currentImage() -> CGImage? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return lastImage
    }

    func stop() {
        stateLock.lock()
        guard running else {
            stateLock.unlock()
            return
        }
        running = false
        stateLock.unlock()
        shutdown(fd, SHUT_RDWR)
        close(fd)
    }

    // MARK: - Input

    func sendPointer(x: Int, y: Int, buttonMask: Int) {
        var message = Data([5, UInt8(buttonMask & 0xFF)])
        appendUInt16(&message, UInt16(clamping: x))
        appendUInt16(&message, UInt16(clamping: y))
        send(message)
    }

    func sendKey(keysym: UInt32, down: Bool) {
        var message = Data([4, down ? 1 : 0, 0, 0])
        appendUInt32(&message, keysym)
        send(message)
    }

    func sendClipboard(_ text: String) {
        guard let data = text.data(using: .isoLatin1) else { return }
        var message = Data([6, 0, 0, 0])
        appendUInt32(&message, UInt32(data.count))
        message.append(data)
        send(message)
    }

    // MARK: - Protocol

    private func run() {
        do {
            try handshake()
            try setPixelFormat()
            try setEncodings()
            try requestUpdate(incremental: false)

            while isRunning {
                let type = try readUInt8()
                switch type {
                case 0:
                    try readFramebufferUpdate()
                case 1:
                    _ = try readData(5)
                    let count = Int(try readUInt16())
                    _ = try readData(count * 6)
                case 2:
                    break
                case 3:
                    _ = try readData(3)
                    let length = Int(try readUInt32())
                    _ = try readData(length)
                default:
                    throw VNCError.protocol("未知的 VNC 消息：\(type)")
                }
            }
        } catch {
            guard isRunning else { return }
            report(error.localizedDescription)
        }
    }

    private func handshake() throws {
        let serverVersion = try readData(12)
        guard String(decoding: serverVersion, as: UTF8.self).hasPrefix("RFB ") else {
            throw VNCError.protocol("不是 VNC 服务")
        }
        send(Data("RFB 003.008\n".utf8))

        let typeCount = Int(try readUInt8())
        guard typeCount > 0 else {
            throw VNCError.protocol("VNC 服务拒绝了连接")
        }
        let types = try readData(typeCount)
        guard types.contains(1) else {
            throw VNCError.protocol("VNC 服务要求密码，当前未配置")
        }
        send(Data([1]))

        let securityResult = try readUInt32()
        guard securityResult == 0 else {
            throw VNCError.protocol("VNC 认证失败")
        }

        send(Data([1]))  // shared desktop

        width = Int(try readUInt16())
        height = Int(try readUInt16())
        let pixelFormat = try readData(16)
        bytesPerPixel = Int(pixelFormat[0]) / 8
        let nameLength = Int(try readUInt32())
        _ = try readData(nameLength)

        guard width > 0, height > 0, bytesPerPixel == 4 else {
            throw VNCError.protocol("不支持的 VNC 画面格式")
        }
        framebuffer = Data(count: width * height * 4)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.onConnected?(self.width, self.height)
        }
    }

    private func setPixelFormat() throws {
        var message = Data([0, 0, 0, 0])
        message.append(contentsOf: [32, 24, 0, 1])
        appendUInt16(&message, 255)
        appendUInt16(&message, 255)
        appendUInt16(&message, 255)
        message.append(contentsOf: [16, 8, 0, 0, 0, 0])
        send(message)
    }

    private func setEncodings() throws {
        let encodings: [Int32] = [0, -223]
        var message = Data([2, 0])
        appendUInt16(&message, UInt16(encodings.count))
        for encoding in encodings {
            appendUInt32(&message, UInt32(bitPattern: encoding))
        }
        send(message)
    }

    private func requestUpdate(incremental: Bool) throws {
        var message = Data([3, incremental ? 1 : 0])
        appendUInt16(&message, 0)
        appendUInt16(&message, 0)
        appendUInt16(&message, UInt16(width))
        appendUInt16(&message, UInt16(height))
        send(message)
    }

    private func readFramebufferUpdate() throws {
        _ = try readUInt8()
        let rectangleCount = Int(try readUInt16())
        var changed = false

        for _ in 0..<rectangleCount {
            let x = Int(try readUInt16())
            let y = Int(try readUInt16())
            let rectWidth = Int(try readUInt16())
            let rectHeight = Int(try readUInt16())
            let encoding = Int32(bitPattern: try readUInt32())

            switch encoding {
            case 0:
                let byteCount = rectWidth * rectHeight * bytesPerPixel
                let bytes = try readData(byteCount)
                copyRaw(
                    bytes,
                    x: x,
                    y: y,
                    width: rectWidth,
                    height: rectHeight
                )
                changed = true
            case -223:
                resize(width: rectWidth, height: rectHeight)
                changed = true
            case -308:
                let screenCount = Int(try readUInt32())
                if screenCount > 0 {
                    _ = try readData(screenCount * 16)
                }
                resize(width: rectWidth, height: rectHeight)
                changed = true
            default:
                throw VNCError.protocol("不支持的 VNC 编码：\(encoding)")
            }
        }

        if changed {
            emitFrame()
        }
        try requestUpdate(incremental: true)
    }

    private func copyRaw(_ bytes: Data, x: Int, y: Int, width rectWidth: Int, height rectHeight: Int) {
        guard x >= 0, y >= 0, x + rectWidth <= width, y + rectHeight <= height else {
            return
        }
        let destinationStride = width * 4
        let sourceStride = rectWidth * 4
        framebuffer.withUnsafeMutableBytes { destination in
            bytes.withUnsafeBytes { source in
                guard let destinationBase = destination.baseAddress,
                    let sourceBase = source.baseAddress
                else { return }
                for row in 0..<rectHeight {
                    let destinationRow =
                        destinationBase
                        .advanced(by: (y + row) * destinationStride + x * 4)
                    let sourceRow = sourceBase.advanced(by: row * sourceStride)
                    destinationRow.copyMemory(from: sourceRow, byteCount: sourceStride)
                }
            }
        }
    }

    private func resize(width newWidth: Int, height newHeight: Int) {
        guard newWidth > 0, newHeight > 0 else { return }
        width = newWidth
        height = newHeight
        framebuffer = Data(count: newWidth * newHeight * 4)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.onConnected?(self.width, self.height)
        }
    }

    private func emitFrame() {
        let data = framebuffer
        let imageWidth = width
        let imageHeight = height
        guard imageWidth > 0, imageHeight > 0 else { return }
        guard let provider = CGDataProvider(data: data as CFData) else { return }
        let bitmapInfo =
            CGBitmapInfo.byteOrder32Little.rawValue
            | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard
            let image = CGImage(
                width: imageWidth,
                height: imageHeight,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: imageWidth * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            )
        else { return }
        stateLock.lock()
        lastImage = image
        stateLock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.onFrame?(image)
        }
    }

    private var isRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return running
    }

    private func report(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onError?(message)
        }
    }

    // MARK: - Socket helpers

    private func send(_ data: Data) {
        sendLock.lock()
        defer { sendLock.unlock() }
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var offset = 0
            while offset < rawBuffer.count {
                let written = write(fd, base.advanced(by: offset), rawBuffer.count - offset)
                if written <= 0 {
                    return
                }
                offset += written
            }
        }
    }

    private func readData(_ count: Int) throws -> Data {
        guard count >= 0 else { throw VNCError.protocol("无效的 VNC 长度") }
        var data = Data(count: count)
        var offset = 0
        while offset < count {
            let readCount = data.withUnsafeMutableBytes { rawBuffer -> Int in
                guard let base = rawBuffer.baseAddress else { return 0 }
                return read(fd, base.advanced(by: offset), count - offset)
            }
            guard readCount > 0 else {
                throw VNCError.protocol("VNC 连接已关闭")
            }
            offset += readCount
        }
        return data
    }

    private func readUInt8() throws -> UInt8 {
        let data = try readData(1)
        return data[0]
    }

    private func readUInt16() throws -> UInt16 {
        let data = try readData(2)
        return data.withUnsafeBytes { $0.loadUnaligned(as: UInt16.self).bigEndian }
    }

    private func readUInt32() throws -> UInt32 {
        let data = try readData(4)
        return data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian }
    }

    private func appendUInt16(_ data: inout Data, _ value: UInt16) {
        var bigEndian = value.bigEndian
        withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
    }

    private func appendUInt32(_ data: inout Data, _ value: UInt32) {
        var bigEndian = value.bigEndian
        withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
    }
}

enum VNCError: LocalizedError {
    case socket(String)
    case `protocol`(String)

    var errorDescription: String? {
        switch self {
        case .socket(let message), .protocol(let message):
            return message
        }
    }
}
