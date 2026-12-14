// SPDX-License-Identifier: Apache-2.0

import Foundation

/// One control message. The guest sends and receives the same shape, so a
/// single type covers both directions and unknown fields are simply ignored.
public struct ControlMessage: Codable, Sendable, Equatable {
    public var op: String
    public var v: Int?
    public var tools: String?
    public var gpu: Bool?
    public var share: Bool?
    public var staged: Bool?
    public var format: String?
    public var text: String?
    public var message: String?

    public init(
        op: String,
        v: Int? = nil,
        tools: String? = nil,
        gpu: Bool? = nil,
        share: Bool? = nil,
        staged: Bool? = nil,
        format: String? = nil,
        text: String? = nil,
        message: String? = nil
    ) {
        self.op = op
        self.v = v
        self.tools = tools
        self.gpu = gpu
        self.share = share
        self.staged = staged
        self.format = format
        self.text = text
        self.message = message
    }

    enum CodingKeys: String, CodingKey {
        case op
        case v
        case tools
        case gpu
        case share
        case staged
        case format
        case text
        case message
    }
}

public enum ControlOp {
    public static let hello = "hello"
    public static let clip = "clip"
    public static let ping = "ping"
    public static let pong = "pong"
    public static let log = "log"
    public static let protocolVersion = 1
}

/// What the guest reports about itself. Drives the status shown in the window
/// and tells the host when to switch the VM to virtio-gpu.
public struct GuestToolsStatus: Sendable, Equatable {
    public var connected = false
    public var version: String?
    public var gpu = false
    public var share = false
    public var staged = false

    public init() {}
}

/// Host end of `up.agent.ctl`. Reconnects on its own so a guest reboot or a
/// service restart never needs the VM to be restarted.
public final class ControlLink: @unchecked Sendable {
    private let lock = NSLock()
    private var socket: TcpSocket?
    private var listener: TcpListener?
    private var thread: Thread?
    private var stopping = false

    public var onStatus: (@Sendable (GuestToolsStatus) -> Void)?
    public var onClipboard: (@Sendable (String) -> Void)?

    private var status = GuestToolsStatus()

    public init() {}

    public func start(port: UInt16 = AgentChannel.controlPort) {
        stop()
        lock.lock()
        stopping = false
        lock.unlock()

        let thread = Thread { [weak self] in
            self?.run(port: port)
        }
        thread.name = "up.agent.ctl"
        thread.stackSize = 512 * 1024
        lock.lock()
        self.thread = thread
        lock.unlock()
        thread.start()
    }

    public func stop() {
        lock.lock()
        stopping = true
        let socket = self.socket
        let listener = self.listener
        self.socket = nil
        self.listener = nil
        self.thread = nil
        lock.unlock()

        listener?.closeSocket()
        socket?.closeSocket()
        publish(connected: false)
    }

    /// Sends a clipboard update to the guest. Failures are silent: the next
    /// change will be sent again once the channel is back.
    public func sendClipboard(_ text: String) {
        send(ControlMessage(op: ControlOp.clip, format: "text", text: text))
    }

    public func send(_ message: ControlMessage) {
        lock.lock()
        let socket = self.socket
        lock.unlock()
        guard let socket else { return }

        do {
            try socket.write(Self.frame(message))
        } catch {
            Log.guest.debug("控制通道写入失败：\(error.localizedDescription, privacy: .public)")
        }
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

                send(
                    ControlMessage(
                        op: ControlOp.hello,
                        v: ControlOp.protocolVersion
                    ))
                publish(connected: true)

                try readLoop(socket)
            } catch {
                Log.guest.debug("控制通道：\(error.localizedDescription, privacy: .public)")
            }

            lock.lock()
            let current = self.socket
            self.socket = nil
            lock.unlock()
            current?.closeSocket()
            publish(connected: false)

            lock.lock()
            let stopAfterFailure = self.stopping
            lock.unlock()
            if stopAfterFailure { return }

            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    private func readLoop(_ socket: TcpSocket) throws {
        while true {
            let header = try socket.readExactly(4)
            let length = header.withUnsafeBytes { raw in
                raw.loadUnaligned(as: UInt32.self).littleEndian
            }
            guard length > 0, length < 4 * 1024 * 1024 else {
                throw UPCoreError.io("控制帧长度异常：\(length)")
            }

            let payload = try socket.readExactly(Int(length))
            guard let message = try? JSONDecoder().decode(ControlMessage.self, from: payload) else {
                continue
            }

            switch message.op {
            case ControlOp.clip:
                if let text = message.text {
                    onClipboard?(text)
                }
            case ControlOp.hello, ControlOp.log:
                if let nonce = message.message, !nonce.isEmpty {
                    // 回显对端 nonce：客人只有收到回显才认为上行真的通了。
                    send(ControlMessage(op: ControlOp.pong, message: nonce))
                }
                status.version = message.tools ?? status.version
                status.gpu = message.gpu ?? status.gpu
                status.share = message.share ?? status.share
                status.staged = message.staged ?? status.staged
                publish(connected: true)
            case ControlOp.pong:
                break
            default:
                break
            }
        }
    }

    private func publish(connected: Bool) {
        lock.lock()
        status.connected = connected
        if !connected {
            status.gpu = false
            status.share = false
            status.staged = false
        }
        let snapshot = status
        lock.unlock()
        onStatus?(snapshot)
    }

    private static func frame(_ message: ControlMessage) -> Data {
        let payload = (try? JSONEncoder().encode(message)) ?? Data()
        var data = Data(capacity: payload.count + 4)
        var length = UInt32(payload.count).littleEndian
        withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
        data.append(payload)
        return data
    }
}
