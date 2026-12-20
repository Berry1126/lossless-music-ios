import Foundation
import Network

final class LocalStreamingProxy: NSObject {
    static let shared = LocalStreamingProxy()

    private let queue = DispatchQueue(label: "com.dlmusic.lossless.streamproxy", qos: .userInitiated)
    private let lock = NSLock()
    private var listener: NWListener?
    private var port: UInt16 = 0
    private var sessions: [String: ProxyStreamSession] = [:]
    private var taskToSession: [Int: ProxyStreamSession] = [:]
    private var passthroughTasks: [Int: RangePassthroughBridge] = [:]
    private var urlSession: URLSession!
    private var listenerReadyWaiters: [(id: UUID, cb: (UInt16?) -> Void)] = []

    private override init() {
        super.init()
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        config.httpMaximumConnectionsPerHost = 6
        self.urlSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func startSession(
        remoteURL: URL,
        headers: [String: String],
        trackKey: String,
        quality: String,
        ext: String,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void,
        onCached: @escaping @Sendable (URL) -> Void
    ) async -> (sessionId: String, localURL: URL)? {
        guard let boundPort = await ensureListenerReady(), boundPort > 0 else {
            return nil
        }

        let sessionId = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let safeExt = ext.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).lowercased()
        let finalExt = safeExt.isEmpty ? "flac" : safeExt
        let finalCacheURL = AudioStreamCache.cacheDestinationURL(trackKey: trackKey, quality: quality, ext: finalExt)

        let session = ProxyStreamSession(
            id: sessionId,
            remoteURL: remoteURL,
            remoteHeaders: headers,
            trackKey: trackKey,
            quality: quality,
            ext: finalExt,
            finalCacheURL: finalCacheURL,
            onProgress: onProgress,
            onCached: onCached
        )

        var req = URLRequest(url: remoteURL)
        req.timeoutInterval = 30
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let dataTask = urlSession.dataTask(with: req)
        session.attachTask(dataTask)

        lock.lock()
        sessions[sessionId] = session
        taskToSession[dataTask.taskIdentifier] = session
        lock.unlock()

        dataTask.resume()

        guard let localURL = URL(string: "http://127.0.0.1:\(boundPort)/stream/\(sessionId).\(finalExt)") else {
            cancelSession(id: sessionId)
            return nil
        }
        return (sessionId, localURL)
    }

    func cancelSession(id: String) {
        lock.lock()
        let session = sessions.removeValue(forKey: id)
        if let taskId = session?.taskIdentifier {
            taskToSession.removeValue(forKey: taskId)
        }
        let matchingBridges = passthroughTasks.filter { $0.value.sessionId == id }
        for (taskId, _) in matchingBridges {
            passthroughTasks.removeValue(forKey: taskId)
        }
        lock.unlock()
        session?.cancel()
        matchingBridges.values.forEach { $0.cancel() }
    }

    private static func isListenerReady(_ listener: NWListener?) -> Bool {
        guard let listener = listener else { return false }
        switch listener.state {
        case .ready:
            return true
        default:
            return false
        }
    }

    private func ensureListenerReady() async -> UInt16? {
        lock.lock()
        if port > 0, Self.isListenerReady(listener) {
            let p = port
            lock.unlock()
            return p
        }
        lock.unlock()

        return await withCheckedContinuation { continuation in
            let resumed = ProxyBoolBox()
            let waiterId = UUID()
            let finish: (UInt16?) -> Void = { value in
                if resumed.markDone() {
                    continuation.resume(returning: value)
                }
            }

            var listenerToStart: NWListener?
            var immediateWaitersToFail: [(id: UUID, cb: (UInt16?) -> Void)]?
            var immediatePort: UInt16?

            lock.lock()
            if port > 0, Self.isListenerReady(listener) {
                immediatePort = port
            } else {
                listenerReadyWaiters.append((id: waiterId, cb: finish))

                if listener == nil {
                    do {
                        let params = NWParameters.tcp
                        params.allowLocalEndpointReuse = true
                        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host("127.0.0.1"), port: .any)
                        let newListener = try NWListener(using: params)
                        newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                            guard let self = self, let target = newListener else { return }
                            self.handleListenerState(state, listener: target)
                        }
                        newListener.newConnectionHandler = { [weak self] conn in
                            self?.handleNewConnection(conn)
                        }
                        self.listener = newListener
                        listenerToStart = newListener
                    } catch {
                        immediateWaitersToFail = listenerReadyWaiters
                        listenerReadyWaiters.removeAll()
                        listener = nil
                        port = 0
                    }
                }
            }
            lock.unlock()

            if let p = immediatePort {
                finish(p)
                return
            }
            if let waiters = immediateWaitersToFail {
                waiters.forEach { $0.cb(nil) }
                return
            }
            if let listenerToStart = listenerToStart {
                listenerToStart.start(queue: queue)
            }

