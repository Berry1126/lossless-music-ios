import SwiftUI

struct NowPlayingView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var player: AudioPlayerManager

    @State private var showLyrics = false
    @State private var showQueueSheet = false
    @State private var showQualitySheet = false
    @State private var switchSourceTrack: TrackDto?
    @State private var commentsSheetTrack: TrackDto?
    @State private var playlistSheetTrack: TrackDto?

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Capsule()
                    .fill(Color.white.opacity(0.32))
                    .frame(width: 36, height: 4)
                    .padding(.top, 2)

                topBar
            }
            .contentShape(Rectangle())
            .gesture(dismissSwipeGesture)

            if let track = player.currentTrack {
                if showLyrics {
                    NowPlayingLyricsContainer(
                        lyrics: player.lyrics,
                        onTapLine: { player.seek(to: $0) }
                    )
                } else {
                    artworkSection(track: track)
                }

                trackMetadataRow(track: track)
                NowPlayingProgressSection(
                    isPlayingFromCache: player.isPlayingFromCache,
                    onSeek: { player.seek(to: $0) }
                )
                transportSection
                bottomActionsBar(track: track)
            } else {
                Spacer()
                Text(L10n.t("当前没有播放中的曲目", "現在再生中の曲はありません"))
                    .foregroundColor(.white.opacity(0.75))
                Spacer()
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            NowPlayingBackgroundView(coverURL: player.currentTrack?.cover)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showQueueSheet) {
            PlayQueueSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showQualitySheet) {
            QualitySelectorSheet()
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $switchSourceTrack) { track in
            SwitchSourceSheet(track: track)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $commentsSheetTrack) { track in
            TrackCommentsSheet(track: track)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $playlistSheetTrack) { track in
            AddToPlaylistSheet(track: track)
        }
    }

    private var dismissSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                if value.translation.height > 60 && abs(value.translation.height) > abs(value.translation.width) {
                    dismiss()
                }
            }
    }

    private var qualityFormatBadgeText: String? {
        let q = player.activeQuality.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let fmt = player.activeFormat?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), !fmt.isEmpty else {
            return q.isEmpty ? nil : q
        }
        if q.isEmpty || q.caseInsensitiveCompare(fmt) == .orderedSame {
            return fmt
        }
        return "\(q) · \(fmt)"
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }

            Spacer()

            VStack(spacing: 4) {
                Text(showLyrics ? L10n.t("歌词", "歌詞") : L10n.t("正在播放", "再生中"))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white.opacity(0.8))

                HStack(spacing: 6) {
                    if let badgeText = qualityFormatBadgeText {
                        Text(badgeText)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .lineLimit(1)
                            .foregroundColor(.white.opacity(0.90))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.14))
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                            )
                            .clipShape(Capsule())
                            .fixedSize()
                    }
                    if player.isBuffering {
                        Text(L10n.t("缓冲中...", "バッファリング中..."))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(.white.opacity(0.9))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.32))
                            .clipShape(Capsule())
                    }
                }
            }

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showLyrics.toggle()
                }
            } label: {
                Image(systemName: showLyrics ? "photo" : "quote.bubble")
                    .font(.body)
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(
                        Circle()
                            .fill(Color.white.opacity(showLyrics ? 0.22 : 0.08))
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(showLyrics ? Color.white.opacity(0.24) : Color.clear, lineWidth: 0.5)
                    )
                    .contentShape(Rectangle())
            }
        }
    }

    private func artworkSection(track: TrackDto) -> some View {
        GeometryReader { geo in
            let side = max(150, min(geo.size.width - 28, geo.size.height - 56, 324))
            VStack(spacing: 18) {
                Spacer(minLength: 4)
                ArtworkImage(urlString: track.cover, size: side, cornerRadius: 20, borderOpacity: 0)
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                    )
                    .scaleEffect(player.isPlaying ? 1.0 : 0.93)
                    .animation(.spring(response: 0.45, dampingFraction: 0.78), value: player.isPlaying)
                    .shadow(color: .black.opacity(0.52), radius: 28, y: 14)
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.2)) { showLyrics = true }
                    }

                NowPlayingLyricPreview {
                    withAnimation(.easeInOut(duration: 0.2)) { showLyrics = true }
                }
                Spacer(minLength: 4)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(maxHeight: .infinity)
        .gesture(dismissSwipeGesture)
    }

    private func trackMetadataRow(track: TrackDto) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(track.title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(track.displayArtist)
                        .font(.subheadline)
                        .foregroundColor(.white.opacity(0.75))
                        .lineLimit(1)
                    PlatformBadge(platform: track.platform)
                        .fixedSize()
                }
                if let err = player.errorMessage {
                    Text(err)
                        .font(.caption)
                        .foregroundColor(.red.opacity(0.9))
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 4)
            NowPlayingFavoriteButton(track: track)
        }
    }

    private var transportSection: some View {
        HStack {
            Button {
                player.playMode = player.playMode.nextMode()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: player.playMode.iconName)
                        .font(.title3)
                        .foregroundColor(player.playMode == .sequence ? .white.opacity(0.8) : .accentColor)
                    Circle()
                        .fill(player.playMode == .sequence ? Color.clear : Color.accentColor)
                        .frame(width: 4, height: 4)
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }

            Spacer()

            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.title2)
                    .foregroundColor(.white)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }

            Spacer()

            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 68, height: 68)
                        .shadow(color: .black.opacity(0.42), radius: 14, y: 6)
                    if player.isLoading || player.isBuffering {
                        ProgressView().tint(.black)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title2.weight(.semibold))
                            .foregroundColor(.black)
                            .offset(x: player.isPlaying ? 0 : 2)
                    }
                }
                .contentShape(Circle())
            }

            Spacer()

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.title2)
                    .foregroundColor(.white)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }

            Spacer()

            Button {
                showQueueSheet = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.title3)
                    .foregroundColor(.white.opacity(0.85))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
        }
        .padding(.vertical, 4)
    }

    private var isLosslessActiveQuality: Bool {
        let q = player.activeQuality.lowercased()
        return q == "hires" || q == "hr" || q == "sq" || q == "flac" || q == "master" || q == "jymaster" || q == "atmos"
    }

    private func bottomActionsBar(track: TrackDto) -> some View {
        HStack(spacing: 4) {
            NowPlayingActionButton(
                title: player.activeQuality.uppercased(),
                systemImage: "hifispeaker",
                tintColor: isLosslessActiveQuality ? Color(red: 0.77, green: 0.71, blue: 0.99) : nil
            ) {
                showQualitySheet = true
            }
            NowPlayingActionButton(
                title: L10n.t("换源", "音源切替"),
                systemImage: "arrow.triangle.2.circlepath"
            ) {
                switchSourceTrack = track
            }
            NowPlayingDownloadButton(track: track)
            NowPlayingActionButton(
                title: L10n.t("评论", "コメント"),
                systemImage: "text.bubble"
            ) {
                commentsSheetTrack = track
            }
            NowPlayingActionButton(
                title: L10n.t("歌单", "リスト"),
                systemImage: "folder.badge.plus"
            ) {
                playlistSheetTrack = track
            }
        }
        .foregroundColor(.white.opacity(0.85))
        .padding(.top, 2)
        .padding(.bottom, 8)
    }
}

