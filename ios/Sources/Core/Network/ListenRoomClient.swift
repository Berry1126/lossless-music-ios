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

        let base = await APIClient.shared.currentBaseURL()
        var wsBase = base
        if wsBase.lowercased().hasPrefix("https://") {
            wsBase = "wss://" + wsBase.dropFirst(8)
        } else if wsBase.lowercased().hasPrefix("http://") {
            wsBase = "ws://" + wsBase.dropFirst(7)
        }
        let encodedId = trimmedId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? trimmedId
        guard let wsURL = URL(string: "\(wsBase)/ws/room/\(encodedId)"),
              let originURL = URL(string: base) else {
            statusMessage = L10n.t("房间地址无效", "ルームURLが無効です")
            return
        }

        var request = URLRequest(url: wsURL)
        request.setValue(base, forHTTPHeaderField: "Origin")
        let signed = await APIClient.shared.signedHeadersForURL(wsURL, method: "GET")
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
            await self?.receiveLoop(task: task)
        }
        pingTask = Task { [weak self] in
            await self?.pingLoop()
        }
        sendSyncRequest()
    }

    func disconnect() {
        pingTask?.cancel()
        pingTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        isConnected = false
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

    private func sendEncodable<T: Encodable>(_ value: T) {
        guard let task = webSocketTask,
              let data = try? JSONEncoder().encode(value),
              let str = String(data: data, encoding: .utf8) else { return }
        task.send(.string(str)) { _ in }
    }

    private func pingLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            if Task.isCancelled { break }
            sendEncodable(WsPingMessage(t0: Int64(Date().timeIntervalSince1970 * 1000)))
        }
    }

    private func receiveLoop(task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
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
                if !Task.isCancelled {
                    isConnected = false
                    statusMessage = L10n.t("听歌房连接已断开", "リスニングルームとの接続が切断されました")
                }
                break
            }
        }
    }

    private func handleIncomingText(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

        let decoder = JSONDecoder()
        if let stateObj = json["state"],
           let stateData = try? JSONSerialization.data(withJSONObject: stateObj),
           let decoded = try? decoder.decode(ListenRoomStateData.self, from: stateData) {
            applyState(decoded)
            return
        }

        if let decoded = try? decoder.decode(ListenRoomStateData.self, from: data), !decoded.roomId.isEmpty {
            applyState(decoded)
            return
        }

        let type = json["type"] as? String ?? ""
        if type == "chat",
           let msgObj = json["message"] ?? json["data"],
           let msgData = try? JSONSerialization.data(withJSONObject: msgObj),
           let chatMsg = try? decoder.decode(ListenRoomChatMessageDto.self, from: msgData) {
            if !chatMessages.contains(where: { $0.id == chatMsg.id }) {
                chatMessages.append(chatMsg)
            }
        } else if type == "error", let msg = json["message"] as? String ?? json["msg"] as? String {
            statusMessage = msg
        }
    }

    private func applyState(_ state: ListenRoomStateData) {
        roomState = state
        if let m = state.members { members = m }
        if let q = state.queue { queue = q }
        if let c = state.chat { chatMessages = c }
    }
}
