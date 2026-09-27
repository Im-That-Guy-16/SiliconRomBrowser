import AVKit
import SwiftUI

/// Plays ScreenScraper's gameplay video. The stored URL has no account details, so the file is fetched through the client first.
struct VideoPreviewSheet: View {
    let title: String
    let remoteURL: URL
    let download: (URL) async throws -> Data
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            ZStack {
                Color.black
                if let player {
                    VideoPlayer(player: player)
                } else if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.white.opacity(0.8))
                        .padding()
                } else {
                    ProgressView("Loading video…")
                        .tint(.white)
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 854, height: 480)
        }
        .task {
            await load()
        }
        .onDisappear {
            player?.pause()
        }
    }

    private func load() async {
        let local = FileManager.default.temporaryDirectory
            .appendingPathComponent("GameBrowserVideos", isDirectory: true)
            .appendingPathComponent("\(Slug.make(remoteURL.absoluteString)).mp4")
        do {
            if !FileManager.default.fileExists(atPath: local.path) {
                let data = try await download(remoteURL)
                try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: local, options: .atomic)
            }
            let player = AVPlayer(url: local)
            self.player = player
            player.play()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
