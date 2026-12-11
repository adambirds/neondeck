import Foundation

/// A small obs-websocket v5 client: connects, identifies (with the password
/// challenge when OBS asks for one), sends requests and delivers events.
@MainActor
public final class OBSClient {
    public var onEvent: ((OBSEvent) -> Void)?
    public var onStateChange: ((OBSConnectionState) -> Void)?

    public private(set) var state: OBSConnectionState = .disconnected {
        didSet { if state != oldValue { onStateChange?(state) } }
    }

    private let subscriptions: EventSubscription
    private let session: URLSession
    private let requestTimeout: Duration
    private var task: URLSessionWebSocketTask?
    private var password = ""
    private var generation = 0
    private var pending: [String: CheckedContinuation<JSON, Error>] = [:]

    public init(
        subscriptions: EventSubscription = [.all, .inputVolumeMeters],
        requestTimeout: Duration = .seconds(10)
    ) {
        self.subscriptions = subscriptions
        self.requestTimeout = requestTimeout
        self.session = URLSession(configuration: .ephemeral)
    }

    public func connect(to endpoint: OBSEndpoint) {
        disconnect()
        guard let url = endpoint.url else {
            state = .failed("Bad OBS address")
            return
        }
        generation += 1
        let gen = generation
        password = endpoint.password
        state = .connecting
        let task = session.webSocketTask(with: url)
        task.maximumMessageSize = 16 * 1024 * 1024
        self.task = task
        task.resume()
        Task { await self.receiveLoop(task, generation: gen) }
    }

    public func disconnect() {
        generation += 1
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        failPending(OBSError.notConnected)
        state = .disconnected
    }

    /// Sends a request and returns its `responseData` (an empty object when
    /// the request returns nothing).
    @discardableResult
    public func request(_ type: String, _ data: JSON? = nil) async throws -> JSON {
        guard let task, state == .connected else { throw OBSError.notConnected }
        let id = UUID().uuidString
        let text = try OBSMessage.request(type: type, id: id, data: data).encodedString()
        let timeout = requestTimeout
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            Task {
                do {
                    try await task.send(.string(text))
                } catch {
                    self.pending.removeValue(forKey: id)?.resume(throwing: error)
                }
            }
            Task {
                try? await Task.sleep(for: timeout)
                self.pending.removeValue(forKey: id)?.resume(throwing: OBSError.timedOut(type))
            }
        }
    }

    // MARK: - Receiving

    private func receiveLoop(_ task: URLSessionWebSocketTask, generation gen: Int) async {
        while gen == generation {
            do {
                let message = try await task.receive()
                guard gen == generation else { return }
                let json: JSON
                switch message {
                case .string(let text): json = try JSON.parse(text)
                case .data(let data): json = try JSON.parse(data)
                @unknown default: continue
                }
                try await handle(json, task: task)
            } catch {
                guard gen == generation else { return }
                let code = task.closeCode.rawValue
                self.task = nil
                failPending(error)
                if code == 4009 {
                    state = .failed(OBSError.authenticationFailed.localizedDescription)
                } else if code > 1001 {
                    state = .failed(OBSError.closed(code: code).localizedDescription)
                } else {
                    state = .failed("Can't reach OBS. Is it open, with its WebSocket server on?")
                }
                return
            }
        }
    }

    private func handle(_ message: JSON, task: URLSessionWebSocketTask) async throws {
        guard let op = message["op"]?.int.flatMap(OBSOpCode.init(rawValue:)), let d = message["d"] else { return }
        switch op {
        case .hello:
            let identify = OBSMessage.identify(hello: d, password: password, subscriptions: subscriptions)
            try await task.send(.string(try identify.encodedString()))
        case .identified:
            state = .connected
        case .event:
            guard let type = d["eventType"]?.string else { return }
            onEvent?(OBSEvent(type: type, data: d["eventData"] ?? .object([:])))
        case .requestResponse:
            guard let (id, result) = OBSMessage.response(d), let continuation = pending.removeValue(forKey: id)
            else { return }
            switch result {
            case .success(let data): continuation.resume(returning: data)
            case .failure(let error): continuation.resume(throwing: error)
            }
        case .identify, .reidentify, .request:
            break
        }
    }

    private func failPending(_ error: Error) {
        let waiting = pending
        pending.removeAll()
        for continuation in waiting.values { continuation.resume(throwing: error) }
    }
}
