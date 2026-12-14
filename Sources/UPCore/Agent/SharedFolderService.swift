// SPDX-License-Identifier: Apache-2.0

import Darwin
import Foundation

/// Host end of `up.agent.fs`. Answers file operations issued by the U: volume
/// inside the guest and maps them onto one shared directory on this Mac.
public final class SharedFolderService: @unchecked Sendable {
    private static let headerBytes = 12
    private static let maxBodyBytes = 16 * 1024 * 1024

    private let rootURL: URL
    private let rootPath: String
    private let readOnly: Bool
    private let lock = NSLock()
    private var socket: TcpSocket?
    private var listener: TcpListener?
    private var thread: Thread?
    private var stopping = false
    private var handles: [UInt64: Handle] = [:]
    private var nextHandle: UInt64 = 1

    public var onStatus: (@Sendable (Bool) -> Void)?

    public init(rootURL: URL, readOnly: Bool = false) {
        self.rootURL = rootURL
        self.rootPath = rootURL.standardizedFileURL.path
        self.readOnly = readOnly
    }

    public func start(port: UInt16 = AgentChannel.dataPort) {
        stop()
        lock.lock()
        stopping = false
        lock.unlock()

        let thread = Thread { [weak self] in
            self?.run(port: port)
        }
        thread.name = "up.agent.fs"
        thread.stackSize = 512 * 1024
        lock.lock()
        self.thread = thread
        lock.unlock()
        thread.start()
    }

    public func stop() {
        lock.lock()
        stopping = true
        let current = socket
        let listener = self.listener
        socket = nil
        self.listener = nil
        thread = nil
        lock.unlock()
        listener?.closeSocket()
        current?.closeSocket()
        closeAllHandles()
        onStatus?(false)
    }

