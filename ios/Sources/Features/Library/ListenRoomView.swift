import SwiftUI
import UIKit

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
                Label(
                    L10n.t("将「\(current.title)」加入队列", "「\(current.title)」をキューに追加"),
                    systemImage: "plus.circle.fill"
                )
                .font(.caption.weight(.semibold))
                .lineLimit(1)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}

private struct ListenRoomNowPlayingCard: View {
    let playback: ListenRoomPlaybackDto?
    let onSync: () -> Void
    let onShareCurrent: (TrackDto?, Bool, Double) -> Void

    @ObservedObject private var player = AudioPlayerManager.shared

    var body: some View {
        let roomTrack = playback?.track
        let displayTitle = roomTrack?.title ?? player.currentTrack?.title
        let displayArtist = roomTrack?.artist ?? player.currentTrack?.displayArtist
        let displayCover = roomTrack?.cover ?? player.currentTrack?.cover
        let displayQuality = roomTrack?.quality ?? player.activeQuality
        let isRoomPlaying = (roomTrack != nil) ? (playback?.playing ?? true) : player.isPlaying

        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ArtworkImage(urlString: displayCover, size: 52, cornerRadius: 10)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: isRoomPlaying ? "waveform" : "pause.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(.accentColor)
                        Text(roomTrack != nil ? L10n.t("房间正在播放", "ルーム再生中") : L10n.t("当前未同步曲目", "同期曲なし"))
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.accentColor)
                            .lineLimit(1)
                        if !displayQuality.isEmpty && (roomTrack != nil || player.currentTrack != nil) {
                            QualityBadge(text: displayQuality)
                        }
                    }

                    Text(displayTitle ?? L10n.t("点击播放或推送你的当前歌曲", "再生または現在の曲を共有してください"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)

                    if let artist = displayArtist, !artist.isEmpty {
                        Text(artist)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                Button(action: onSync) {
                    Label(L10n.t("同步播放", "再生を同期"), systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    onShareCurrent(player.currentTrack, player.isPlaying, player.currentTime)
                } label: {
                    Label(L10n.t("推送当前曲", "現在の曲を共有"), systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct ListenRoomView: View {
    @EnvironmentObject private var roomClient: ListenRoomClient

    @State private var roomIdInput = ""
    @State private var newRoomName = ""
    @State private var chatInput = ""
    @State private var isConnecting = false
    @State private var connectionTask: Task<Void, Never>?
    @State private var didCopyRoomId = false
    @State private var copyResetTask: Task<Void, Never>?

    var body: some View {
        Group {
            if roomClient.isConnected, let state = roomClient.roomState {
                connectedRoomView(state: state)
            } else {
                disconnectedRoomView
            }
        }
        .background(Color(UIColor.systemGroupedBackground).ignoresSafeArea())
        .miniPlayerBottomInset()
        .navigationTitle(L10n.t("一起听歌房", "一緒に聴くルーム"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if roomClient.isConnected {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L10n.t("离开", "退室"), role: .destructive) {
                        leaveRoom()
                    }
                }
            }
        }
        .onDisappear {
            connectionTask?.cancel()
            connectionTask = nil
            copyResetTask?.cancel()
            copyResetTask = nil
            isConnecting = false
        }
    }

    @ViewBuilder
    private func connectedRoomView(state: ListenRoomStateData) -> some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 10) {
                        roomStatusHeaderCard(state: state)

                        ListenRoomNowPlayingCard(
                            playback: state.playback,
                            onSync: {
                                roomClient.sendSyncRequest()
                                if let track = state.playback?.track?.toTrackDto() {
                                    AudioPlayerManager.shared.play(track: track)
                                }
                            },
                            onShareCurrent: { track, isPlaying, pos in
                                roomClient.sendPlaybackControl(
                                    playing: isPlaying,
                                    positionSec: pos,
                                    track: track
                                )
                            }
                        )

                        roomQueueSection

                        roomChatSection(you: state.you)

                        if let status = roomClient.statusMessage {
                            Text(status)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.top, 2)
                        }

                        Color.clear
                            .frame(height: 6)
                            .id("listen-room-chat-input")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                .onChange(of: roomClient.chatMessages.last?.id) { lastId in
                    guard lastId != nil, roomClient.isConnected else { return }
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("listen-room-chat-input", anchor: .bottom)
                    }
                }
            }

            Divider()

            chatInputBar
        }
    }

    private func roomStatusHeaderCard(state: ListenRoomStateData) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 8, height: 8)
                    Text("LIVE")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundColor(.green)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.green.opacity(0.14))
                .clipShape(Capsule())

                Text(state.name ?? state.roomId)
                    .font(.headline)
                    .foregroundColor(.primary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    Image(systemName: "person.2.fill")
                        .font(.caption2)
                    Text(L10n.t("\(roomClient.members.count) 人", "\(roomClient.members.count) 名"))
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                }
                .foregroundColor(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.secondary.opacity(0.14))
                .clipShape(Capsule())
            }

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Text(L10n.t("房间号", "ルームID"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(state.roomId)
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.secondary.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                Button {
                    copyRoomId(state.roomId)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: didCopyRoomId ? "checkmark" : "doc.on.doc")
                            .font(.caption2.weight(.semibold))
                        Text(didCopyRoomId ? L10n.t("已复制", "コピー済み") : L10n.t("复制", "コピー"))
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundColor(didCopyRoomId ? .green : .accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background((didCopyRoomId ? Color.green : Color.accentColor).opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var roomQueueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.t("房间队列 (\(roomClient.queue.count))", "ルームキュー (\(roomClient.queue.count))"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.secondary)
                Spacer()
                ListenRoomAddCurrentTrackButton { track in
                    roomClient.addTrackToRoomQueue(track)
                }
            }

            if roomClient.queue.isEmpty {
                Text(L10n.t("队列为空，点击上方按钮添加当前歌曲", "キューは空です。上のボタンから曲を追加できます"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 10)
            } else {
                let queueItems = makeListenRoomQueueItems(roomClient.queue)
                VStack(spacing: 0) {
                    ForEach(queueItems) { entry in
                        let item = entry.value
                        Button {
                            AudioPlayerManager.shared.play(track: item.toTrackDto())
                        } label: {
                            HStack(spacing: 10) {
                                Text("\(entry.index + 1)")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundColor(.secondary)
                                    .frame(width: 20, alignment: .center)
                                Text(item.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 6)
                                if let artist = item.artist, !artist.isEmpty {
                                    Text(artist)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if entry.index < queueItems.count - 1 {
                            Divider()
                                .padding(.leading, 30)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func roomChatSection(you: ListenRoomMemberDto?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("房间聊天", "チャット"))
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.secondary)

            if roomClient.chatMessages.isEmpty {
                Text(L10n.t("还没有消息，打个招呼吧", "メッセージはまだありません。挨拶してみましょう"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 14)
            } else {
                let chatItems = makeListenRoomUniqueItems(roomClient.chatMessages) { $0.id }
                VStack(spacing: 8) {
                    ForEach(chatItems) { entry in
                        let msg = entry.value
                        chatBubbleRow(msg: msg, you: you)
                            .id(entry.id)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func chatBubbleRow(msg: ListenRoomChatMessageDto, you: ListenRoomMemberDto?) -> some View {
        if isSystemMessage(msg) {
            Text(msg.text ?? "")
                .font(.caption2)
                .foregroundColor(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.secondary.opacity(0.14))
                .clipShape(Capsule())
                .frame(maxWidth: .infinity, alignment: .center)
        } else if isOwnMessage(msg, you: you) {
            HStack {
                Spacer(minLength: 48)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(msg.text ?? "")
                        .font(.subheadline)
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.accentColor)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        } else {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(msg.user ?? L10n.t("成员", "メンバー"))
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.secondary)
                        .padding(.leading, 4)
                    Text(msg.text ?? "")
                        .font(.subheadline)
                        .foregroundColor(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(UIColor.tertiarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                Spacer(minLength: 48)
            }
        }
    }

    private var chatInputBar: some View {
        let canSend = !chatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 8) {
            TextField(L10n.t("发送消息...", "メッセージを送信..."), text: $chatInput)
                .font(.subheadline)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color(UIColor.secondarySystemGroupedBackground))
                .clipShape(Capsule())
                .submitLabel(.send)
                .onSubmit {
                    sendCurrentChat()
                }

            Button {
                sendCurrentChat()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 30))
                    .foregroundColor(canSend ? .accentColor : .secondary.opacity(0.45))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel(L10n.t("发送", "送信"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color(UIColor.systemBackground).opacity(0.95))
    }

    private var disconnectedRoomView: some View {
        List {
            VStack(spacing: 10) {
                ZStack {
                    LinearGradient(
                        colors: [Color.accentColor, Color.purple.opacity(0.85)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "person.2.wave.2.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundColor(.white)
                }
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                Text(L10n.t("和好友实时同步听歌", "友達とリアルタイムで同時再生"))
                    .font(.headline)
                Text(L10n.t("创建房间分享房间号，共享播放进度、队列与聊天", "ルームIDを共有して、再生位置・キュー・チャットを同期できます"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .listRowBackground(Color.clear)

            Section(L10n.t("加入已有房间", "既存のルームに参加")) {
                TextField(L10n.t("输入房间 ID", "ルームIDを入力"), text: $roomIdInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    let targetId = roomIdInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !targetId.isEmpty, !isConnecting else { return }
                    startConnectionTask {
                        await roomClient.connect(roomId: targetId)
                    }
                } label: {
                    Text(isConnecting ? L10n.t("加入中...", "参加中...") : L10n.t("加入房间", "参加する"))
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isConnecting || roomIdInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            Section(L10n.t("创建新房间", "新しいルームを作成")) {
                TextField(L10n.t("房间名称 (如: 深夜无损电台)", "ルーム名 (例: 深夜ロスレスラジオ)"), text: $newRoomName)
                Button {
                    let name = newRoomName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !isConnecting else { return }
                    startConnectionTask {
                        await roomClient.createAndJoin(name: name, collaborative: true)
                    }
                } label: {
                    Text(isConnecting ? L10n.t("创建中...", "作成中...") : L10n.t("创建并进入", "作成して参加"))
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                .disabled(isConnecting)
            }

            if let status = roomClient.statusMessage {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundColor(.accentColor)
                        Text(status)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func isSystemMessage(_ msg: ListenRoomChatMessageDto) -> Bool {
        let user = msg.user?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return user.isEmpty || user == "system" || user == "系统" || user == "システム"
    }

    private func isOwnMessage(_ msg: ListenRoomChatMessageDto, you: ListenRoomMemberDto?) -> Bool {
        if let myKey = you?.userKey, !myKey.isEmpty, msg.userKey == myKey {
            return true
        }
        if let myName = you?.name, !myName.isEmpty, msg.user == myName {
            return true
        }
        return false
    }

    private func copyRoomId(_ roomId: String) {
        UIPasteboard.general.string = roomId
        didCopyRoomId = true
        copyResetTask?.cancel()
        copyResetTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            didCopyRoomId = false
        }
    }

    private func leaveRoom() {
        connectionTask?.cancel()
        connectionTask = nil
        copyResetTask?.cancel()
        copyResetTask = nil
        didCopyRoomId = false
        isConnecting = false
        roomClient.disconnect()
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
