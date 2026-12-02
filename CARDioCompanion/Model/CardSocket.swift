import Foundation
import Network

/// Somewhere a card might be reached.
struct CardEndpoint: Identifiable, Hashable {
    enum Target: Hashable {
        case service(NWEndpoint)             // found with Bonjour
        case address(host: String, port: Int)
    }

    var name: String
    var target: Target

    var id: String {
        switch target {
        case .service(let endpoint): return "service:\(endpoint)"
        case .address(let host, let port): return "address:\(host):\(port)"
        }
    }

    /// The card's own access point always puts it here.
    static let accessPoint = CardEndpoint(name: "Card's own Wi-Fi", target: .address(host: "192.168.4.1", port: 80))

    /// Parses what someone types: "192.168.1.20", "cardio-a1b2.local" or "host:8080".
    static func parse(_ text: String) -> CardEndpoint? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["ws://", "http://"] where text.lowercased().hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        if let slash = text.firstIndex(of: "/") { text = String(text[..<slash]) }
        guard !text.isEmpty, !text.contains(" ") else { return nil }

        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        switch parts.count {
        case 1:
            return CardEndpoint(name: text, target: .address(host: text, port: 80))
        case 2:
            guard !parts[0].isEmpty, let port = Int(parts[1]), (1...65535).contains(port) else { return nil }
            return CardEndpoint(name: text, target: .address(host: String(parts[0]), port: port))
        default:
            return nil
        }
    }
}

/// A WebSocket to one card, on top of Network.framework.
/// All callbacks arrive on the main queue. A socket is used once: after
/// `onClose` (or `close()`) make a new one.
final class CardSocket {
    var onOpen: (() -> Void)?
    var onText: ((Data) -> Void)?
    var onClose: ((String?) -> Void)?

    private var resolver: NWConnection?
    private var connection: NWConnection?
    private var finished = false

    func open(_ target: CardEndpoint.Target) {
        switch target {
        case .address(let host, let port):
            openWebSocket(host: host, port: port)
        case .service(let endpoint):
            resolve(endpoint)
        }
    }

    func send(_ command: CardCommand) {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "command", metadata: [metadata])
        connection?.send(content: command.json, contentContext: context, isComplete: true, completion: .idempotent)
    }

    /// Closes without calling `onClose`.
    func close() {
        finished = true
        resolver?.cancel()
        connection?.cancel()
    }

    // A WebSocket needs a URL (for the "/ws" path), and a Bonjour service
    // isn't one. So first open a plain TCP connection to the service just to
    // learn which address it resolved to, then connect to that.
    private func resolve(_ endpoint: NWEndpoint) {
        let parameters = NWParameters.tcp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4  // the card is IPv4 only
        }
        let probe = NWConnection(to: endpoint, using: parameters)
        resolver = probe
        probe.stateUpdateHandler = { [weak self] state in
            guard let self, !self.finished else { return }
            switch state {
            case .ready:
                guard case .hostPort(let host, let port)? = probe.currentPath?.remoteEndpoint else {
                    self.finish("Couldn't work out the card's address.")
                    return
                }
                probe.cancel()
                self.resolver = nil
                self.openWebSocket(host: Self.text(for: host), port: Int(port.rawValue))
            case .failed(let error), .waiting(let error):
                self.finish(error.localizedDescription)
            default:
                break
            }
        }
        probe.start(queue: .main)
    }

    private func openWebSocket(host: String, port: Int) {
        var components = URLComponents()
        components.scheme = "ws"
        components.host = host
        components.port = port
        components.path = "/ws"
        guard let url = components.url else {
            finish("\"\(host)\" isn't a valid address.")
            return
        }

        let webSocket = NWProtocolWebSocket.Options()
        webSocket.autoReplyPing = true
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(webSocket, at: 0)

        let connection = NWConnection(to: .url(url), using: parameters)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !self.finished else { return }
            switch state {
            case .ready:
                self.onOpen?()
                self.receive()
            case .failed(let error), .waiting(let error):
                self.finish(error.localizedDescription)
            default:
                break
            }
        }
        connection.start(queue: .main)
    }

    private func receive() {
        connection?.receiveMessage { [weak self] data, context, _, error in
            guard let self, !self.finished else { return }
            if let error {
                self.finish(error.localizedDescription)
                return
            }
            let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            switch metadata?.opcode {
            case .text?:
                if let data { self.onText?(data) }
            case .close?:
                self.finish(nil)
                return
            default:
                break
            }
            self.receive()
        }
    }

    private func finish(_ reason: String?) {
        guard !finished else { return }
        finished = true
        resolver?.cancel()
        connection?.cancel()
        onClose?(reason)
    }

    private static func text(for host: NWEndpoint.Host) -> String {
        switch host {
        case .name(let name, _):
            return name
        case .ipv4(let address):
            // The description can carry an interface suffix ("192.168.4.1%en0").
            return String("\(address)".prefix { $0 != "%" })
        default:
            return "\(host)"
        }
    }
}

/// Looks for cards advertising `_cardio._tcp` on the local network.
final class CardBrowser {
    var onChange: (([CardEndpoint]) -> Void)?
    private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_cardio._tcp", domain: nil), using: NWParameters())
        self.browser = browser
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let cards = results.compactMap { result -> CardEndpoint? in
                guard case .service(let serviceName, _, _, _) = result.endpoint else { return nil }
                var name = serviceName
                if case .bonjour(let txt) = result.metadata, let friendly = txt["name"], !friendly.isEmpty {
                    name = friendly
                }
                return CardEndpoint(name: name, target: .service(result.endpoint))
            }
            self?.onChange?(cards.sorted { $0.name < $1.name })
        }
        browser.stateUpdateHandler = { [weak self] state in
            // Recover from transient failures (e.g. Wi-Fi switching networks).
            if case .failed = state {
                self?.stop()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.start() }
            }
        }
        browser.start(queue: .main)
    }

    func stop() {
        browser?.cancel()
        browser = nil
    }
}
