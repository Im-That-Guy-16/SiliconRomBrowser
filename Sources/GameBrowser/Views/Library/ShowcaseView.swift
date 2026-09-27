import SwiftUI

/// Full-bleed featured game with a shelf of covers underneath. Left/right arrows move through the list.
struct ShowcaseView: View {
    @EnvironmentObject private var store: LibraryStore
    let games: [LibraryGame]

    private var currentIndex: Int {
        games.firstIndex { $0.id == store.selectedGameID } ?? 0
    }

    var body: some View {
        let index = currentIndex
        let game = games[index]

        VStack(spacing: 0) {
            FeaturedGamePanel(
                game: game,
                index: index,
                count: games.count,
                previous: { move(by: -1) },
                next: { move(by: 1) }
            )
            .id(game.id)
            .transition(.opacity)

            shelf(selectedIndex: index)
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) {
            move(by: -1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            move(by: 1)
            return .handled
        }
        .onKeyPress(.return) {
            store.play(game)
            return .handled
        }
        .onAppear {
            if store.selectedGameID == nil || !games.contains(where: { $0.id == store.selectedGameID }) {
                store.selectedGameID = games.first?.id
            }
        }
    }

    private func move(by offset: Int) {
        guard !games.isEmpty else { return }
        let next = (currentIndex + offset + games.count) % games.count
        withAnimation(.easeInOut(duration: 0.2)) {
            store.selectedGameID = games[next].id
        }
    }

    private func shelf(selectedIndex: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(Array(games.enumerated()), id: \.element.id) { offset, game in
                        let isSelected = offset == selectedIndex
                        // Every cover is 100pt tall; its width follows the box art's shape.
                        GameCover(game: game, maxWidth: 160, maxHeight: 100, reservesBox: false, style: .selectable(isSelected: isSelected, cornerRadius: 6))
                            .scaleEffect(isSelected ? 1.06 : 1)
                            .opacity(isSelected ? 1 : 0.72)
                            .id(game.id)
                            .onTapGesture {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    store.selectedGameID = game.id
                                }
                            }
                            .onTapGesture(count: 2) {
                                store.play(game)
                            }
                            .help(game.displayTitle)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .frame(height: 124)
            .background(Color.black.opacity(0.92))
            .onChange(of: selectedIndex) { _, _ in
                withAnimation {
                    proxy.scrollTo(store.selectedGameID, anchor: .center)
                }
            }
            .onAppear {
                proxy.scrollTo(store.selectedGameID, anchor: .center)
            }
        }
    }
}

/// Header card for a platform in grid view: console photo, logo, maker and years.
struct PlatformBanner: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var router: SheetRouter
    let platform: Platform

    var body: some View {
        let info = store.platformInfo[platform.id]
        let isFetching = store.fetchingPlatformInfo.contains(platform.id)

        ZStack(alignment: .leading) {
            if let fanart = info?.fanartURL {
                ArtworkImage(url: fanart, contentMode: .fill, maxPixel: 1600) { Color.black }
                    .frame(height: 150)
                    .clipped()
                    .overlay(LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0.35)], startPoint: .leading, endPoint: .trailing))
            } else {
                LinearGradient(colors: [Color(white: 0.16), Color(white: 0.06)], startPoint: .leading, endPoint: .trailing)
            }

            HStack(spacing: 22) {
                if let logo = info?.wheelURL {
                    ArtworkImage(url: logo, contentMode: .fit, maxPixel: 700) {
                        EmptyView()
                    }
                    .frame(width: 220, height: 90)
                    // Some wheel logos are dark artwork; a soft light halo keeps them readable on the dark banner.
                    .shadow(color: .white.opacity(0.35), radius: 8)
                } else {
                    Text(platform.name)
                        .font(.system(size: 34, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        ForEach([info?.company, info?.yearsText, info?.type, info?.mediaType].compactMap { $0 }, id: \.self) { value in
                            Text(value)
                                .font(.caption.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.white.opacity(0.14), in: Capsule())
                        }
                    }
                    Text(info?.summary ?? (isFetching ? "Fetching platform info…" : "No platform info yet."))
                        .font(.callout)
                        .lineLimit(3)
                        .foregroundStyle(.white.opacity(0.82))
                    HStack {
                        let platformGames = store.games.filter { $0.platformID == platform.id }
                        Text("\(platformGames.count) games • \(ByteCountFormatter.string(fromByteCount: Int64(platformGames.reduce(0) { $0 + $1.totalSize }), countStyle: .file))")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                        Button(info == nil ? "Fetch Platform Info" : "More…") {
                            if info == nil {
                                store.fetchPlatformInfo(platform)
                            } else {
                                router.sheet = .platformInfo(platform)
                            }
                        }
                        .buttonStyle(.link)
                        .disabled(isFetching)
                    }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)

                if let photo = info?.photoURL {
                    ArtworkImage(url: photo, contentMode: .fit, maxPixel: 600) { EmptyView() }
                        .frame(width: 200, height: 120)
                        .shadow(color: .black.opacity(0.5), radius: 14, y: 8)
                }
            }
            .padding(.horizontal, 24)
        }
        .frame(height: 150)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .environment(\.colorScheme, .dark)
        .task(id: platform.id) {
            if info == nil && store.hasScreenScraperAccount {
                store.fetchPlatformInfo(platform)
            }
        }
    }
}
