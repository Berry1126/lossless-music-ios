import Foundation

@MainActor
final class ListenRoomClient: ObservableObject {
    static let shared = ListenRoomClient()

    @Published private(set) var isConnected: Bool = false
    @Published private(set) var roomState: ListenRoomStateData?
    @Published private(set) var chatMessages: [ListenRoomChatMessageDto] = []
    @Published private(set) var members: [ListenRoomMemberDto] = []
    @Published private(set) var queue: [ListenRoomTrackDto] = []
    @Published var statusMessage: String?

    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var connectionGeneration: UInt64 = 0
    private let jsonDecoder = JSONDecoder()
    private let jsonEncoder = JSONEncoder()
    private let maxChatMessages = 300
    private static let pathSegmentAllowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#;&=+%"))

    private init() {}

    func createAndJoin(name: String, collaborative: Bool = true) async {
        statusMessage = nil
        do {
            let initialTrack = AudioPlayerManager.shared.currentTrack.map { ListenRoomTrackDto(from: $0) }
            let state = try await APIClient.shared.createRoom(
                ListenRoomCreateRequest(
                    name: name.isEmpty ? L10n.t("我的听歌房", "マイルーム") : name,
                    track: initialTrack,
                    collaborative: collaborative,
                    roomId: nil,
                    maxMembers: nil
                )
            )
            applyState(state)
            await connect(roomId: state.roomId)
        } catch {
            statusMessage = L10n.t("创建房间失败: \(error.localizedDescription)", "ルームの作成に失敗しました: \(error.localizedDescription)")
        }
    }

    func connect(roomId: String) async {
        disconnect()
        let trimmedId = roomId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedId.isEmpty else { return }

        let gen = connectionGeneration
        let base = await APIClient.shared.currentBaseURL()
        guard gen == connectionGeneration, !Task.isCancelled else { return }

        var wsBase = base
        if wsBase.lowercased().hasPrefix("https://") {
            wsBase = "wss://" + wsBase.dropFirst(8)
        } else if wsBase.lowercased().hasPrefix("http://") {
            wsBase = "ws://" + wsBase.dropFirst(7)
        }
        let encodedId = trimmedId.addingPercentEncoding(withAllowedCharacters: Self.pathSegmentAllowed) ?? trimmedId
        guard let wsURL = URL(string: "\(wsBase)/ws/room/\(encodedId)"),
              let originURL = URL(string: base) else {
            statusMessage = L10n.t("房间地址无效", "ルームURLが無効です")
            return
        }

        var request = URLRequest(url: wsURL)
        request.setValue(base, forHTTPHeaderField: "Origin")
        let signed = await APIClient.shared.signedHeadersForURL(wsURL, method: "GET")
        guard gen == connectionGeneration, !Task.isCancelled else { return }

        for (k, v) in signed {
            request.setValue(v, forHTTPHeaderField: k)
        }
        if let cookie = CookieStore.shared.cookieHeader(for: originURL) {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }

        let task = URLSession.shared.webSocketTask(with: request)
        webSocketTask = task
        task.resume()
        isConnected = true
        statusMessage = L10n.t("已进入房间 \(trimmedId)", "ルーム \(trimmedId) に参加しました")

        receiveTask = Task { [weak self] in
            await self?.receiveLoop(task: task, generation: gen)
        }
        pingTask = Task { [weak self] in
            await self?.pingLoop(task: task, generation: gen)
        }
        sendSyncRequest()
    }

    func disconnect() {
        connectionGeneration &+= 1
        pingTask?.cancel()
        pingTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        let task = webSocketTask
        webSocketTask = nil
        task?.cancel(with: .normalClosure, reason: nil)
        isConnected = false
    }

    private func handleConnectionLost(generation: UInt64, message: String? = nil) {
        guard generation == connectionGeneration else { return }
        connectionGeneration &+= 1
        pingTask?.cancel()
        pingTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        let task = webSocketTask
        webSocketTask = nil
        task?.cancel(with: .goingAway, reason: nil)
        isConnected = false
        if let message = message {
            statusMessage = message
        }
    }

    func sendChat(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        sendEncodable(WsChatSendMessage(text: trimmed))
    }

    func sendSyncRequest() {
        sendEncodable(WsSyncRequestMessage())
    }