    private func run(port: UInt16) {
        while true {
            lock.lock()
            let stopping = self.stopping
            lock.unlock()
            if stopping { return }

            do {
                let listener = try TcpListener(port: port)
                lock.lock()
                self.listener = listener
                lock.unlock()

                let socket = try listener.accept()
                listener.closeSocket()
                lock.lock()
                self.listener = nil
                self.socket = socket
                lock.unlock()
                onStatus?(true)
                Log.guest.info("共享盘通道已连接")

                try serve(socket)
            } catch {
                Log.guest.debug("共享盘通道：\(error.localizedDescription, privacy: .public)")
            }

            lock.lock()
            let current = socket
            socket = nil
            lock.unlock()
            current?.closeSocket()
            closeAllHandles()
            onStatus?(false)

            lock.lock()
            let done = self.stopping
            lock.unlock()
            if done { return }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    private func serve(_ socket: TcpSocket) throws {
        while true {
            let header = try socket.readExactly(Self.headerBytes)
            let bodyLength = header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self) }
                .littleEndian
            let op = header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt16.self) }
                .littleEndian
            let id = header.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self) }
                .littleEndian

            guard bodyLength <= UInt32(Self.maxBodyBytes) else {
                throw UPCoreError.io("共享盘请求过大：\(bodyLength)")
            }

            let body = bodyLength > 0 ? try socket.readExactly(Int(bodyLength)) : Data()
            let (status, payload) = handle(op: op, body: body)
            try socket.write(frame(status: status, id: id, payload: payload))
        }
    }

    // MARK: - Dispatch

    private func handle(op: UInt16, body: Data) -> (Int32, Data) {
        var reader = ByteReader(body)
        switch op {
        case FsOp.stat.rawValue:
            guard let path = reader.string() else { return (EINVAL, Data()) }
            guard let full = resolve(path) else { return (EACCES, Data()) }
            guard let info = Self.fileInfo(full) else { return (errno, Data()) }
            return (0, info.serialized)

        case FsOp.list.rawValue:
            guard let path = reader.string() else { return (EINVAL, Data()) }
            guard let full = resolve(path) else { return (EACCES, Data()) }
            return list(full)

        case FsOp.open.rawValue:
            guard let path = reader.string(), let access = reader.u32(),
                let create = reader.u8(), let isDirectory = reader.u8()
            else { return (EINVAL, Data()) }
            guard let full = resolve(path) else { return (EACCES, Data()) }
            return open(full, access: access, create: create != 0, directory: isDirectory != 0)

        case FsOp.read.rawValue:
            guard let handle = reader.u64(), let offset = reader.u64(), let length = reader.u32() else {
                return (EINVAL, Data())
            }
            return read(handle, offset: Int64(bitPattern: offset), length: length)

        case FsOp.write.rawValue:
            guard let handle = reader.u64(), let offset = reader.u64() else { return (EINVAL, Data()) }
            let payload = reader.rest()
            return write(handle, offset: Int64(bitPattern: offset), data: payload)

        case FsOp.truncate.rawValue:
            guard let handle = reader.u64(), let size = reader.u64() else { return (EINVAL, Data()) }
            return truncate(handle, size: Int64(bitPattern: size))

        case FsOp.rename.rawValue:
            guard let from = reader.string(), let to = reader.string(), let replace = reader.u8() else {
                return (EINVAL, Data())
            }
            guard !readOnly else { return (EROFS, Data()) }
            guard let source = resolve(from), let target = resolve(to) else { return (EACCES, Data()) }
            if replace == 0, FileManager.default.fileExists(atPath: target) {
                return (EEXIST, Data())
            }
            if replace != 0 {
                try? FileManager.default.removeItem(atPath: target)
            }
            if Darwin.rename(source, target) == 0 {
                return (0, Data())
            }
            return (errno, Data())

        case FsOp.unlink.rawValue:
            guard let path = reader.string() else { return (EINVAL, Data()) }
            guard !readOnly else { return (EROFS, Data()) }
            guard let full = resolve(path) else { return (EACCES, Data()) }
            return remove(full)

        case FsOp.mkdir.rawValue:
            guard let path = reader.string() else { return (EINVAL, Data()) }
            guard !readOnly else { return (EROFS, Data()) }
            guard let full = resolve(path) else { return (EACCES, Data()) }
            if mkdir(full, 0o755) == 0 { return (0, Data()) }
            return (errno == EEXIST ? 0 : errno, Data())

        case FsOp.close.rawValue:
            guard let handle = reader.u64() else { return (EINVAL, Data()) }
            closeHandle(handle)
            return (0, Data())

        case FsOp.flush.rawValue:
            guard let handle = reader.u64() else { return (EINVAL, Data()) }
            guard let entry = handles[handle], entry.fd >= 0 else { return (0, Data()) }
            fsync(entry.fd)
            return (0, Data())

        case FsOp.fstat.rawValue:
            guard let handle = reader.u64() else { return (EINVAL, Data()) }
            return fstat(handle)

        default:
            return (ENOTSUP, Data())
        }
    }

    // MARK: - Operations

    private func open(_ path: String, access: UInt32, create: Bool, directory: Bool) -> (Int32, Data) {
        // Windows sometimes opens an existing directory without the FILE_DIRECTORY_FILE
        // flag; trusting that flag alone makes open(2) answer EISDIR.
        let directory = directory || (Self.fileInfo(path)?.isDirectory ?? false)
        if directory {
            if create, mkdir(path, 0o755) != 0, errno != EEXIST {
                return (errno, Data())
            }
            guard let info = Self.fileInfo(path), info.isDirectory else {
                return (ENOENT, Data())
            }
            let handle = allocateHandle(fd: -1, path: path, isDirectory: true)
            return (0, handlePayload(handle, info))
        }

        if create, readOnly {
            return (EROFS, Data())
        }

        let flags: Int32 = readOnly ? O_RDONLY : O_RDWR
        var descriptor = Darwin.open(path, flags | (create ? O_CREAT : 0), 0o644)
        if descriptor < 0, create, errno == ENOENT {
            _ = Darwin.mkdir((path as NSString).deletingLastPathComponent, 0o755)
            descriptor = Darwin.open(path, flags | O_CREAT, 0o644)
        }
        guard descriptor >= 0 else {
            return (errno, Data())
        }

        guard let info = Self.fileInfo(path) else {
            close(descriptor)
            return (errno, Data())
        }
        let handle = allocateHandle(fd: descriptor, path: path, isDirectory: false)
        return (0, handlePayload(handle, info))
    }

    private func read(_ handle: UInt64, offset: Int64, length: UInt32) -> (Int32, Data) {
        guard let entry = handles[handle], entry.fd >= 0 else { return (EINVAL, Data()) }
        guard length > 0 else { return (0, Data()) }

        var buffer = [UInt8](repeating: 0, count: Int(length))
        let count = buffer.withUnsafeMutableBytes { raw -> Int in
            pread(entry.fd, raw.baseAddress, Int(length), off_t(offset))
        }
        if count < 0 {
            return (errno, Data())
        }
        return (0, Data(buffer[0..<count]))
    }

    private func write(_ handle: UInt64, offset: Int64, data: Data) -> (Int32, Data) {
        guard let entry = handles[handle], entry.fd >= 0 else { return (EINVAL, Data()) }
        guard !readOnly else { return (EROFS, Data()) }

        let target = offset < 0 ? lseek(entry.fd, 0, SEEK_END) : off_t(offset)
        let written = data.withUnsafeBytes { raw -> Int in
            pwrite(entry.fd, raw.baseAddress, raw.count, target)
        }
        guard written >= 0 else {
            return (errno, Data())
        }

        guard let info = Self.fileInfo(entry.path) else { return (EIO, Data()) }
        var payload = Data(capacity: 4 + 64)
        payload.appendLittleEndian(UInt32(written))
        payload.append(info.serialized)
        return (0, payload)
    }

    private func truncate(_ handle: UInt64, size: Int64) -> (Int32, Data) {
        guard let entry = handles[handle] else { return (EINVAL, Data()) }
        guard !readOnly else { return (EROFS, Data()) }

        if entry.fd >= 0 {
            guard ftruncate(entry.fd, off_t(size)) == 0 else { return (errno, Data()) }
        } else {
            guard Darwin.truncate(entry.path, off_t(size)) == 0 else { return (errno, Data()) }
        }

        guard let info = Self.fileInfo(entry.path) else { return (EIO, Data()) }
        return (0, info.serialized)
    }

    private func fstat(_ handle: UInt64) -> (Int32, Data) {
        guard let entry = handles[handle] else { return (EINVAL, Data()) }
        guard let info = Self.fileInfo(entry.path) else { return (errno, Data()) }
        return (0, info.serialized)
    }

    private func list(_ path: String) -> (Int32, Data) {
        let manager = FileManager.default
        let names: [String]
        do {
            names = try manager.contentsOfDirectory(atPath: path)
        } catch {
            return (manager.fileExists(atPath: path) ? EIO : ENOENT, Data())
        }

        var entries: [(String, FileInfo)] = []
        entries.reserveCapacity(names.count)
        for name in names {
            if let info = Self.fileInfo((path as NSString).appendingPathComponent(name)) {
                entries.append((name, info))
            }
        }

        var payload = Data(capacity: 4 + entries.count * 96)
        payload.appendLittleEndian(UInt32(entries.count))
        for (name, info) in entries {
            payload.append(info.serialized)
            let bytes = Array(name.utf8)
            payload.appendLittleEndian(UInt32(bytes.count))
            payload.append(contentsOf: bytes)
        }
        return (0, payload)
    }

    private func remove(_ path: String) -> (Int32, Data) {
        if Darwin.unlink(path) == 0 {
            return (0, Data())
        }
        if errno == EISDIR || errno == EPERM {
            if Darwin.rmdir(path) == 0 {
                return (0, Data())
            }
        }
        return (errno, Data())
    }

    // MARK: - Handles

    private func allocateHandle(fd: Int32, path: String, isDirectory: Bool) -> UInt64 {
        let handle = nextHandle
        nextHandle += 1
        handles[handle] = Handle(fd: fd, path: path, isDirectory: isDirectory)
        return handle
    }

    private func handlePayload(_ handle: UInt64, _ info: FileInfo) -> Data {
        var payload = Data(capacity: 8 + 64)
        payload.appendLittleEndian(handle)
        payload.append(info.serialized)
        return payload
    }

    private func closeHandle(_ handle: UInt64) {
        guard let entry = handles.removeValue(forKey: handle) else { return }
        if entry.fd >= 0 {
            close(entry.fd)
        }
    }

    private func closeAllHandles() {
        for entry in handles.values where entry.fd >= 0 {
            close(entry.fd)
        }
        handles.removeAll()
    }

    // MARK: - Paths

    /// Maps a guest path onto the shared root, rejecting any traversal.
    private func resolve(_ path: String) -> String? {
        var parts: [String] = []
        for component in path.split(separator: "/") {
            switch component {
            case ".", "":
                continue
            case "..":
                return nil
            default:
                parts.append(String(component))
            }
        }

        guard !parts.isEmpty else { return rootPath }
        return rootPath + "/" + parts.joined(separator: "/")
    }

    // MARK: - Framing

    private func frame(status: Int32, id: UInt32, payload: Data) -> Data {
        var data = Data(capacity: Self.headerBytes + payload.count)
        data.appendLittleEndian(UInt32(payload.count))
        data.appendLittleEndian(UInt16(0))
        data.appendLittleEndian(UInt16(bitPattern: Int16(truncatingIfNeeded: status)))
        data.appendLittleEndian(id)
        data.append(payload)
        return data
    }

    // MARK: - Types

    private struct Handle {
        var fd: Int32
        var path: String
        var isDirectory: Bool
    }

    struct FileInfo {
        var attributes: UInt32
        var fileSize: UInt64
        var allocationSize: UInt64
        var creationTime: UInt64
        var lastAccessTime: UInt64
        var lastWriteTime: UInt64
        var changeTime: UInt64
        var indexNumber: UInt64
        var hardLinks: UInt32

        var isDirectory: Bool { attributes & 0x10 != 0 }

        var serialized: Data {
            var data = Data(capacity: 64)
            data.appendLittleEndian(attributes)
            data.appendLittleEndian(fileSize)
            data.appendLittleEndian(allocationSize)
            data.appendLittleEndian(creationTime)
            data.appendLittleEndian(lastAccessTime)
            data.appendLittleEndian(lastWriteTime)
            data.appendLittleEndian(changeTime)
            data.appendLittleEndian(indexNumber)
            data.appendLittleEndian(hardLinks)
            return data
        }

        static func fileTime(_ seconds: Int64, nanoseconds: Int64) -> UInt64 {
            let ticks = (seconds + 11_644_473_600) * 10_000_000 + nanoseconds / 100
            return UInt64(bitPattern: ticks)
        }
    }

    static func fileInfo(_ path: String) -> FileInfo? {
        var value = stat()
        guard lstat(path, &value) == 0 else { return nil }

        let isDirectory = (value.st_mode & S_IFMT) == S_IFDIR
        var attributes: UInt32 = isDirectory ? 0x10 : 0x80
        if (value.st_mode & S_IWUSR) == 0 {
            attributes |= 0x01  // FILE_ATTRIBUTE_READONLY
        }

        let creation = FileInfo.fileTime(
            Int64(value.st_birthtimespec.tv_sec), nanoseconds: Int64(value.st_birthtimespec.tv_nsec))
        let accessed = FileInfo.fileTime(
            Int64(value.st_atimespec.tv_sec), nanoseconds: Int64(value.st_atimespec.tv_nsec))
        let written = FileInfo.fileTime(
            Int64(value.st_mtimespec.tv_sec), nanoseconds: Int64(value.st_mtimespec.tv_nsec))
        let changed = FileInfo.fileTime(
            Int64(value.st_ctimespec.tv_sec), nanoseconds: Int64(value.st_ctimespec.tv_nsec))
        let size: UInt64 = isDirectory ? 0 : UInt64(bitPattern: Int64(value.st_size))
        let allocated = UInt64(value.st_blocks) * 512

        return FileInfo(
            attributes: attributes,
            fileSize: size,
            allocationSize: allocated,
            creationTime: creation,
            lastAccessTime: accessed,
            lastWriteTime: written,
            changeTime: changed,
            indexNumber: UInt64(value.st_ino),
            hardLinks: UInt32(value.st_nlink)
        )
    }
}

