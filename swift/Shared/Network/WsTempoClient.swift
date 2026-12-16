import Combine
import Foundation

public enum WsConnectionStatus: String {
    case connecting = "Connecting"
    case connected = "Connected"
    case disconnected = "Disconnected"
}

public final class WsTempoClient: NSObject, ObservableObject, URLSessionWebSocketDelegate {
    @Published public private(set) var status: WsConnectionStatus = .disconnected
    @Published public private(set) var endpointURL: String
    @Published public private(set) var lastSource: String = "Default Studio Clock"
    @Published public private(set) var liveBpm: Double = 120.0
    @Published public private(set) var lastPacketText: String = "—"

    public var onControlReceived: ((ParsedWsControl) -> Void)?

    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var reconnectWorkItem: DispatchWorkItem?
    private var isStopped = true

    public init(endpointURL: String = SharedConfigStore.wsEndpointURL) {
        self.endpointURL = endpointURL
        super.init()
    }

    public func start() {
        isStopped = false
        connect()
    }

    public func stop() {
        isStopped = true
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
        DispatchQueue.main.async {
            self.status = .disconnected
        }
    }

    public func updateEndpoint(_ newURL: String) {
        let trimmed = newURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        SharedConfigStore.wsEndpointURL = trimmed
        DispatchQueue.main.async {
            self.endpointURL = trimmed
        }
        if !isStopped {
            stop()
            start()
        }
    }

    public func sendJSON(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        sendRawText(text)
    }

    public func sendRawText(_ text: String) {
        task?.send(.string(text)) { _ in }
    }

    private func connect() {
        guard !isStopped, let url = URL(string: endpointURL) else {
            DispatchQueue.main.async { self.status = .disconnected }
            return
        }

        reconnectWorkItem?.cancel()
        DispatchQueue.main.async { self.status = .connecting }

        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = true
        let sess = URLSession(configuration: config, delegate: self, delegateQueue: .main)
        self.session = sess

        let wsTask = sess.webSocketTask(with: url)
        self.task = wsTask
        wsTask.resume()
        receiveNext(on: wsTask)
    }

    private func receiveNext(on wsTask: URLSessionWebSocketTask) {
        wsTask.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                let rawText: String?
                switch message {
                case .string(let s): rawText = s
                case .data(let d): rawText = String(data: d, encoding: .utf8)
                @unknown default: rawText = nil
                }

                if let rawText {
                    let parsed = WsPayloadParser.parse(rawText)
                    if parsed.hasAnyUpdate {
                        DispatchQueue.main.async {
                            if let b = parsed.bpm { self.liveBpm = b }
                            if let src = parsed.source { self.lastSource = src }
                            self.lastPacketText = rawText
                            self.onControlReceived?(parsed)
                        }
                    }
                }
                self.receiveNext(on: wsTask)

            case .failure:
                self.scheduleReconnect()
            }
        }
    }

    private func scheduleReconnect() {
        guard !isStopped else { return }
        task = nil
        session?.invalidateAndCancel()
        session = nil
        DispatchQueue.main.async {
            self.status = .disconnected
        }
        let item = DispatchWorkItem { [weak self] in
            self?.connect()
        }
        reconnectWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: item)
    }

    // MARK: - URLSessionWebSocketDelegate
    public func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        DispatchQueue.main.async {
            self.status = .connected
        }
    }

    public func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        scheduleReconnect()
    }
}