            queue.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self = self else {
                    finish(nil)
                    return
                }
                var listenerToCancel: NWListener?
                self.lock.lock()
                let currentPort = (self.port > 0 && Self.isListenerReady(self.listener)) ? self.port : nil
                self.listenerReadyWaiters.removeAll { $0.id == waiterId }
                if currentPort == nil && self.listenerReadyWaiters.isEmpty {
                    listenerToCancel = self.listener
                    self.listener = nil
                    self.port = 0
                }
                self.lock.unlock()
                listenerToCancel?.cancel()
                finish(currentPort)
            }
        }
    }

    private func handleListenerState(_ state: NWListener.State, listener targetListener: NWListener) {
        switch state {
        case .ready:
            lock.lock()
            guard listener === targetListener else {
                lock.unlock()
                return
            }
            let p = targetListener.port?.rawValue ?? 0
            port = p
            let waiters = listenerReadyWaiters
            listenerReadyWaiters.removeAll()
            lock.unlock()
            let resolved: UInt16? = p > 0 ? p : nil
            waiters.forEach { $0.cb(resolved) }
        case .failed, .cancelled:
            lock.lock()
            guard listener === targetListener else {
                lock.unlock()
                return
            }
            listener = nil
            port = 0
            let waiters = listenerReadyWaiters
            listenerReadyWaiters.removeAll()
            lock.unlock()
            waiters.forEach { $0.cb(nil) }
        default:
            break
        }
    }

    private static func isConnectionClosed(_ conn: NWConnection) -> Bool {
        switch conn.state {
        case .cancelled, .failed:
            return true
        default:
            return false
        }
    }

    private func handleNewConnection(_ conn: NWConnection) {
        conn.stateUpdateHandler = { state in
            switch state {
            case .failed:
                conn.cancel()
            case .cancelled:
                break
            default:
                break
            }
        }
        conn.start(queue: queue)
        receiveHTTPRequest(on: conn, buffer: Data())
    }

    private func receiveHTTPRequest(on conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self = self else {
                conn.cancel()
                return
            }
            if error != nil {
                conn.cancel()
                return
            }
            var accumulated = buffer
            if let data = data {
                accumulated.append(data)
            }
            if let range = accumulated.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = accumulated.subdata(in: 0..<range.upperBound)
                self.processHTTPRequest(headerData: headerData, on: conn)
                return
            }
            if isComplete || accumulated.count > 65536 {
                conn.cancel()
                return
            }
            self.receiveHTTPRequest(on: conn, buffer: accumulated)
        }
    }

    private func processHTTPRequest(headerData: Data, on conn: NWConnection) {
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            sendSimpleStatus("400 Bad Request", on: conn)
            return
        }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendSimpleStatus("400 Bad Request", on: conn)
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendSimpleStatus("400 Bad Request", on: conn)
            return
        }
        let method = String(parts[0]).uppercased()
        let rawPath = String(parts[1]).split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""

        // Expect /stream/<sessionId>.<ext>
        let fileComponent = rawPath.split(separator: "/").last.map(String.init) ?? ""
        let sessionId = fileComponent.split(separator: ".").first.map(String.init) ?? ""

        lock.lock()
        let session = sessions[sessionId]
        lock.unlock()

        guard let session = session else {
            sendSimpleStatus("404 Not Found", on: conn)
            return
        }

        var rangeHeader: String?
        var clientRequestsClose = false
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if name == "range" {
                    rangeHeader = value
                } else if name == "connection", value.lowercased().contains("close") {
                    clientRequestsClose = true
                }
            }
        }

        waitForHeaders(session: session) { [weak self] snap in
            guard let self = self else {
                conn.cancel()
                return
            }
            if Self.isConnectionClosed(conn) {
                return
            }
            if snap.isCancelled || snap.failedError != nil {
                self.sendSimpleStatus("502 Bad Gateway", on: conn)
                return
            }

            let parsedRange = Self.parseByteRange(rangeHeader, totalLength: snap.totalLength)
            if let pr = parsedRange, snap.totalLength > 0 && pr.start >= snap.totalLength {
                self.sendSimpleStatus("416 Range Not Satisfiable", extraHeaders: ["Content-Range: bytes */\(snap.totalLength)"], on: conn)
                return
            }

            if !snap.isCompleted, snap.totalLength > 0, let pr = parsedRange,
               pr.start > snap.downloadedLength + 2 * 1024 * 1024 {
                self.serveRemoteRangePassthrough(session: session, snap: snap, method: method, range: pr, on: conn)
                return
            }

            let keepAlive = !clientRequestsClose && snap.totalLength > 0
            self.serveProgressiveFromDisk(session: session, snap: snap, method: method, range: parsedRange, keepAlive: keepAlive, on: conn)
        }
    }

    private func waitForHeaders(session: ProxyStreamSession, completion: @escaping (ProxySessionSnapshot) -> Void) {
        let snap = session.snapshot()
        if snap.headersReceived || snap.isCompleted || snap.isCancelled || snap.failedError != nil {
            completion(snap)
            return
        }
        session.addHeaderWaiter { [weak self, weak session] in
            guard let self = self, let session = session else { return }
            self.queue.async {
                self.waitForHeaders(session: session, completion: completion)
            }
        }
    }

    private func serveRemoteRangePassthrough(
        session: ProxyStreamSession,
        snap: ProxySessionSnapshot,
        method: String,
        range: (start: Int64, end: Int64),
        on conn: NWConnection
    ) {
        let endByte = min(range.end, snap.totalLength - 1)
        guard endByte >= range.start else {
            sendSimpleStatus("416 Range Not Satisfiable", extraHeaders: ["Content-Range: bytes */\(snap.totalLength)"], on: conn)
            return
        }

        if method == "HEAD" {
            let contentLen = max(0, endByte - range.start + 1)
            var respHeaders = "HTTP/1.1 206 Partial Content\r\n"
            respHeaders += "Content-Type: \(snap.contentType)\r\n"
            respHeaders += "Accept-Ranges: bytes\r\n"
            respHeaders += "Content-Length: \(contentLen)\r\n"
            respHeaders += "Content-Range: bytes \(range.start)-\(endByte)/\(snap.totalLength)\r\n"
            respHeaders += "Connection: close\r\n\r\n"
            conn.send(content: Data(respHeaders.utf8), isComplete: true, completion: .contentProcessed { _ in
                conn.cancel()
            })
            return
        }

        var req = URLRequest(url: session.remoteURL)
        req.timeoutInterval = 25
        for (k, v) in session.remoteHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.setValue("bytes=\(range.start)-\(endByte)", forHTTPHeaderField: "Range")

        let dataTask = urlSession.dataTask(with: req)
        let bridge = RangePassthroughBridge(
            sessionId: session.id,
            conn: conn,
            task: dataTask,
            requestedStart: range.start,
            requestedEnd: endByte,
            knownTotalLength: snap.totalLength,
            fallbackContentType: snap.contentType,
            proxyQueue: queue
        )

        lock.lock()
        guard sessions[session.id] != nil else {
            lock.unlock()
            conn.cancel()
            return
        }
        passthroughTasks[dataTask.taskIdentifier] = bridge
        lock.unlock()

        conn.stateUpdateHandler = { [weak self, weak bridge] state in
            switch state {
            case .cancelled, .failed:
                if let taskId = bridge?.task.taskIdentifier {
                    self?.lock.lock()
                    self?.passthroughTasks.removeValue(forKey: taskId)
                    self?.lock.unlock()
                }
                bridge?.cancel()
            default:
                break
            }
        }

        if Self.isConnectionClosed(conn) {
            lock.lock()
            passthroughTasks.removeValue(forKey: dataTask.taskIdentifier)
            lock.unlock()
            bridge.cancel()
            return
        }

        dataTask.resume()
    }

    private func serveProgressiveFromDisk(
        session: ProxyStreamSession,
        snap: ProxySessionSnapshot,
        method: String,
        range: (start: Int64, end: Int64)?,
        keepAlive: Bool,
        on conn: NWConnection
    ) {
        let connectionHeader = keepAlive ? "keep-alive" : "close"
        var headerText: String
        let startOffset: Int64
        let endOffsetInclusive: Int64

        if let pr = range, snap.totalLength > 0 {
            startOffset = pr.start
            endOffsetInclusive = min(pr.end, snap.totalLength - 1)
            guard endOffsetInclusive >= startOffset else {
                sendSimpleStatus("416 Range Not Satisfiable", extraHeaders: ["Content-Range: bytes */\(snap.totalLength)"], on: conn)
                return
            }
            let len = endOffsetInclusive - startOffset + 1
            headerText = "HTTP/1.1 206 Partial Content\r\n"
            headerText += "Content-Type: \(snap.contentType)\r\n"
            headerText += "Accept-Ranges: bytes\r\n"
            headerText += "Content-Length: \(len)\r\n"
            headerText += "Content-Range: bytes \(startOffset)-\(endOffsetInclusive)/\(snap.totalLength)\r\n"
            headerText += "Connection: \(connectionHeader)\r\n\r\n"
        } else if snap.totalLength > 0 {
            startOffset = 0
            endOffsetInclusive = snap.totalLength - 1
            headerText = "HTTP/1.1 200 OK\r\n"
            headerText += "Content-Type: \(snap.contentType)\r\n"
            headerText += "Accept-Ranges: bytes\r\n"
            headerText += "Content-Length: \(snap.totalLength)\r\n"
            headerText += "Connection: \(connectionHeader)\r\n\r\n"
        } else {
            startOffset = 0
            endOffsetInclusive = Int64.max - 1
            headerText = "HTTP/1.1 200 OK\r\n"
            headerText += "Content-Type: \(snap.contentType)\r\n"
            headerText += "Accept-Ranges: bytes\r\n"
            headerText += "Connection: close\r\n\r\n"
        }

        if method == "HEAD" {
            if keepAlive {
                conn.send(content: Data(headerText.utf8), completion: .contentProcessed { [weak self] error in
                    guard let self = self, error == nil else {
                        conn.cancel()
                        return
                    }
                    self.receiveHTTPRequest(on: conn, buffer: Data())
                })
            } else {
                conn.send(content: Data(headerText.utf8), isComplete: true, completion: .contentProcessed { _ in
                    conn.cancel()
                })
            }
            return
        }

        let readerState = ConnectionReaderState(cursor: startOffset, endOffsetInclusive: endOffsetInclusive, keepAlive: keepAlive)
        conn.stateUpdateHandler = { state in
            switch state {
            case .cancelled, .failed:
                readerState.close()
            default:
                break
            }
        }
        if Self.isConnectionClosed(conn) {
            readerState.close()
            return
        }
        conn.send(content: Data(headerText.utf8), completion: .contentProcessed { [weak self] error in
            guard let self = self, error == nil else {
                readerState.close()
                conn.cancel()
                return
            }
            self.pumpNextChunk(session: session, state: readerState, on: conn)
        })
    }

    private func pumpNextChunk(session: ProxyStreamSession, state: ConnectionReaderState, on conn: NWConnection) {
        if Self.isConnectionClosed(conn) {
            state.close()
            return
        }

        let snap = session.snapshot()
        if snap.isCancelled || snap.failedError != nil {
            state.close()
            conn.cancel()
            return
        }

        let targetLimit: Int64
        if snap.totalLength > 0 {
            targetLimit = min(state.endOffsetInclusive + 1, snap.totalLength)
        } else if snap.isCompleted {
            targetLimit = min(state.endOffsetInclusive + 1, snap.downloadedLength)
        } else {
            targetLimit = state.endOffsetInclusive + 1
        }

        if state.cursor >= targetLimit {
            state.close()
            if state.keepAlive && !Self.isConnectionClosed(conn) {
                conn.stateUpdateHandler = { state in
                    switch state {
                    case .failed:
                        conn.cancel()
                    default:
                        break
                    }
                }
                receiveHTTPRequest(on: conn, buffer: Data())
            } else {
                conn.send(content: nil, isComplete: true, completion: .contentProcessed { _ in
                    conn.cancel()
                })
            }
            return
        }

        let availableEnd = snap.isCompleted ? targetLimit : min(targetLimit, snap.downloadedLength)
        if state.cursor < availableEnd {
            let chunkLen = Int(min(262144, availableEnd - state.cursor))
            let memData = session.readFromHeadBuffer(offset: state.cursor, length: chunkLen)
            let chunkData = memData ?? state.readChunk(from: snap.activeFileURL, fallbackURL: session.finalCacheURL, offset: state.cursor, length: chunkLen)
            if let data = chunkData, !data.isEmpty {
                state.cursor += Int64(data.count)
                conn.send(content: data, completion: .contentProcessed { [weak self] error in
                    guard let self = self, error == nil else {
                        state.close()
                        conn.cancel()
                        return
                    }
                    self.pumpNextChunk(session: session, state: state, on: conn)
                })
                return
            }
        }

        if snap.isCompleted {
            state.close()
            if state.keepAlive && !Self.isConnectionClosed(conn) {
                conn.stateUpdateHandler = { state in
                    switch state {
                    case .failed:
                        conn.cancel()
                    default:
                        break
                    }
                }
                receiveHTTPRequest(on: conn, buffer: Data())
            } else {
                conn.send(content: nil, isComplete: true, completion: .contentProcessed { _ in
                    conn.cancel()
                })
            }
            return
        }

        session.addProgressWaiter(knownBytes: snap.downloadedLength) { [weak self, weak session] in
            guard let self = self, let session = session else {
                state.close()
                conn.cancel()
                return
            }
            self.queue.async {
                self.pumpNextChunk(session: session, state: state, on: conn)
            }
        }
    }

    private func sendSimpleStatus(_ status: String, extraHeaders: [String] = [], on conn: NWConnection) {
        var text = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n"
        for h in extraHeaders {
            text += "\(h)\r\n"
        }
        text += "\r\n"
        conn.send(content: Data(text.utf8), isComplete: true, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    private static func parseByteRange(_ header: String?, totalLength: Int64) -> (start: Int64, end: Int64)? {
        guard let raw = header?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.lowercased().hasPrefix("bytes=") else {
            return nil
        }
        let spec = String(raw.dropFirst(6)).split(separator: ",", maxSplits: 1).first.map(String.init) ?? ""
        let bounds = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard bounds.count == 2 else { return nil }

        let startStr = bounds[0].trimmingCharacters(in: .whitespaces)
        let endStr = bounds[1].trimmingCharacters(in: .whitespaces)

        if startStr.isEmpty {
            guard totalLength > 0, let suffix = Int64(endStr), suffix > 0 else { return nil }
            let start = max(0, totalLength - suffix)
            return (start, totalLength - 1)
        }
        guard let start = Int64(startStr), start >= 0 else { return nil }
        if endStr.isEmpty {
            let end = totalLength > 0 ? (totalLength - 1) : (Int64.max - 1)
            return (start, end)
        }
        guard let end = Int64(endStr), end >= start else { return nil }
        return (start, end)
    }
}

extension LocalStreamingProxy: URLSessionDataDelegate {
    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        lock.lock()
        let passthrough = passthroughTasks[dataTask.taskIdentifier]
        let proxySession = passthrough == nil ? taskToSession[dataTask.taskIdentifier] : nil
        lock.unlock()

        if let bridge = passthrough {
            guard let http = response as? HTTPURLResponse else {
                lock.lock()
                passthroughTasks.removeValue(forKey: dataTask.taskIdentifier)
                lock.unlock()
                bridge.failAndSend502(proxy: self)
                completionHandler(.cancel)
                return
            }
            let accepted = bridge.handleResponse(http, proxy: self)
            if !accepted {
                lock.lock()
                passthroughTasks.removeValue(forKey: dataTask.taskIdentifier)
                lock.unlock()
                completionHandler(.cancel)
                return
            }
            completionHandler(.allow)
            return
        }

        guard let proxySession = proxySession else {
            completionHandler(.cancel)
            return
        }

        if let http = response as? HTTPURLResponse {
            if !(200...299).contains(http.statusCode) {
                proxySession.fail(with: URLError(.badServerResponse))
                completionHandler(.cancel)
                return
            }
            if http.statusCode == 206 {
                let cr = http.value(forHTTPHeaderField: "Content-Range") ?? ""
                let normalized = cr.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !normalized.hasPrefix("bytes 0-") {
                    proxySession.fail(with: URLError(.badServerResponse))
                    completionHandler(.cancel)
                    return
                }
            }
            var totalLen = http.expectedContentLength
            if totalLen <= 0, let cr = http.value(forHTTPHeaderField: "Content-Range"),
               let slash = cr.lastIndex(of: "/"),
               let parsedTotal = Int64(cr[cr.index(after: slash)...].trimmingCharacters(in: .whitespaces)),
               parsedTotal > 0 {
                totalLen = parsedTotal
            }
            let ct = http.value(forHTTPHeaderField: "Content-Type")
            proxySession.markHeadersReceived(totalLength: totalLen, contentType: ct)
        } else {
            proxySession.markHeadersReceived(totalLength: response.expectedContentLength, contentType: response.mimeType)
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        let passthrough = passthroughTasks[dataTask.taskIdentifier]
        let proxySession = passthrough == nil ? taskToSession[dataTask.taskIdentifier] : nil
        lock.unlock()

        if let bridge = passthrough {
            bridge.forwardData(data)
            return
        }
        proxySession?.appendData(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let passthrough = passthroughTasks.removeValue(forKey: task.taskIdentifier)
        let proxySession = passthrough == nil ? taskToSession.removeValue(forKey: task.taskIdentifier) : nil
        lock.unlock()

        if let bridge = passthrough {
            bridge.complete(error: error, proxy: self)
            return
        }
        proxySession?.complete(error: error)
    }
}

private final class RangePassthroughBridge {
    let sessionId: String
    let conn: NWConnection
    let task: URLSessionDataTask
    let requestedStart: Int64
    let requestedEnd: Int64
    let knownTotalLength: Int64
    let fallbackContentType: String
    let proxyQueue: DispatchQueue

    private let lock = NSLock()
    private var headersSent = false
    private var isClosed = false
    private var isCancelled = false
    private var remainingExpectedBytes: Int64 = Int64.max
    private var inFlightBytes: Int = 0
    private var isSuspended = false

    init(
        sessionId: String,
        conn: NWConnection,
        task: URLSessionDataTask,
        requestedStart: Int64,
        requestedEnd: Int64,
        knownTotalLength: Int64,
        fallbackContentType: String,
        proxyQueue: DispatchQueue
    ) {
        self.sessionId = sessionId
        self.conn = conn
        self.task = task
        self.requestedStart = requestedStart
        self.requestedEnd = requestedEnd
        self.knownTotalLength = knownTotalLength
        self.fallbackContentType = fallbackContentType
        self.proxyQueue = proxyQueue
    }

    func handleResponse(_ http: HTTPURLResponse, proxy: LocalStreamingProxy) -> Bool {
        let ctRaw = http.value(forHTTPHeaderField: "Content-Type")?
            .split(separator: ";").first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let contentType = (ctRaw?.isEmpty == false && ctRaw?.lowercased() != "application/octet-stream")
            ? ctRaw!
            : fallbackContentType

        var headerString: String?
        var expectedToSend: Int64 = Int64.max

        if http.statusCode == 206 {
            guard let cr = http.value(forHTTPHeaderField: "Content-Range"),
                  let parsed = Self.parseContentRange(cr),
                  parsed.start == requestedStart,
                  parsed.end >= parsed.start else {
                failAndSend502(proxy: proxy)
                return false
            }
            let clampedEnd = min(parsed.end, requestedEnd)
            let contentLen = clampedEnd - requestedStart + 1
            let totalStr = parsed.total > 0 ? "\(parsed.total)" : (knownTotalLength > 0 ? "\(knownTotalLength)" : "*")
            expectedToSend = contentLen
            var h = "HTTP/1.1 206 Partial Content\r\n"
            h += "Content-Type: \(contentType)\r\n"
            h += "Accept-Ranges: bytes\r\n"
            h += "Content-Length: \(contentLen)\r\n"
            h += "Content-Range: bytes \(requestedStart)-\(clampedEnd)/\(totalStr)\r\n"
            h += "Connection: close\r\n\r\n"
            headerString = h
        } else if http.statusCode == 200 && requestedStart == 0 {
            let upstreamLen = http.expectedContentLength
            if upstreamLen > 0 {
                let clampedEnd = min(requestedEnd, upstreamLen - 1)
                let contentLen = max(0, clampedEnd + 1)
                let totalLen = knownTotalLength > 0 ? knownTotalLength : upstreamLen
                expectedToSend = contentLen
                var h = "HTTP/1.1 206 Partial Content\r\n"
                h += "Content-Type: \(contentType)\r\n"
                h += "Accept-Ranges: bytes\r\n"
                h += "Content-Length: \(contentLen)\r\n"
                h += "Content-Range: bytes 0-\(clampedEnd)/\(totalLen)\r\n"
                h += "Connection: close\r\n\r\n"
                headerString = h
            } else {
                expectedToSend = Int64.max
                var h = "HTTP/1.1 200 OK\r\n"
                h += "Content-Type: \(contentType)\r\n"
                h += "Accept-Ranges: bytes\r\n"
                h += "Connection: close\r\n\r\n"
                headerString = h
            }
        } else {
            failAndSend502(proxy: proxy)
            return false
        }

        lock.lock()
        guard !isClosed, let finalHeader = headerString else {
            lock.unlock()
            return false
        }
        headersSent = true
        remainingExpectedBytes = expectedToSend
        lock.unlock()

        proxyQueue.async { [weak self] in
            guard let self = self else { return }
            self.conn.send(content: Data(finalHeader.utf8), completion: .contentProcessed { [weak self] error in
                if error != nil {
                    self?.cancel()
                }
            })
        }
        return true
    }

    func forwardData(_ data: Data) {
        guard !data.isEmpty else { return }

        var sliceToSend: Data?
        var shouldSuspend = false
        var hitLimit = false

        lock.lock()
        guard !isClosed && headersSent && remainingExpectedBytes > 0 else {
            lock.unlock()
            return
        }
        let allowed = Int(min(Int64(data.count), remainingExpectedBytes))
        if allowed > 0 {
            sliceToSend = allowed == data.count ? data : data.subdata(in: 0..<allowed)
            remainingExpectedBytes -= Int64(allowed)
            inFlightBytes += allowed
            if remainingExpectedBytes == 0 {
                hitLimit = true
            } else if inFlightBytes > 1_048_576 && !isSuspended {
                isSuspended = true
                shouldSuspend = true
            }
        }
        lock.unlock()

        if shouldSuspend {
            task.suspend()
        }

        guard let chunk = sliceToSend else { return }
        let chunkLen = chunk.count

        proxyQueue.async { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            let cancelled = self.isCancelled
            self.lock.unlock()
            guard !cancelled else { return }
            self.conn.send(content: chunk, completion: .contentProcessed { [weak self] error in
                guard let self = self else { return }
                if error != nil {
                    self.cancel()
                    return
                }
                var shouldResume = false
                self.lock.lock()
                self.inFlightBytes = max(0, self.inFlightBytes - chunkLen)
                if !self.isClosed && self.isSuspended && self.inFlightBytes < 524_288 {
                    self.isSuspended = false
                    shouldResume = true
                }
                self.lock.unlock()
                if shouldResume {
                    self.task.resume()
                }
            })
        }

        if hitLimit {
            task.cancel()
        }
    }

    func complete(error: Error?, proxy: LocalStreamingProxy) {
        lock.lock()
        if isClosed {
            lock.unlock()
            return
        }
        let sentHeaders = headersSent
        let finishedExpected = remainingExpectedBytes == 0
        isClosed = true
        lock.unlock()

        if !sentHeaders {
            send502AndClose(sentHeaders: false)
            return
        }

        let cleanSuccess = (error == nil) || finishedExpected
        let conn = self.conn
        if cleanSuccess {
            proxyQueue.async {
                conn.send(content: nil, isComplete: true, completion: .contentProcessed { _ in
                    conn.cancel()
                })
            }
        } else {
            proxyQueue.async {
                conn.cancel()
            }
        }
    }

    func failAndSend502(proxy: LocalStreamingProxy) {
        lock.lock()
        if isClosed {
            lock.unlock()
            return
        }
        let sentHeaders = headersSent
        isClosed = true
        isCancelled = true
        lock.unlock()

        send502AndClose(sentHeaders: sentHeaders)
    }

    private func send502AndClose(sentHeaders: Bool) {
        task.cancel()
        let conn = self.conn
        proxyQueue.async {
            if sentHeaders {
                conn.cancel()
            } else {
                let text = "HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                conn.send(content: Data(text.utf8), isComplete: true, completion: .contentProcessed { _ in
                    conn.cancel()
                })
            }
        }
    }

    func cancel() {
        lock.lock()
        if isClosed {
            lock.unlock()
            return
        }
        isClosed = true
        isCancelled = true
        lock.unlock()

        task.cancel()
        let conn = self.conn
        proxyQueue.async {
            conn.cancel()
        }
    }

    private static func parseContentRange(_ header: String) -> (start: Int64, end: Int64, total: Int64)? {
        let trimmed = header.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("bytes ") else { return nil }
        let body = String(trimmed.dropFirst(6))
        let parts = body.split(separator: "/", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let rangePart = parts[0].split(separator: "-", maxSplits: 1)
        guard rangePart.count == 2,
              let start = Int64(rangePart[0].trimmingCharacters(in: .whitespaces)),
              let end = Int64(rangePart[1].trimmingCharacters(in: .whitespaces)) else {
            return nil
        }
        let totalStr = parts[1].trimmingCharacters(in: .whitespaces)
        let total = totalStr == "*" ? -1 : (Int64(totalStr) ?? -1)
        return (start, end, total)
    }
}

private struct ProxySessionSnapshot {
    let totalLength: Int64
    let downloadedLength: Int64
    let contentType: String
    let headersReceived: Bool
    let isCompleted: Bool
    let isCancelled: Bool
    let failedError: Error?
    let activeFileURL: URL
}

private final class ProxyStreamSession {
    let id: String
    let remoteURL: URL
    let remoteHeaders: [String: String]
    let trackKey: String
    let quality: String
    let ext: String
    let finalCacheURL: URL?

    private let lock = NSLock()
    private let partURL: URL
    private var activeFileURL: URL
    private var writeHandle: FileHandle?
    private var dataTask: URLSessionDataTask?
    private static let headBufferLimit = 2 * 1024 * 1024
    private var headBuffer = Data()

    private var totalLength: Int64 = -1
    private var downloadedLength: Int64 = 0
    private var contentType: String
    private var headersReceived: Bool = false
    private var isCompleted: Bool = false
    private var isCancelled: Bool = false
    private var failedError: Error?
    private var lastProgressReport: TimeInterval = 0
    private var waiters: [() -> Void] = []

    private let onProgress: @Sendable (Int64, Int64) -> Void
    private let onCached: @Sendable (URL) -> Void

    var taskIdentifier: Int? {
        lock.lock()
        defer { lock.unlock() }
        return dataTask?.taskIdentifier
    }

    init(
        id: String,
        remoteURL: URL,
        remoteHeaders: [String: String],
        trackKey: String,
        quality: String,
        ext: String,
        finalCacheURL: URL?,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void,
        onCached: @escaping @Sendable (URL) -> Void
    ) {
        self.id = id
        self.remoteURL = remoteURL
        self.remoteHeaders = remoteHeaders
        self.trackKey = trackKey
        self.quality = quality
        self.ext = ext
        self.finalCacheURL = finalCacheURL
        self.onProgress = onProgress
        self.onCached = onCached
        self.contentType = Self.mimeType(for: ext)

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("proxy_\(id).\(ext).part")
        self.partURL = tmp
        self.activeFileURL = tmp
        try? FileManager.default.removeItem(at: tmp)
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        self.writeHandle = try? FileHandle(forWritingTo: tmp)
    }

    deinit {
        try? writeHandle?.close()
    }

    func attachTask(_ task: URLSessionDataTask) {
        lock.lock()
        self.dataTask = task
        lock.unlock()
    }

    func snapshot() -> ProxySessionSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return ProxySessionSnapshot(
            totalLength: totalLength,
            downloadedLength: downloadedLength,
            contentType: contentType,
            headersReceived: headersReceived,
            isCompleted: isCompleted,
            isCancelled: isCancelled,
            failedError: failedError,
            activeFileURL: activeFileURL
        )
    }

    func addHeaderWaiter(_ cb: @escaping () -> Void) {
        lock.lock()
        let immediate = headersReceived || isCompleted || isCancelled || failedError != nil
        if !immediate {
            waiters.append(cb)
        }
        lock.unlock()
        if immediate {
            cb()
        }
    }

    func addProgressWaiter(knownBytes: Int64, _ cb: @escaping () -> Void) {
        lock.lock()
        let immediate = downloadedLength > knownBytes || isCompleted || isCancelled || failedError != nil
        if !immediate {
            waiters.append(cb)
        }
        lock.unlock()
        if immediate {
            cb()
        }
    }

    func markHeadersReceived(totalLength: Int64, contentType: String?) {
        lock.lock()
        guard !isCancelled && !isCompleted && failedError == nil else {
            lock.unlock()
            return
        }
        self.totalLength = totalLength
        if let ct = contentType?.split(separator: ";").first?.trimmingCharacters(in: .whitespacesAndNewlines),
           !ct.isEmpty,
           ct.lowercased() != "application/octet-stream" {
            self.contentType = ct
        }
        self.headersReceived = true
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        pending.forEach { $0() }
    }

    func readFromHeadBuffer(offset: Int64, length: Int) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard offset >= 0, offset < Int64(headBuffer.count), length > 0 else {
            return nil
        }
        let start = Int(offset)
        let end = min(headBuffer.count, start + length)
        return headBuffer.subdata(in: start..<end)
    }

    func appendData(_ data: Data) {
        guard !data.isEmpty else { return }
        var progressPair: (Int64, Int64)?
        var taskToCancel: URLSessionDataTask?
        var writeFailed = false
        lock.lock()
        guard !isCancelled && failedError == nil else {
            lock.unlock()
            return
        }
        if let handle = writeHandle {
            do {
                try handle.write(contentsOf: data)
            } catch {
                failedError = error
                headersReceived = true
                try? handle.close()
                writeHandle = nil
                taskToCancel = dataTask
                dataTask = nil
                writeFailed = true
            }
        } else {
            failedError = URLError(.cannotWriteToFile)
            headersReceived = true
            taskToCancel = dataTask
            dataTask = nil
            writeFailed = true
        }
        if !writeFailed {
            if headBuffer.count < Self.headBufferLimit {
                let remaining = Self.headBufferLimit - headBuffer.count
                if data.count <= remaining {
                    headBuffer.append(data)
                } else {
                    headBuffer.append(data.prefix(remaining))
                }
            }
            downloadedLength += Int64(data.count)
            let now = Date().timeIntervalSinceReferenceDate
            if now - lastProgressReport >= 0.25 {
                lastProgressReport = now
                progressPair = (downloadedLength, totalLength)
            }
        }
        let pending = waiters
        waiters.removeAll()
        lock.unlock()

        if let taskToCancel = taskToCancel {
            taskToCancel.cancel()
        } else if let pair = progressPair {
            onProgress(pair.0, pair.1)
        }
        pending.forEach { $0() }
    }

    func fail(with error: Error) {
        lock.lock()
        if failedError == nil && !isCompleted {
            failedError = error
        }
        headersReceived = true
        try? writeHandle?.close()
        writeHandle = nil
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        pending.forEach { $0() }
    }

    func complete(error: Error?) {
        var movedFinalURL: URL?
        var finalBytes: Int64 = 0
        var finalTotal: Int64 = 0

        lock.lock()
        try? writeHandle?.close()
        writeHandle = nil

        if isCancelled {
            let pending = waiters
            waiters.removeAll()
            lock.unlock()
            try? FileManager.default.removeItem(at: partURL)
            pending.forEach { $0() }
            return
        }

        if let error = error {
            if failedError == nil {
                failedError = error
            }
            headersReceived = true
            let pending = waiters
            waiters.removeAll()
            lock.unlock()
            try? FileManager.default.removeItem(at: partURL)
            pending.forEach { $0() }
            return
        }

        if failedError != nil {
            headersReceived = true
            let pending = waiters
            waiters.removeAll()
            lock.unlock()
            try? FileManager.default.removeItem(at: partURL)
            pending.forEach { $0() }
            return
        }

        guard downloadedLength >= 4096 && (totalLength <= 0 || downloadedLength >= totalLength) else {
            failedError = downloadedLength < 4096 ? URLError(.zeroByteResource) : URLError(.networkConnectionLost)
            headersReceived = true
            let pending = waiters
            waiters.removeAll()
            lock.unlock()
            try? FileManager.default.removeItem(at: partURL)
            pending.forEach { $0() }
            return
        }

        if totalLength <= 0 {
            totalLength = downloadedLength
        }
        finalBytes = downloadedLength
        finalTotal = totalLength

        if let dest = finalCacheURL {
            do {
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: partURL, to: dest)
                activeFileURL = dest
                movedFinalURL = dest
            } catch {
                // Keep partURL readable even if move fails
            }
        }

        isCompleted = true
        headersReceived = true
        let pending = waiters
        waiters.removeAll()
        lock.unlock()

        onProgress(finalBytes, finalTotal)
        pending.forEach { $0() }

        if let finalURL = movedFinalURL {
            let tKey = trackKey
            let qual = quality
            Task { @MainActor in
                AudioStreamCache.shared.commitCompletedCacheFile(at: finalURL, trackKey: tKey, quality: qual)
            }
            onCached(finalURL)
        }
    }

    func cancel() {
        lock.lock()
        guard !isCancelled else {
            lock.unlock()
            return
        }
        isCancelled = true
        headBuffer.removeAll(keepingCapacity: false)
        let task = dataTask
        dataTask = nil
        try? writeHandle?.close()
        writeHandle = nil
        let completedAlready = isCompleted
        let pending = waiters
        waiters.removeAll()
        lock.unlock()

        task?.cancel()
        if !completedAlready {
            try? FileManager.default.removeItem(at: partURL)
        }
        pending.forEach { $0() }
    }

    private static func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "flac": return "audio/flac"
        case "mp3": return "audio/mpeg"
        case "m4a", "aac": return "audio/mp4"
        case "ogg": return "audio/ogg"
        case "wav": return "audio/wav"
        default: return "audio/flac"
        }
    }
}