enum FsOp: UInt16 {
    case stat = 1
    case list = 2
    case open = 3
    case read = 4
    case write = 5
    case truncate = 6
    case rename = 7
    case unlink = 8
    case mkdir = 9
    case close = 10
    case flush = 11
    case fstat = 12
}

struct ByteReader {
    private let data: Data
    private var offset = 0

    init(_ data: Data) {
        self.data = data
    }

    mutating func u8() -> UInt8? {
        guard offset + 1 <= data.count else { return nil }
        defer { offset += 1 }
        return data[data.startIndex + offset]
    }

    mutating func u32() -> UInt32? {
        guard offset + 4 <= data.count else { return nil }
        defer { offset += 4 }
        return data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }.littleEndian
    }

    mutating func u64() -> UInt64? {
        guard offset + 8 <= data.count else { return nil }
        defer { offset += 8 }
        return data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self) }.littleEndian
    }

    mutating func string() -> String? {
        guard let length = u32() else { return nil }
        guard offset + Int(length) <= data.count else { return nil }
        let slice = data[(data.startIndex + offset)..<(data.startIndex + offset + Int(length))]
        offset += Int(length)
        return String(decoding: slice, as: UTF8.self)
    }

    mutating func rest() -> Data {
        let slice = data[(data.startIndex + offset)...]
        offset = data.count
        return Data(slice)
    }
}

extension Data {
    mutating func appendLittleEndian(_ value: UInt32) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }

    mutating func appendLittleEndian(_ value: UInt16) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }

    mutating func appendLittleEndian(_ value: UInt64) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}