private struct NowPlayingActionButton: View {
    let title: String
    let systemImage: String
    var tintColor: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .medium))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundColor(tintColor ?? .white.opacity(0.85))
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct NowPlayingFavoriteButton: View {
    let track: TrackDto
    @EnvironmentObject private var auth: AuthStore

    var body: some View {
        Button {
            Task { await auth.toggleFavorite(track) }
        } label: {
            Image(systemName: auth.isFavorite(track) ? "heart.fill" : "heart")
                .font(.title3.weight(.semibold))
                .foregroundColor(auth.isFavorite(track) ? .red : .white.opacity(0.85))
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.white.opacity(0.09)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

private struct NowPlayingDownloadButton: View {
    let track: TrackDto
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        let dlProgress = downloads.activeProgress[track.effectiveTrackKey]
        let isDownloaded = downloads.localFile(for: track) != nil
        let dlTitle: String = {
            if let p = dlProgress {
                return "\(Int(p * 100))%"
            }
            return isDownloaded ? L10n.t("已下载", "保存済") : L10n.t("下载", "保存")
        }()
        let dlIcon = isDownloaded
            ? "checkmark.circle.fill"
            : (dlProgress != nil ? "arrow.down.circle.dotted" : "arrow.down.circle")

        NowPlayingActionButton(
            title: dlTitle,
            systemImage: dlIcon,
            tintColor: isDownloaded ? .green : nil
        ) {
            downloads.startDownload(track: track, quality: settings.preferredDownloadQuality)
        }
    }
}

private struct NowPlayingBackgroundView: View {
    let coverURL: String?

    @State private var blurredImage: UIImage?
    @State private var loadedKey: String = ""

    private var normalizedKey: String {
        coverURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    var body: some View {
        let syncBlurred = ImageCache.shared.cachedBlurredBackground(urlString: coverURL)
        let displayImage = (loadedKey == normalizedKey ? blurredImage : nil) ?? syncBlurred

        GeometryReader { geo in
            ZStack {
                Color.black
                if let image = displayImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .opacity(0.54)
                }
                LinearGradient(
                    colors: [Color.black.opacity(0.42), Color.black.opacity(0.88)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .task(id: normalizedKey) {
            let key = normalizedKey
            guard !key.isEmpty else {
                if blurredImage != nil || loadedKey != key {
                    blurredImage = nil
                    loadedKey = key
                }
                return
            }
            if let cached = ImageCache.shared.cachedBlurredBackground(urlString: key) {
                if loadedKey != key || blurredImage !== cached {
                    blurredImage = cached
                    loadedKey = key
                }
                return
            }
            let bg = await ImageCache.shared.loadBlurredBackground(urlString: key)
            if !Task.isCancelled {
                blurredImage = bg
                loadedKey = key
            }
        }
    }
}

private struct NowPlayingProgressSection: View {
    let isPlayingFromCache: Bool
    let onSeek: (Double) -> Void

    @ObservedObject private var progress = PlaybackProgressStore.shared
    @State private var isDraggingSlider = false
    @State private var sliderValue: Double = 0
    @State private var pendingSeekTarget: Double?
    @State private var pendingSeekClearTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 6) {
            let hasDuration = progress.duration > 0
            let maxVal = max(progress.duration, 1)
            let shownTime = isDraggingSlider
                ? sliderValue
                : min(pendingSeekTarget ?? progress.currentTime, maxVal)
            let playedPct = hasDuration ? min(1, max(0, shownTime / maxVal)) : 0
            let bufferedPct = hasDuration ? min(1, max(playedPct, progress.bufferedTime / maxVal)) : 0
            let cachePct = hasDuration ? min(1, max(bufferedPct, progress.cacheDownloadProgress)) : 0

            GeometryReader { geo in
                let w = max(geo.size.width, 1)
                let barHeight: CGFloat = isDraggingSlider ? 8 : 5
                let thumbSize: CGFloat = isDraggingSlider ? 18 : 12
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.14))
                        .frame(height: barHeight)
                    if !isPlayingFromCache && progress.cacheDownloadProgress > 0 {
                        Capsule()
                            .fill(Color.accentColor.opacity(0.55))
                            .frame(width: w * cachePct, height: barHeight)
                    }
                    Capsule()
                        .fill(Color.white.opacity(0.40))
                        .frame(width: w * bufferedPct, height: barHeight)
                    Capsule()
                        .fill(Color.white)
                        .frame(width: w * playedPct, height: barHeight)
                    Circle()
                        .fill(Color.white)
                        .frame(width: thumbSize, height: thumbSize)
                        .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                        .offset(x: max(0, min(w - thumbSize, w * playedPct - thumbSize / 2)))
                }
                .frame(height: 24)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard hasDuration else { return }
                            pendingSeekClearTask?.cancel()
                            pendingSeekTarget = nil
                            isDraggingSlider = true
                            let ratio = min(1, max(0, value.location.x / w))
                            sliderValue = ratio * maxVal
                        }
                        .onEnded { value in
                            guard hasDuration else {
                                isDraggingSlider = false
                                return
                            }
                            let ratio = min(1, max(0, value.location.x / w))
                            let target = ratio * maxVal
                            sliderValue = target
                            pendingSeekTarget = target
                            isDraggingSlider = false
                            onSeek(target)
                            pendingSeekClearTask?.cancel()
                            pendingSeekClearTask = Task {
                                try? await Task.sleep(nanoseconds: 800_000_000)
                                guard !Task.isCancelled else { return }
                                pendingSeekTarget = nil
                            }
                        }
                )
                .animation(.easeOut(duration: 0.12), value: isDraggingSlider)
            }
            .frame(height: 24)

            HStack {
                Text(formatDuration(shownTime))
                Spacer()
                if isPlayingFromCache {
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(Color(red: 0.51, green: 0.55, blue: 0.97))
                        Text(L10n.t("本地缓存", "キャッシュ"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white.opacity(0.82))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.12))
                    .clipShape(Capsule())
                }
                Spacer()
                Text(formatDuration(progress.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundColor(.white.opacity(0.76))
        }
        .onChange(of: progress.currentTime) { newTime in
            if let target = pendingSeekTarget, abs(newTime - target) < 1.5 {
                pendingSeekClearTask?.cancel()
                pendingSeekClearTask = nil
                pendingSeekTarget = nil
            }
        }
        .onDisappear {
            pendingSeekClearTask?.cancel()
            pendingSeekClearTask = nil
            pendingSeekTarget = nil
        }
    }
}

private struct NowPlayingLyricPreview: View {
    let onTap: () -> Void
    @ObservedObject private var lyricStore = ActiveLyricStore.shared

    var body: some View {
        let preview = lyricStore.currentLyricLine?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !preview.isEmpty {
            HStack(spacing: 6) {
                Text(preview)
                    .font(.footnote.weight(.medium))
                    .foregroundColor(.white.opacity(0.86))
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.45))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.08))
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
            )
            .clipShape(Capsule())
            .contentShape(Capsule())
            .onTapGesture(perform: onTap)
        }
    }
}

