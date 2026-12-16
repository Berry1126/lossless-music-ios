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
    private var urlSession: URLSession!
    private var listenerReadyWaiters: [(UInt16?) -> Void] = []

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
        lock.unlock()
        session?.cancel()
    }

    private func ensureListenerReady() async -> UInt16? {
        lock.lock()
        if port > 0, listener?.state == .ready {
            let p = port
            lock.unlock()
            return p
        }
        lock.unlock()

        return await withCheckedContinuation { continuation in
            let resumed = ProxyBoolBox()
            let finish: (UInt16?) -> Void = { value in
                if resumed.markDone() {
                    continuation.resume(returning: value)
                }
            }

            lock.lock()
            if port > 0, listener?.state == .ready {
                let p = port
                lock.unlock()
                finish(p)
                return
            }

            listenerReadyWaiters.append(finish)

            if listener == nil {
                do {
                    let params = NWParameters.tcp
                    params.allowLocalEndpointReuse = true
                    params.requiredLocalEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host("127.0.0.1"), port: .any)
                    let newListener = try NWListener(using: params)
                    newListener.stateUpdateHandler = { [weak self] state in
                        self?.handleListenerState(state)
                    }
                    newListener.newConnectionHandler = { [weak self] conn in
                        self?.handleNewConnection(conn)
                    }
                    self.listener = newListener
                    newListener.start(queue: queue)
                } catch {
                    let waiters = listenerReadyWaiters
                    listenerReadyWaiters.removeAll()
                    listener = nil
                    port = 0
                    lock.unlock()
                    waiters.forEach { $0(nil) }
                    return
                }
            }
            lock.unlock()

            queue.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self = self else {
                    finish(nil)
                    return
                }
                self.lock.lock()
                let currentPort = (self.port > 0 && self.listener?.state == .ready) ? self.port : nil
                if currentPort == nil {
                    self.listenerReadyWaiters.removeAll()
                }
                self.lock.unlock()
                finish(currentPort)
            }
        }
    }

    private func handleListenerState(_ state: NWListener.State) {
        switch state {
        case .ready:
            lock.lock()
            let p = listener?.port?.rawValue ?? 0
            port = p
            let waiters = listenerReadyWaiters
            listenerReadyWaiters.removeAll()
            lock.unlock()
            let resolved: UInt16? = p > 0 ? p : nil
            waiters.forEach { $0(resolved) }
        case .failed, .cancelled:
            lock.lock()
            listener = nil
            port = 0
            let waiters = listenerReadyWaiters
            listenerReadyWaiters.removeAll()
            lock.unlock()
            waiters.forEach { $0(nil) }
        default:
            break
        }
    }

    private func handleNewConnection(_ conn: NWConnection) {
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
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                if name == "range" {
                    rangeHeader = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    break
                }
            }
        }

        waitForHeaders(session: session) { [weak self] snap in
            guard let self = self else {
                conn.cancel()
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

            self.serveProgressiveFromDisk(session: session, snap: snap, method: method, range: parsedRange, on: conn)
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
        let contentLen = max(0, endByte - range.start + 1)
        var respHeaders = "HTTP/1.1 206 Partial Content\r\n"
        respHeaders += "Content-Type: \(snap.contentType)\r\n"
        respHeaders += "Accept-Ranges: bytes\r\n"
        respHeaders += "Content-Length: \(contentLen)\r\n"
        respHeaders += "Content-Range: bytes \(range.start)-\(endByte)/\(snap.totalLength)\r\n"
        respHeaders += "Connection: close\r\n\r\n"

        if method == "HEAD" {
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

        let task = URLSession.shared.dataTask(with: req) { data, response, error in
            guard error == nil,
                  let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let body = data else {
                self.queue.async {
                    self.sendSimpleStatus("502 Bad Gateway", on: conn)
                }
                return
            }
            var adjustedHeaders = "HTTP/1.1 206 Partial Content\r\n"
            adjustedHeaders += "Content-Type: \(snap.contentType)\r\n"
            adjustedHeaders += "Accept-Ranges: bytes\r\n"
            adjustedHeaders += "Content-Length: \(body.count)\r\n"
            adjustedHeaders += "Content-Range: bytes \(range.start)-\(range.start + Int64(body.count) - 1)/\(snap.totalLength)\r\n"
            adjustedHeaders += "Connection: close\r\n\r\n"
            var payload = Data(adjustedHeaders.utf8)
            payload.append(body)
            self.queue.async {
                conn.send(content: payload, isComplete: true, completion: .contentProcessed { _ in
                    conn.cancel()
                })
            }
        }
        task.resume()
    }

    private func serveProgressiveFromDisk(
        session: ProxyStreamSession,
        snap: ProxySessionSnapshot,
        method: String,
        range: (start: Int64, end: Int64)?,
        on conn: NWConnection
    ) {
        var headerText: String
        let startOffset: Int64
        let endOffsetInclusive: Int64

        if let pr = range, snap.totalLength > 0 {
            startOffset = pr.start
            endOffsetInclusive = min(pr.end, snap.totalLength - 1)
            let len = max(0, endOffsetInclusive - startOffset + 1)
            headerText = "HTTP/1.1 206 Partial Content\r\n"
            headerText += "Content-Type: \(snap.contentType)\r\n"
            headerText += "Accept-Ranges: bytes\r\n"
            headerText += "Content-Length: \(len)\r\n"
            headerText += "Content-Range: bytes \(startOffset)-\(endOffsetInclusive)/\(snap.totalLength)\r\n"
            headerText += "Connection: close\r\n\r\n"
        } else if snap.totalLength > 0 {
            startOffset = 0
            endOffsetInclusive = snap.totalLength - 1
            headerText = "HTTP/1.1 200 OK\r\n"
            headerText += "Content-Type: \(snap.contentType)\r\n"
            headerText += "Accept-Ranges: bytes\r\n"
            headerText += "Content-Length: \(snap.totalLength)\r\n"
            headerText += "Connection: close\r\n\r\n"
        } else {
            startOffset = range?.start ?? 0
            endOffsetInclusive = Int64.max - 1
            headerText = "HTTP/1.1 200 OK\r\n"
            headerText += "Content-Type: \(snap.contentType)\r\n"
            headerText += "Accept-Ranges: bytes\r\n"
            headerText += "Connection: close\r\n\r\n"
        }

        if method == "HEAD" {
            conn.send(content: Data(headerText.utf8), isComplete: true, completion: .contentProcessed { _ in
                conn.cancel()
            })
            return
        }

        let readerState = ConnectionReaderState(cursor: startOffset, endOffsetInclusive: endOffsetInclusive)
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
        if conn.state == .cancelled {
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
            conn.send(content: nil, isComplete: true, completion: .contentProcessed { _ in
                conn.cancel()
            })
            return
        }

        let availableEnd = snap.isCompleted ? targetLimit : min(targetLimit, snap.downloadedLength)
        if state.cursor < availableEnd {
            let chunkLen = Int(min(65536, availableEnd - state.cursor))
            if let data = state.readChunk(from: snap.activeFileURL, fallbackURL: session.finalCacheURL, offset: state.cursor, length: chunkLen), !data.isEmpty {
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
            conn.send(content: nil, isComplete: true, completion: .contentProcessed { _ in
                conn.cancel()
            })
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
        let proxySession = taskToSession[dataTask.taskIdentifier]
        lock.unlock()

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
        let proxySession = taskToSession[dataTask.taskIdentifier]
        lock.unlock()
        proxySession?.appendData(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let proxySession = taskToSession.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        proxySession?.complete(error: error)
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

    func appendData(_ data: Data) {
        var progressPair: (Int64, Int64)?
        lock.lock()
        guard !isCancelled && failedError == nil else {
            lock.unlock()
            return
        }
        if let handle = writeHandle {
            try? handle.write(contentsOf: data)
        }
        downloadedLength += Int64(data.count)
        let now = Date().timeIntervalSinceReferenceDate
        if now - lastProgressReport >= 0.25 {
            lastProgressReport = now
            progressPair = (downloadedLength, totalLength)
        }
        let pending = waiters
        waiters.removeAll()
        lock.unlock()

        if let pair = progressPair {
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

        guard downloadedLength >= 4096 else {
            failedError = URLError(.zeroByteResource)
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
    private var handle: FileHandle?
    private var openPath: String?

    init(cursor: Int64, endOffsetInclusive: Int64) {
        self.cursor = cursor
        self.endOffsetInclusive = endOffsetInclusive
    }

    func readChunk(from url: URL, fallbackURL: URL?, offset: Int64, length: Int) -> Data? {
        if handle == nil || (openPath != url.path && openPath != fallbackURL?.path) {
            try? handle?.close()
            handle = try? FileHandle(forReadingFrom: url)
            if handle != nil {
                openPath = url.path
            } else if let fb = fallbackURL, let fh = try? FileHandle(forReadingFrom: fb) {
                handle = fh
                openPath = fb.path
            }
        }
        guard let h = handle else { return nil }
        do {
            try h.seek(toOffset: UInt64(offset))
            return try h.read(upToCount: length)
        } catch {
            try? handle?.close()
            handle = try? FileHandle(forReadingFrom: url)
            if handle != nil {
                openPath = url.path
            } else if let fb = fallbackURL, let fh = try? FileHandle(forReadingFrom: fb) {
                handle = fh
                openPath = fb.path
            }
            guard let h2 = handle else { return nil }
            try? h2.seek(toOffset: UInt64(offset))
            return try? h2.read(upToCount: length)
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
