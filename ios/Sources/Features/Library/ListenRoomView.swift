import SwiftUI

struct ListenRoomView: View {
    @EnvironmentObject private var roomClient: ListenRoomClient
    @EnvironmentObject private var player: AudioPlayerManager

    @State private var roomIdInput = ""
    @State private var newRoomName = ""
    @State private var chatInput = ""

    var body: some View {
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
                                player.play(track: track)
                            }
                        }
                        .buttonStyle(.borderedProminent)

                        Spacer()

                        Button(L10n.t("推送当前歌曲", "現在の曲を共有")) {
                            roomClient.sendPlaybackControl(
                                playing: player.isPlaying,
                                positionSec: player.currentTime,
                                track: player.currentTrack
                            )
                        }
                        .buttonStyle(.bordered)
                    }

                    Button(L10n.t("离开房间", "退室する"), role: .destructive) {
                        roomClient.disconnect()
                    }
                }

                Section(L10n.t("房间队列 (\(roomClient.queue.count))", "ルームキュー (\(roomClient.queue.count))")) {
                    if let current = player.currentTrack {
                        Button {
                            roomClient.addTrackToRoomQueue(current)
                        } label: {
                            Label(L10n.t("把正在播放的「\(current.title)」加入房间队列", "再生中の「\(current.title)」をキューに追加"), systemImage: "plus.circle")
                        }
                    }
                    ForEach(Array(roomClient.queue.enumerated()), id: \.element.id) { idx, item in
                        Button {
                            player.play(track: item.toTrackDto())
                        } label: {
                            HStack {
                                Text("\(idx + 1). \(item.title)")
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
                    ForEach(roomClient.chatMessages) { msg in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(msg.user ?? L10n.t("成员", "メンバー"))
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.accentColor)
                            Text(msg.text ?? "")
                                .font(.subheadline)
                        }
                    }
                    HStack {
                        TextField(L10n.t("发送消息...", "メッセージを送信..."), text: $chatInput)
                        Button(L10n.t("发送", "送信")) {
                            roomClient.sendChat(chatInput)
                            chatInput = ""
                        }
                        .disabled(chatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            } else {
                Section(L10n.t("加入已有房间", "既存のルームに参加")) {
                    TextField(L10n.t("输入房间 ID", "ルームIDを入力"), text: $roomIdInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(L10n.t("加入房间", "参加する")) {
                        Task { await roomClient.connect(roomId: roomIdInput) }
                    }
                    .disabled(roomIdInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                Section(L10n.t("创建新房间", "新しいルームを作成")) {
                    TextField(L10n.t("房间名称 (如: 深夜无损电台)", "ルーム名 (例: 深夜ロスレスラジオ)"), text: $newRoomName)
                    Button(L10n.t("创建并进入", "作成して参加")) {
                        Task { await roomClient.createAndJoin(name: newRoomName, collaborative: true) }
                    }
                }
            }

            if let status = roomClient.statusMessage {
                Section {
                    Text(status)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Color.clear.frame(height: 80).listRowSeparator(.hidden)
        }
        .navigationTitle(L10n.t("一起听歌房", "一緒に聴くルーム"))
    }
}