private final class ConnectionReaderState {
    var cursor: Int64
    let endOffsetInclusive: Int64
    let keepAlive: Bool
    private var handle: FileHandle?
    private var openPath: String?

    init(cursor: Int64, endOffsetInclusive: Int64, keepAlive: Bool = false) {
        self.cursor = cursor
        self.endOffsetInclusive = endOffsetInclusive
        self.keepAlive = keepAlive
    }

    deinit {
        try? handle?.close()
    }

    func readChunk(from url: URL, fallbackURL: URL?, offset: Int64, length: Int) -> Data? {
        guard offset >= 0, length > 0 else { return nil }
        if handle == nil || (openPath != url.path && openPath != fallbackURL?.path) {
            reopenHandle(primary: url, fallback: fallbackURL)
        }
        if let h = handle {
            do {
                try h.seek(toOffset: UInt64(offset))
                if let data = try h.read(upToCount: length), !data.isEmpty {
                    return data
                }
            } catch {
                // Reopen below in case partURL was moved to finalCacheURL.
            }
        }
        reopenHandle(primary: url, fallback: fallbackURL)
        guard let h2 = handle else { return nil }
        do {
            try h2.seek(toOffset: UInt64(offset))
            if let data = try h2.read(upToCount: length), !data.isEmpty {
                return data
            }
            return nil
        } catch {
            return nil
        }
    }

    private func reopenHandle(primary: URL, fallback: URL?) {
        try? handle?.close()
        handle = try? FileHandle(forReadingFrom: primary)
        if handle != nil {
            openPath = primary.path
        } else if let fb = fallback, let fh = try? FileHandle(forReadingFrom: fb) {
            handle = fh
            openPath = fb.path
        } else {
            openPath = nil
        }
    }

    func close() {
        try? handle?.close()
        handle = nil
        openPath = nil
    }
}

private final class ProxyBoolBox: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func markDone() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
