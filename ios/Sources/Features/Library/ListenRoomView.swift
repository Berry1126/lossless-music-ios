import SwiftUI

private struct ListenRoomIndexedItem<Value>: Identifiable {
    let id: String
    let index: Int
    let value: Value
}

private func makeListenRoomQueueItems(_ queue: [ListenRoomTrackDto]) -> [ListenRoomIndexedItem<ListenRoomTrackDto>] {
    var counts: [String: Int] = [:]
    counts.reserveCapacity(queue.count)
    return queue.enumerated().map { idx, item in
        let base: String
        if let tk = item.trackKey, !tk.isEmpty {
            base = tk
        } else if let sid = item.songId, !sid.isEmpty {
            base = "\(item.platform ?? ""):\(sid)"
        } else {
            base = "\(item.title)-\(item.artist ?? "")"
        }
        let occ = counts[base, default: 0]
        counts[base] = occ + 1
        return ListenRoomIndexedItem(id: "\(base)#\(occ)", index: idx, value: item)
    }
}

private func makeListenRoomUniqueItems<Value>(_ items: [Value], key: (Value) -> String) -> [ListenRoomIndexedItem<Value>] {
    var counts: [String: Int] = [:]
    counts.reserveCapacity(items.count)
    return items.enumerated().map { idx, item in
        let base = key(item)
        let occ = counts[base, default: 0]
        counts[base] = occ + 1
        return ListenRoomIndexedItem(id: "\(base)#\(occ)", index: idx, value: item)
    }
}

private struct ListenRoomAddCurrentTrackButton: View {
    @ObservedObject private var player = AudioPlayerManager.shared
    let onAdd: (TrackDto) -> Void

    var body: some View {
        if let current = player.currentTrack {
            Button {
                onAdd(current)
            } label: {
                Label(L10n.t("把正在播放的「\(current.title)」加入房间队列", "再生中の「\(current.title)」をキューに追加"), systemImage: "plus.circle")
            }
        }
    }
}

struct ListenRoomView: View {
    @EnvironmentObject private var roomClient: ListenRoomClient

    @State private var roomIdInput = ""
    @State private var newRoomName = ""
    @State private var chatInput = ""
    @State private var isConnecting = false
    @State private var connectionTask: Task<Void, Never>?

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if roomClient.isConnected, let state = roomClient.roomState {
                    Section(L10n.t("房间信息", "ルーム情報")) {
                        LabeledContent(L10n.t("房间名", "ルーム名"), value: state.name ?? state.roomId)
                        LabeledContent(L10n.t("房间号", "ルームID"), value: state.roomId)
                        LabeledContent(L10n.t("在线成员", "オンライン人数"), value: L10n.t("\(roomClient.members.count) 人", "\(roomClient.members.count) 名"))
                        HStack {
                            Button(L10n.t("同步房间播放", "再生を同期")) {
                                roomClient.sendSyncRequest()
                                if let track = state.playback?.track?.toTrackDto() {
                                    AudioPlayerManager.shared.play(track: track)
                                }
                            }
                            .buttonStyle(.borderedProminent)

                            Spacer()

                            Button(L10n.t("推送当前歌曲", "現在の曲を共有")) {
                                let player = AudioPlayerManager.shared
                                roomClient.sendPlaybackControl(
                                    playing: player.isPlaying,
                                    positionSec: player.currentTime,
                                    track: player.currentTrack
                                )
                            }
                            .buttonStyle(.bordered)
                        }

                        Button(L10n.t("离开房间", "退室する"), role: .destructive) {
                            connectionTask?.cancel()
                            connectionTask = nil
                            isConnecting = false
                            roomClient.disconnect()
                        }
                    }

                    Section(L10n.t("房间队列 (\(roomClient.queue.count))", "ルームキュー (\(roomClient.queue.count))")) {
                        ListenRoomAddCurrentTrackButton { track in
                            roomClient.addTrackToRoomQueue(track)
                        }
                        let queueItems = makeListenRoomQueueItems(roomClient.queue)
                        ForEach(queueItems) { entry in
                            let item = entry.value
                            Button {
                                AudioPlayerManager.shared.play(track: item.toTrackDto())
                            } label: {
                                HStack {
                                    Text("\(entry.index + 1). \(item.title)")
                                        .lineLimit(1)
                                    Spacer()
                                    Text(item.artist ?? "")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Section(L10n.t("房间聊天", "チャット")) {
                        let chatItems = makeListenRoomUniqueItems(roomClient.chatMessages) { $0.id }
                        ForEach(chatItems) { entry in
                            let msg = entry.value
                            VStack(alignment: .leading, spacing: 2) {
                                Text(msg.user ?? L10n.t("成员", "メンバー"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.accentColor)
                                Text(msg.text ?? "")
                                    .font(.subheadline)
                            }
                            .id(entry.id)
                        }
                        HStack {
                            TextField(L10n.t("发送消息...", "メッセージを送信..."), text: $chatInput)
                                .submitLabel(.send)
                                .onSubmit {
                                    sendCurrentChat()
                                }
                            Button(L10n.t("发送", "送信")) {
                                sendCurrentChat()
                            }
                            .disabled(chatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        .id("listen-room-chat-input")
                    }
                } else {
                    Section(L10n.t("加入已有房间", "既存のルームに参加")) {
                        TextField(L10n.t("输入房间 ID", "ルームIDを入力"), text: $roomIdInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button(isConnecting ? L10n.t("加入中...", "参加中...") : L10n.t("加入房间", "参加する")) {
                            let targetId = roomIdInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !targetId.isEmpty, !isConnecting else { return }
                            startConnectionTask {
                                await roomClient.connect(roomId: targetId)
                            }
                        }
                        .disabled(isConnecting || roomIdInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    Section(L10n.t("创建新房间", "新しいルームを作成")) {
                        TextField(L10n.t("房间名称 (如: 深夜无损电台)", "ルーム名 (例: 深夜ロスレスラジオ)"), text: $newRoomName)
                        Button(isConnecting ? L10n.t("创建中...", "作成中...") : L10n.t("创建并进入", "作成して参加")) {
                            let name = newRoomName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !isConnecting else { return }
                            startConnectionTask {
                                await roomClient.createAndJoin(name: name, collaborative: true)
                            }
                        }
                        .disabled(isConnecting)
                    }
                }

                if let status = roomClient.statusMessage {
                    Section {
                        Text(status)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .onChange(of: roomClient.chatMessages.last?.id) { lastId in
                guard lastId != nil, roomClient.isConnected else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("listen-room-chat-input", anchor: .bottom)
                }
            }
        }
        .miniPlayerBottomInset()
        .navigationTitle(L10n.t("一起听歌房", "一緒に聴くルーム"))
        .onDisappear {
            connectionTask?.cancel()
            connectionTask = nil
            isConnecting = false
        }
    }

    private func sendCurrentChat() {
        let trimmed = chatInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        roomClient.sendChat(trimmed)
        chatInput = ""
    }

    private func startConnectionTask(_ operation: @escaping () async -> Void) {
        connectionTask?.cancel()
        isConnecting = true
        connectionTask = Task {
            defer {
                isConnecting = false
                connectionTask = nil
            }
            await operation()
        }
    }
}