private struct NowPlayingLyricsContainer: View {
    let lyrics: [LyricLine]
    let onTapLine: (Double) -> Void
    @ObservedObject private var lyricStore = ActiveLyricStore.shared
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        NowPlayingLyricsView(
            lyrics: lyrics,
            activeIndex: lyricStore.currentLyricIndex,
            showTranslated: settings.showTranslatedLyrics,
            onTapLine: onTapLine
        )
    }
}

private struct NowPlayingLyricsView: View {
    let lyrics: [LyricLine]
    let activeIndex: Int?
    let showTranslated: Bool
    let onTapLine: (Double) -> Void

    @State private var isUserScrolling = false
    @State private var resumeAutoScrollTask: Task<Void, Never>?
    @State private var scrollToActiveToken = 0

    private var activeLineId: UUID? {
        guard let idx = activeIndex, idx >= 0, idx < lyrics.count else { return nil }
        return lyrics[idx].id
    }

    private var lyricsIdentity: String {
        "\(lyrics.count)-\(lyrics.first?.id.uuidString ?? "")"
    }

    var body: some View {
        Group {
            if lyrics.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "text.quote")
                        .font(.largeTitle)
                        .foregroundColor(.white.opacity(0.45))
                    Text(L10n.t("暂无歌词", "歌詞がありません"))
                        .foregroundColor(.white.opacity(0.65))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ZStack(alignment: .bottomTrailing) {
                        ScrollView(showsIndicators: false) {
                            LazyVStack(spacing: 22) {
                                ForEach(lyrics) { line in
                                    let isActive = line.id == activeLineId
                                    VStack(spacing: 5) {
                                        Text(line.text)
                                            .font(.system(size: isActive ? 21 : 17, weight: isActive ? .bold : .medium))
                                            .foregroundColor(isActive ? .white : .white.opacity(0.36))
                                            .lineSpacing(3)
                                            .multilineTextAlignment(.center)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .shadow(color: isActive ? .black.opacity(0.32) : .clear, radius: 10, y: 2)
                                        if showTranslated, let trans = line.translation, !trans.isEmpty {
                                            Text(trans)
                                                .font(.system(size: isActive ? 14 : 12.5, weight: isActive ? .medium : .regular))
                                                .foregroundColor(isActive ? .white.opacity(0.82) : .white.opacity(0.26))
                                                .lineSpacing(2)
                                                .multilineTextAlignment(.center)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, isActive ? 3 : 0)
                                    .contentShape(Rectangle())
                                    .id(line.id)
                                    .onTapGesture {
                                        cancelResumeTask()
                                        isUserScrolling = false
                                        onTapLine(line.time)
                                        withAnimation(.easeInOut(duration: 0.25)) {
                                            proxy.scrollTo(line.id, anchor: .center)
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 64)
                        }
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 8)
                                .onChanged { _ in
                                    if !isUserScrolling {
                                        isUserScrolling = true
                                    }
                                    cancelResumeTask()
                                }
                                .onEnded { _ in
                                    scheduleResumeAutoScroll()
                                }
                        )
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0),
                                    .init(color: .black, location: 0.11),
                                    .init(color: .black, location: 0.89),
                                    .init(color: .clear, location: 1)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .onAppear {
                            if let targetId = activeLineId {
                                proxy.scrollTo(targetId, anchor: .center)
                            }
                        }
                        .onChange(of: lyricsIdentity) { _ in
                            cancelResumeTask()
                            isUserScrolling = false
                            if let targetId = activeLineId {
                                proxy.scrollTo(targetId, anchor: .center)
                            }
                        }
                        .onChange(of: activeIndex) { _ in
                            guard !isUserScrolling, let targetId = activeLineId else { return }
                            withAnimation(.easeInOut(duration: 0.3)) {
                                proxy.scrollTo(targetId, anchor: .center)
                            }
                        }
                        .onChange(of: scrollToActiveToken) { _ in
                            guard !isUserScrolling, let targetId = activeLineId else { return }
                            withAnimation(.easeInOut(duration: 0.3)) {
                                proxy.scrollTo(targetId, anchor: .center)
                            }
                        }

                        if isUserScrolling, let targetId = activeLineId {
                            Button {
                                cancelResumeTask()
                                isUserScrolling = false
                                withAnimation(.easeInOut(duration: 0.3)) {
                                    proxy.scrollTo(targetId, anchor: .center)
                                }
                            } label: {
                                Label(L10n.t("回到当前", "現在位置へ"), systemImage: "scope")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background {
                                        ZStack {
                                            Color.black.opacity(0.34)
                                            Rectangle().fill(.ultraThinMaterial)
                                        }
                                    }
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5)
                                    )
                                    .shadow(color: .black.opacity(0.42), radius: 12, y: 4)
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, 8)
                            .padding(.bottom, 14)
                            .transition(.opacity)
                        }
                    }
                    .animation(.easeInOut(duration: 0.2), value: isUserScrolling)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .onDisappear {
            cancelResumeTask()
        }
    }

    private func cancelResumeTask() {
        resumeAutoScrollTask?.cancel()
        resumeAutoScrollTask = nil
    }

    private func scheduleResumeAutoScroll() {
        cancelResumeTask()
        resumeAutoScrollTask = Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            isUserScrolling = false
            scrollToActiveToken &+= 1
        }
    }
}

