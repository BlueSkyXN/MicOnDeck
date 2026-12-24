// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Network

/// 所有状态只在主线程更新。每个连接收到应答后才继续读取，限制缓冲区占用。
@MainActor
final class LoopbackServer {
    private let listener: NWListener
    private var peers: [ObjectIdentifier: NWConnection] = [:]
    private var starting: CheckedContinuation<UInt16, Error>?
    private var stopped = false
    private(set) var attached = false
    var lost: (() -> Void)?

    init() throws {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let options = NWParameters(tls: nil, tcp: tcp)
        options.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: options)
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { cont in
            starting = cont
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self, !self.stopped else { return }
                    switch state {
                    case .ready:
                        guard let port = self.listener.port else { self.stop(); return }
                        self.starting?.resume(returning: port.rawValue)
                        self.starting = nil
                    case .failed(let error):
                        self.starting?.resume(throwing: error)
                        self.starting = nil
                        self.lost?()
                        self.stop()
                    default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in
                    guard let self, !self.stopped, !self.attached, self.peers.count < 4 else {
                        connection.cancel()
                        return
                    }
                    self.peers[ObjectIdentifier(connection)] = connection
                    connection.start(queue: .main)
                    self.read(connection, session: USBProtocol())
                }
            }
            listener.start(queue: .main)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(5))
                if self?.starting != nil { self?.stop() }
            }
        }
    }

    private func read(_ connection: NWConnection, session: USBProtocol) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) {
            [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self, !self.stopped else { return }
                guard let data, !data.isEmpty, error == nil else {
                    self.close(connection, imported: session.phase == .attached)
                    return
                }
                var next = session
                do {
                    let response = try next.feed(data)
                    if next.phase == .attached && session.phase == .hello {
                        guard !self.attached else { self.close(connection, imported: false); return }
                        self.attached = true
                    }
                    let state = next
                    if response.isEmpty && !complete {
                        self.read(connection, session: state)
                        return
                    }
                    connection.send(content: response, completion: .contentProcessed { [weak self] failure in
                        Task { @MainActor in
                            guard let self, !self.stopped else { return }
                            if failure != nil || complete || state.phase == .finished {
                                self.close(connection, imported: state.phase == .attached)
                            } else {
                                self.read(connection, session: state)
                            }
                        }
                    })
                } catch {
                    self.close(connection, imported: session.phase == .attached)
                }
            }
        }
    }

    private func close(_ connection: NWConnection, imported: Bool) {
        peers.removeValue(forKey: ObjectIdentifier(connection))
        connection.cancel()
        if imported && !stopped {
            attached = false
            lost?()
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        starting?.resume(throwing: CancellationError())
        starting = nil
        listener.cancel()
        for connection in peers.values { connection.cancel() }
        peers.removeAll()
        attached = false
    }
}