    func sendPlaybackControl(playing: Bool, positionSec: Double, track: TrackDto?) {
        let msg = WsPlaybackControlMessage(
            positionSec: positionSec,
            track: track.map { ListenRoomTrackDto(from: $0) },
            playing: playing,
            clientTs: Int64(Date().timeIntervalSince1970 * 1000)
        )
        sendEncodable(msg)
    }

    func addTrackToRoomQueue(_ track: TrackDto) {
        sendEncodable(WsQueueAddMessage(track: ListenRoomTrackDto(from: track)))
    }

    func removeTrackFromRoomQueue(at index: Int) {
        sendEncodable(WsQueueRemoveByIndexMessage(index: index))
    }

    func reorderRoomQueue(from: Int, to: Int) {
        sendEncodable(WsQueueReorderMessage(fromIndex: from, toIndex: to))
    }

    private func sendEncodable<T: Encodable>(_ value: T, task explicitTask: URLSessionWebSocketTask? = nil, generation explicitGen: UInt64? = nil) {
        let gen = explicitGen ?? connectionGeneration
        guard gen == connectionGeneration,
              let task = explicitTask ?? webSocketTask,
              let data = try? jsonEncoder.encode(value),
              let str = String(data: data, encoding: .utf8) else { return }
        task.send(.string(str)) { [weak self] error in
            if error != nil {
                Task { @MainActor [weak self] in
                    self?.handleConnectionLost(
                        generation: gen,
                        message: L10n.t("听歌房连接已断开", "リスニングルームとの接続が切断されました")
                    )
                }
            }
        }
    }

    private func pingLoop(task: URLSessionWebSocketTask, generation: UInt64) async {
        while !Task.isCancelled && generation == connectionGeneration {
            do {
                try await Task.sleep(nanoseconds: 15_000_000_000)
            } catch {
                break
            }
            if Task.isCancelled || generation != connectionGeneration { break }
            guard webSocketTask === task else { break }
            sendEncodable(
                WsPingMessage(t0: Int64(Date().timeIntervalSince1970 * 1000)),
                task: task,
                generation: generation
            )
        }
    }

    private func receiveLoop(task: URLSessionWebSocketTask, generation: UInt64) async {
        while !Task.isCancelled && generation == connectionGeneration {
            do {
                let message = try await task.receive()
                guard generation == connectionGeneration, !Task.isCancelled else { break }
                switch message {
                case .string(let text):
                    handleIncomingText(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        handleIncomingText(text)
                    }
                @unknown default:
                    break
                }
            } catch {
                if !Task.isCancelled && generation == connectionGeneration {
                    handleConnectionLost(
                        generation: generation,
                        message: L10n.t("听歌房连接已断开", "リスニングルームとの接続が切断されました")
                    )
                }
                break
            }
        }
    }

    private func handleIncomingText(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

        if let stateObj = json["state"] as? [String: Any],
           JSONSerialization.isValidJSONObject(stateObj),
           let stateData = try? JSONSerialization.data(withJSONObject: stateObj),
           let decoded = try? jsonDecoder.decode(ListenRoomStateData.self, from: stateData) {
            applyState(decoded)
            return
        }

        if let decoded = try? jsonDecoder.decode(ListenRoomStateData.self, from: data), !decoded.roomId.isEmpty {
            applyState(decoded)
            return
        }

        let type = (json["type"] as? String ?? "").lowercased()
        if type == "chat",
           let msgObj = (json["message"] as? [String: Any]) ?? (json["data"] as? [String: Any]),
           JSONSerialization.isValidJSONObject(msgObj),
           let msgData = try? JSONSerialization.data(withJSONObject: msgObj),
           let chatMsg = try? jsonDecoder.decode(ListenRoomChatMessageDto.self, from: msgData) {
            if !chatMessages.contains(where: { $0.id == chatMsg.id }) {
                chatMessages.append(chatMsg)
                if chatMessages.count > maxChatMessages {
                    chatMessages.removeFirst(chatMessages.count - maxChatMessages)
                }
            }
        } else if type == "error", let msg = json["message"] as? String ?? json["msg"] as? String {
            statusMessage = msg
        }
    }

    private func applyState(_ state: ListenRoomStateData) {
        roomState = state
        if let m = state.members { members = m }
        if let q = state.queue { queue = q }
        if let c = state.chat {
            if c.count > maxChatMessages {
                chatMessages = Array(c.suffix(maxChatMessages))
            } else {
                chatMessages = c
            }
        }
    }
}