struct PlayQueueSheet: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if player.queue.isEmpty {
                    EmptyStateView(
                        systemImage: "music.note.list",
                        title: L10n.t("播放队列为空", "再生キューは空です")
                    )
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { idx, track in
                        let isActiveRow = idx == player.currentIndex
                        Button {
                            player.playAt(index: idx)
                        } label: {
                            HStack(spacing: 10) {
                                if isActiveRow {
                                    Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(.accentColor)
                                        .frame(width: 24)
                                } else {
                                    Text("\(idx + 1)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundColor(.secondary)
                                        .frame(width: 24)
                                }
                                ArtworkImage(urlString: track.cover, size: 40, cornerRadius: 6)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .font(.body.weight(isActiveRow ? .semibold : .regular))
                                        .foregroundColor(isActiveRow ? .accentColor : .primary)
                                        .lineLimit(1)
                                    Text(track.displayArtist)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                PlatformBadge(platform: track.platform)
                                    .fixedSize()
                            }
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(isActiveRow ? Color.accentColor.opacity(0.08) : nil)
                    }
                    .onDelete { offsets in
                        player.removeFromQueue(at: offsets)
                    }
                }
            }
            .navigationTitle(L10n.t("播放队列 (\(player.queue.count))", "再生キュー (\(player.queue.count))"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("关闭", "閉じる")) { dismiss() }
                }
                ToolbarItem(placement: .destructiveAction) {
                    Button(L10n.t("清空", "消去")) {
                        player.stop()
                        dismiss()
                    }
                    .foregroundColor(.red)
                }
            }
        }
    }
}

struct QualitySelectorSheet: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(AudioQuality.allCases) { q in
                    let isSelected = player.activeQuality.lowercased() == q.rawValue
                    Button {
                        player.switchQuality(q.rawValue)
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            Text(q.displayName)
                                .font(.body.weight(isSelected ? .semibold : .regular))
                                .foregroundColor(isSelected ? .accentColor : .primary)
                            Spacer()
                            QualityBadge(text: q.shortBadge)
                                .fixedSize()
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundColor(.accentColor)
                            }
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(isSelected ? Color.accentColor.opacity(0.08) : nil)
                }
            }
            .navigationTitle(L10n.t("切换播放音质", "再生音質を変更"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("关闭", "閉じる")) { dismiss() }
                }
            }
        }
    }
}

struct SwitchSourceSheet: View {
    let track: TrackDto
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss
    @State private var candidates: [TrackDto] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if isLoading {
                    HStack {
                        Spacer()
                        ProgressView(L10n.t("正在全网匹配替代音源...", "代替音源を検索中..."))
                        Spacer()
                    }
                    .padding(.vertical, 20)
                    .listRowSeparator(.hidden)
                } else if let errorMessage = errorMessage {
                    EmptyStateView(
                        systemImage: "exclamationmark.triangle",
                        title: L10n.t("匹配失败", "検索に失敗しました"),
                        subtitle: errorMessage
                    )
                    .listRowSeparator(.hidden)
                } else if candidates.isEmpty {
                    EmptyStateView(
                        systemImage: "arrow.triangle.2.circlepath",
                        title: L10n.t("未找到可用的替代音源", "利用可能な代替音源が見つかりません")
                    )
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(Array(candidates.enumerated()), id: \.offset) { _, item in
                        Button {
                            player.switchToTrack(item)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkImage(urlString: item.cover, size: 46, cornerRadius: 6)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(.body.weight(.medium))
                                        .foregroundColor(.primary)
                                        .lineLimit(1)
                                    HStack(spacing: 6) {
                                        PlatformBadge(platform: item.platform)
                                            .fixedSize()
                                        Text(item.displayArtist)
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 4)
                            }
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle(L10n.t("切换音源", "音源を切り替え"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("关闭", "閉じる")) { dismiss() }
                }
            }
            .task(id: track.effectiveTrackKey) {
                isLoading = true
                errorMessage = nil
                candidates = []
                defer { isLoading = false }
                do {
                    let res = try await APIClient.shared.switchSource(
                        title: track.title,
                        artist: track.displayArtist,
                        excludePlatform: track.platform,
                        limit: 20
                    )
                    guard !Task.isCancelled else { return }
                    candidates = res.items
                } catch {
                    if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                        return
                    }
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}

struct TrackCommentsSheet: View {
    let track: TrackDto
    @Environment(\.dismiss) private var dismiss
    @State private var hotComments: [CommentItemDto] = []
    @State private var comments: [CommentItemDto] = []
    @State private var totalCount: Int?
    @State private var unsupportedReason: String?
    @State private var currentPage = 1
    @State private var hasMore = false
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var loadMoreError: String?
    @State private var seenCommentIds: Set<String> = []
    @State private var loadedTrackKey: String = ""
    @State private var loadGeneration = 0
    @State private var loadMoreTask: Task<Void, Never>?
    @State private var reloadToken = 0

    private let pageLimit = 20

    var body: some View {
        let taskKey = "\(track.effectiveTrackKey)#\(reloadToken)"
        NavigationStack {
            List {
                if isLoading {
                    HStack {
                        Spacer()
                        ProgressView(L10n.t("加载评论...", "コメントを読み込み中..."))
                        Spacer()
                    }
                    .padding(.vertical, 20)
                    .listRowSeparator(.hidden)
                } else if let reason = unsupportedReason, !reason.isEmpty {
                    EmptyStateView(
                        systemImage: "text.bubble",
                        title: L10n.t("暂不支持评论", "コメント非対応"),
                        subtitle: reason
                    )
                    .listRowSeparator(.hidden)
                } else if let errorMessage = errorMessage {
                    EmptyStateView(
                        systemImage: "exclamationmark.triangle",
                        title: L10n.t("加载失败", "読み込みに失敗しました"),
                        subtitle: errorMessage,
                        actionTitle: L10n.t("重试", "再試行")
                    ) {
                        reloadToken &+= 1
                    }
                    .listRowSeparator(.hidden)
                } else if hotComments.isEmpty && comments.isEmpty {
                    EmptyStateView(
                        systemImage: "text.bubble",
                        title: L10n.t("暂无评论", "コメントはありません")
                    )
                    .listRowSeparator(.hidden)
                } else {
                    if !hotComments.isEmpty {
                        Section(L10n.t("热门评论", "人気コメント")) {
                            ForEach(hotComments) { item in
                                commentRow(item)
                            }
                        }
                    }
                    Section(L10n.t("最新评论 (\(totalCount ?? comments.count))", "最新コメント (\(totalCount ?? comments.count))")) {
                        ForEach(comments) { item in
                            commentRow(item)
                        }

                        if isLoadingMore {
                            HStack {
                                Spacer()
                                ProgressView()
                                Spacer()
                            }
                            .padding(.vertical, 6)
                        } else if let loadMoreError = loadMoreError {
                            VStack(spacing: 6) {
                                Text(loadMoreError)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                    .multilineTextAlignment(.center)
                                Button(L10n.t("重试加载更多", "再読み込み")) {
                                    loadNextPage()
                                }
                                .font(.caption.weight(.medium))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        } else if hasMore {
                            Button(L10n.t("加载更多评论", "もっと読み込む")) {
                                loadNextPage()
                            }
                            .font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 4)
                            .onAppear {
                                loadNextPage()
                            }
                        }
                    }
                }
            }
            .navigationTitle(L10n.t("歌曲评论", "コメント"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.t("关闭", "閉じる")) { dismiss() }
                }
            }
            .task(id: taskKey) {
                await loadFirstPage()
            }
            .onDisappear {
                loadMoreTask?.cancel()
                loadMoreTask = nil
            }
        }
    }

    private func loadFirstPage() async {
        loadMoreTask?.cancel()
        loadMoreTask = nil
        loadGeneration &+= 1
        let generation = loadGeneration
        let requestKey = track.effectiveTrackKey
        loadedTrackKey = requestKey
        isLoading = true
        isLoadingMore = false
        errorMessage = nil
        loadMoreError = nil
        unsupportedReason = nil
        hotComments = []
        comments = []
        seenCommentIds = []
        totalCount = nil
        currentPage = 1
        hasMore = false

        defer {
            if loadGeneration == generation {
                isLoading = false
            }
        }
        do {
            let res = try await APIClient.shared.fetchComments(
                platform: track.platform ?? "netease",
                songId: track.effectiveSongId,
                page: 1,
                limit: pageLimit
            )
            guard !Task.isCancelled, loadGeneration == generation, loadedTrackKey == requestKey else { return }
            unsupportedReason = res.unsupportedReason
            totalCount = res.total
            hotComments = res.hotComments
            var unique: [CommentItemDto] = []
            var seen = Set<String>()
            for item in res.comments where seen.insert(item.commentId).inserted {
                unique.append(item)
            }
            comments = unique
            seenCommentIds = seen
            currentPage = res.page ?? 1
            hasMore = res.hasMore ?? (res.comments.count >= pageLimit)
        } catch {
            if isCancelledError(error) { return }
            guard loadGeneration == generation, loadedTrackKey == requestKey else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func loadNextPage() {
        guard !isLoading, !isLoadingMore, hasMore else { return }
        let generation = loadGeneration
        let requestKey = loadedTrackKey
        let nextPage = currentPage + 1
        let platform = track.platform ?? "netease"
        let songId = track.effectiveSongId
        let limit = pageLimit
        isLoadingMore = true
        loadMoreError = nil

        loadMoreTask?.cancel()
        loadMoreTask = Task {
            defer {
                if loadGeneration == generation, loadedTrackKey == requestKey {
                    isLoadingMore = false
                }
            }
            do {
                let res = try await APIClient.shared.fetchComments(
                    platform: platform,
                    songId: songId,
                    page: nextPage,
                    limit: limit
                )
                guard !Task.isCancelled, loadGeneration == generation, loadedTrackKey == requestKey else { return }
                var added = 0
                for item in res.comments where seenCommentIds.insert(item.commentId).inserted {
                    comments.append(item)
                    added += 1
                }
                if let total = res.total {
                    totalCount = total
                }
                currentPage = res.page ?? nextPage
                if res.comments.isEmpty {
                    hasMore = false
                } else {
                    hasMore = res.hasMore ?? (added > 0 && res.comments.count >= limit)
                }
            } catch {
                if isCancelledError(error) { return }
                guard loadGeneration == generation, loadedTrackKey == requestKey else { return }
                loadMoreError = error.localizedDescription
            }
        }
    }

    private func isCancelledError(_ error: Error) -> Bool {
        Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    private func commentRow(_ item: CommentItemDto) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ArtworkImage(urlString: item.avatarUrl, size: 28, cornerRadius: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.nickname ?? L10n.t("匿名用户", "匿名ユーザー"))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    if let t = item.timeDisplay, !t.isEmpty {
                        Text(t)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let likes = item.likedCount {
                    HStack(spacing: 3) {
                        Image(systemName: "hand.thumbsup")
                            .font(.system(size: 10))
                        Text("\(likes)")
                            .font(.caption2.monospacedDigit())
                    }
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(Capsule())
                    .fixedSize()
                }
            }
            Text(item.content ?? "")
                .font(.subheadline)
                .lineSpacing(2)
        }
        .padding(.vertical, 4)
    }
}
