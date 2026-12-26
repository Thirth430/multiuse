import Foundation
import JellyfinAPI
import Observation
import Security
import UIKit

struct JellyfinLibraryEntry: Identifiable, Equatable {
    let id: String
    let title: String
    let creator: String
    let kind: MediaKind
    let isAlbum: Bool
    let isArtist: Bool
    let isPlaylist: Bool
    let isCollection: Bool
    let gameSystem: String?
    let container: String?
    let pathExtension: String?
    let overview: String
    let durationSeconds: Double
    let resumeSeconds: Double
    var readingProgression: Double
    var lastReadAt: Date?
    let lastPlayedAt: Date?
    let dateAdded: Date?
    var isFavorite: Bool
    let isPlayable: Bool
    let imageURL: URL?

    var readableBookExtension: String? {
        guard kind == .book else { return nil }
        let metadata = [pathExtension, container].compactMap { $0?.lowercased() }
        for value in metadata {
            if let supportedExtension = value.split(separator: ",")
                .map({ String($0).trimmingCharacters(in: .whitespacesAndNewlines) })
                .first(where: { ["epub", "cbz", "cbr", "rar"].contains($0) }) {
                return supportedExtension == "rar" ? "cbr" : supportedExtension
            }
        }
        return nil
    }
}

struct JellyEmuGameConfiguration: Sendable {
    let itemID: String
    let userID: String
    let accessToken: String
    let playURL: URL
}

struct JellyfinPlaybackSession: Sendable {
    let itemID: String
    let mediaSourceID: String?
    let playSessionID: String?
    let streamURL: URL
}

struct JellyfinCachedBook: Identifiable {
    let item: MediaLibraryRecord
    let fileURL: URL
    let persistenceKey: String

    var id: String { item.id }
}

@MainActor
@Observable
final class JellyfinProvider {
    var serverAddress = ""
    var username = ""
    var password = ""
    private(set) var entries: [JellyfinLibraryEntry] = []
    private(set) var connectedServerName: String?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var favoriteUpdatingIDs: Set<String> = []
    private(set) var bookDownloadIDs: Set<String> = []
    private(set) var artworkCachePartition = "signed-out"

    @ObservationIgnored private var client: JellyfinClient?
    @ObservationIgnored private var userID: String?
    @ObservationIgnored private var accessToken: String?
    @ObservationIgnored private let credentialStore = JellyfinCredentialStore()
    @ObservationIgnored private var libraryRefreshGeneration = 0
    @ObservationIgnored private var loadingOperationIDs = Set<UUID>()

    var isConnected: Bool { client != nil }
    func restoreConnection() async {
        guard !isConnected else { return }
        guard let credentials = credentialStore.load() else { return }
        serverAddress = credentials.serverURL
        username = credentials.username
        userID = credentials.userID
        accessToken = credentials.accessToken
        artworkCachePartition = "\(credentials.serverURL)|\(credentials.userID)"
        client = makeClient(urlString: credentials.serverURL, token: credentials.accessToken)
        connectedServerName = URL(string: credentials.serverURL)?.host
        await refreshLibrary()
    }

    func connect() async {
        errorMessage = nil
        guard let url = normalizedServerURL(serverAddress) else {
            errorMessage = "Enter a valid Jellyfin server URL, including http:// or https://."
            return
        }
        serverAddress = url.absoluteString
        guard !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !password.isEmpty else {
            errorMessage = "Enter your Jellyfin username and password."
            return
        }

        let loadingOperationID = beginLoadingOperation()
        defer { endLoadingOperation(loadingOperationID) }
        do {
            let client = makeClient(url: url, token: nil)
            let authentication = try await client.signIn(
                username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                password: password
            )
            guard let token = authentication.accessToken,
                  let userID = authentication.user?.id else {
                throw JellyfinProviderError.incompleteAuthentication
            }

            let credentials = JellyfinCredentials(
                serverURL: url.absoluteString,
                username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                userID: userID,
                accessToken: token
            )
            try credentialStore.save(credentials)
            self.client = client
            self.userID = userID
            self.accessToken = token
            artworkCachePartition = "\(url.absoluteString)|\(userID)"
            self.connectedServerName = authentication.user?.serverName ?? url.host
            self.password = ""
            await refreshLibrary()
        } catch {
            errorMessage = "Could not connect to Jellyfin: \(error.localizedDescription)"
        }
    }

    func refreshLibrary() async {
        guard let client, let userID else { return }
        libraryRefreshGeneration += 1
        let requestGeneration = libraryRefreshGeneration
        let loadingOperationID = beginLoadingOperation()
        errorMessage = nil
        defer { endLoadingOperation(loadingOperationID) }

        do {
            let pageSize = 200
            var startIndex = 0
            var serverItems: [BaseItemDto] = []
            var seenItemIDs = Set<String>()
            while true {
                let parameters = Paths.GetItemsParameters(
                    userID: userID,
                    startIndex: startIndex,
                    limit: pageSize,
                    isRecursive: true,
                    fields: [.tags, .path],
                    includeItemTypes: [.audio, .audioBook, .book, .boxSet, .episode, .movie, .musicAlbum, .musicArtist, .playlist, .video],
                    enableUserData: true,
                    imageTypeLimit: 1,
                    enableImageTypes: [.primary],
                    enableTotalRecordCount: true,
                    enableImages: true
                )
                let response = try await client.send(Paths.getItems(parameters: parameters))
                guard requestGeneration == libraryRefreshGeneration, !Task.isCancelled else { return }
                let page = response.value.items ?? []
                let previousItemCount = serverItems.count
                for item in page {
                    if let id = item.id, seenItemIDs.insert(id).inserted {
                        serverItems.append(item)
                    }
                }
                startIndex += page.count

                // Some reverse proxies ignore StartIndex and repeat the first full page.
                // Stop when the response contains no new identified items instead of looping forever.
                guard serverItems.count > previousItemCount else { break }

                guard page.count == pageSize,
                      response.value.totalRecordCount.map({ startIndex < $0 }) ?? true else { break }
            }

            guard requestGeneration == libraryRefreshGeneration, !Task.isCancelled else { return }
            entries = serverItems.compactMap { mapEntry($0, serverURL: client.configuration.url) }
        } catch {
            guard requestGeneration == libraryRefreshGeneration else { return }
            errorMessage = "Could not load items from Jellyfin: \(error.localizedDescription)"
        }
    }

    func mapEntry(_ item: BaseItemDto, serverURL: URL) -> JellyfinLibraryEntry? {
        guard let id = item.id, let title = item.name, let kind = mediaKind(for: item) else { return nil }
        let creator = item.albumArtist
            ?? item.artists?.joined(separator: ", ")
            ?? item.seriesName
            ?? item.album
            ?? ""
        let gameSystem = kind == .game
            ? item.tags?.first { $0.caseInsensitiveCompare("JellyEmu") != .orderedSame }
            : nil
        return JellyfinLibraryEntry(
            id: id,
            title: title,
            creator: creator,
            kind: kind,
            isAlbum: item.type == .musicAlbum,
            isArtist: item.type == .musicArtist,
            isPlaylist: item.type == .playlist,
            isCollection: item.type == .boxSet,
            gameSystem: gameSystem,
            container: item.container,
            pathExtension: item.path.map { URL(fileURLWithPath: $0).pathExtension.lowercased() },
            overview: item.overview ?? "",
            durationSeconds: Double(item.runTimeTicks ?? 0) / 10_000_000,
            resumeSeconds: Double(item.userData?.playbackPositionTicks ?? 0) / 10_000_000,
            readingProgression: readingProgression(for: id, kind: kind),
            lastReadAt: lastReadAt(for: id, kind: kind),
            lastPlayedAt: item.userData?.lastPlayedDate,
            dateAdded: item.dateCreated,
            isFavorite: item.userData?.isFavorite ?? false,
            isPlayable: kind == .game || (item.type.map {
                [BaseItemKind.audio, .episode, .movie, .musicVideo, .video].contains($0)
            } ?? false),
            imageURL: imageURL(for: item, serverURL: serverURL)
        )
    }

    func items(in collection: JellyfinLibraryEntry) async throws -> [JellyfinLibraryEntry] {
        guard collection.isCollection, let client, let userID else {
            throw JellyfinProviderError.playbackUnavailable
        }
        let accountPartition = artworkCachePartition
        let pageSize = 200
        var startIndex = 0
        var items: [JellyfinLibraryEntry] = []
        var seenIDs = Set<String>()
        while true {
            guard accountPartition == artworkCachePartition, !Task.isCancelled else {
                throw JellyfinProviderError.connectionChanged
            }
            let parameters = Paths.GetItemsParameters(
                userID: userID,
                startIndex: startIndex,
                limit: pageSize,
                isRecursive: false,
                parentID: collection.id,
                fields: [.tags, .path],
                includeItemTypes: [.episode, .movie, .musicVideo, .video],
                enableUserData: true,
                imageTypeLimit: 1,
                enableImageTypes: [.primary],
                enableTotalRecordCount: true,
                enableImages: true
            )
            let response = try await client.send(Paths.getItems(parameters: parameters))
            guard accountPartition == artworkCachePartition, !Task.isCancelled else {
                throw JellyfinProviderError.connectionChanged
            }
            let page = response.value.items ?? []
            let oldCount = items.count
            for item in page {
                guard let id = item.id, seenIDs.insert(id).inserted,
                      let mapped = mapEntry(item, serverURL: client.configuration.url) else { continue }
                items.append(mapped)
            }
            startIndex += page.count
            guard items.count > oldCount else { break }
            guard page.count == pageSize,
                  response.value.totalRecordCount.map({ startIndex < $0 }) ?? true else { break }
        }
        return items
    }
    func tracks(in album: JellyfinLibraryEntry) async throws -> [JellyfinLibraryEntry] {
        guard (album.isAlbum || album.isPlaylist), let client, let userID else {
            throw JellyfinProviderError.playbackUnavailable
        }

        let pageSize = 200
        var startIndex = 0
        var tracks: [JellyfinLibraryEntry] = []
        var seenTrackIDs = Set<String>()
        while true {
            let parameters = Paths.GetItemsParameters(
                userID: userID,
                startIndex: startIndex,
                limit: pageSize,
                isRecursive: true,
                parentID: album.id,
                fields: [.tags],
                includeItemTypes: [.audio],
                enableUserData: true,
                imageTypeLimit: 1,
                enableImageTypes: [.primary],
                enableTotalRecordCount: true,
                enableImages: true
            )
            let result: BaseItemDtoQueryResult
            if album.isPlaylist {
                let playlistParameters = Paths.GetPlaylistItemsParameters(
                    userID: userID,
                    startIndex: startIndex,
                    limit: pageSize,
                    fields: [.tags],
                    enableImages: true,
                    enableUserData: true,
                    imageTypeLimit: 1,
                    enableImageTypes: [.primary]
                )
                let response = try await client.send(Paths.getPlaylistItems(playlistID: album.id, parameters: playlistParameters))
                result = response.value
            } else {
                let response = try await client.send(Paths.getItems(parameters: parameters))
                result = response.value
            }
            let page = result.items ?? []
            let mappedPage = page.compactMap { item in
                guard let id = item.id, let title = item.name else { return nil }
                return JellyfinLibraryEntry(
                    id: id,
                    title: title,
                    creator: item.albumArtist ?? item.artists?.joined(separator: ", ") ?? album.creator,
                    kind: .music,
                    isAlbum: false,
                    isArtist: false,
                    isPlaylist: false,
                    isCollection: false,
                    gameSystem: nil,
                    container: item.container,
                    pathExtension: item.path.map { URL(fileURLWithPath: $0).pathExtension.lowercased() },
                    overview: item.overview ?? "",
                    durationSeconds: Double(item.runTimeTicks ?? 0) / 10_000_000,
                    resumeSeconds: Double(item.userData?.playbackPositionTicks ?? 0) / 10_000_000,
                    readingProgression: 0,
                    lastReadAt: nil,
                    lastPlayedAt: item.userData?.lastPlayedDate,
                    dateAdded: item.dateCreated,
                    isFavorite: item.userData?.isFavorite ?? false,
                    isPlayable: true,
                    imageURL: imageURL(for: item, serverURL: client.configuration.url)
                )
            }
            let newTracks = mappedPage.filter { seenTrackIDs.insert($0.id).inserted }
            tracks.append(contentsOf: newTracks)
            startIndex += page.count
            guard !newTracks.isEmpty else { break }
            guard page.count == pageSize,
                  result.totalRecordCount.map({ startIndex < $0 }) ?? true else { break }
        }
        return tracks
    }

    func albums(for artist: JellyfinLibraryEntry) async throws -> [JellyfinLibraryEntry] {
        guard artist.isArtist, let client, let userID else {
            throw JellyfinProviderError.playbackUnavailable
        }

        let pageSize = 200
        var startIndex = 0
        var albums: [JellyfinLibraryEntry] = []
        var seenAlbumIDs = Set<String>()
        while true {
            let parameters = Paths.GetItemsParameters(
                userID: userID,
                startIndex: startIndex,
                limit: pageSize,
                isRecursive: true,
                parentID: artist.id,
                fields: [.tags],
                includeItemTypes: [.musicAlbum],
                enableUserData: true,
                imageTypeLimit: 1,
                enableImageTypes: [.primary],
                enableTotalRecordCount: true,
                enableImages: true
            )
            let response = try await client.send(Paths.getItems(parameters: parameters))
            let page = response.value.items ?? []
            let mappedPage = page.compactMap { item in
                guard let id = item.id, let title = item.name else { return nil }
                return JellyfinLibraryEntry(
                    id: id,
                    title: title,
                    creator: item.albumArtist ?? artist.title,
                    kind: .music,
                    isAlbum: true,
                    isArtist: false,
                    isPlaylist: false,
                    isCollection: false,
                    gameSystem: nil,
                    container: item.container,
                    pathExtension: item.path.map { URL(fileURLWithPath: $0).pathExtension.lowercased() },
                    overview: item.overview ?? "",
                    durationSeconds: Double(item.runTimeTicks ?? 0) / 10_000_000,
                    resumeSeconds: Double(item.userData?.playbackPositionTicks ?? 0) / 10_000_000,
                    readingProgression: 0,
                    lastReadAt: nil,
                    lastPlayedAt: item.userData?.lastPlayedDate,
                    dateAdded: item.dateCreated,
                    isFavorite: item.userData?.isFavorite ?? false,
                    isPlayable: false,
                    imageURL: imageURL(for: item, serverURL: client.configuration.url)
                )
            }
            let newAlbums = mappedPage.filter { seenAlbumIDs.insert($0.id).inserted }
            albums.append(contentsOf: newAlbums)
            startIndex += page.count
            guard !newAlbums.isEmpty else { break }
            guard page.count == pageSize,
                  response.value.totalRecordCount.map({ startIndex < $0 }) ?? true else { break }
        }
        return albums
    }

    func disconnect() async {
        libraryRefreshGeneration += 1
        let clientToSignOut = client
        client = nil
        userID = nil
        accessToken = nil
        artworkCachePartition = "signed-out"
        connectedServerName = nil
        entries = []
        loadingOperationIDs.removeAll()
        isLoading = false
        favoriteUpdatingIDs = []
        errorMessage = nil
        credentialStore.remove()
        if let clientToSignOut { try? await clientToSignOut.signOut() }
    }

    func setFavorite(itemID: String, isFavorite: Bool) async {
        guard let client, let userID else {
            errorMessage = "Reconnect to Jellyfin before changing favorites."
            return
        }
        guard !favoriteUpdatingIDs.contains(itemID) else { return }
        favoriteUpdatingIDs.insert(itemID)
        defer { favoriteUpdatingIDs.remove(itemID) }

        do {
            if isFavorite {
                _ = try await client.send(Paths.markFavoriteItem(itemID: itemID, userID: userID))
            } else {
                _ = try await client.send(Paths.unmarkFavoriteItem(itemID: itemID, userID: userID))
            }
            if let index = entries.firstIndex(where: { $0.id == itemID }) {
                entries[index].isFavorite = isFavorite
            }
            errorMessage = nil
        } catch {
            errorMessage = "Could not update the Jellyfin favorite: \(error.localizedDescription)"
        }
    }

    func preparePlayback(for item: JellyfinLibraryEntry) async throws -> JellyfinPlaybackSession {
        guard item.isPlayable, let client, let userID else {
            throw JellyfinProviderError.playbackUnavailable
        }
        let loadingOperationID = beginLoadingOperation()
        errorMessage = nil
        defer { endLoadingOperation(loadingOperationID) }
        let playbackInfoRequest = Paths.getPostedPlaybackInfo(
            itemID: item.id,
            parameters: .init(userID: userID),
            PlaybackInfoDto(
                allowAudioStreamCopy: true,
                allowVideoStreamCopy: true,
                deviceProfile: iosDeviceProfile,
                enableDirectPlay: true,
                enableDirectStream: true,
                enableTranscoding: true,
                maxAudioChannels: 2,
                userID: userID
            )
        )
        let playbackInfo = try await client.send(playbackInfoRequest).value
        guard let mediaSource = playbackInfo.mediaSources?.first else {
            throw JellyfinProviderError.noMediaSource
        }

        let directStreamURL: URL?
        if item.kind == .video {
            directStreamURL = client.url(
                with: Paths.getVideoStream(
                    itemID: item.id,
                    parameters: .init(
                        playSessionID: playbackInfo.playSessionID,
                        mediaSourceID: mediaSource.id,
                        deviceID: client.configuration.deviceID
                    )
                ),
                queryAPIKey: true
            )
        } else {
            directStreamURL = client.url(
                with: Paths.getAudioStream(
                    itemID: item.id,
                    parameters: .init(
                        playSessionID: playbackInfo.playSessionID,
                        mediaSourceID: mediaSource.id,
                        deviceID: client.configuration.deviceID
                    )
                ),
                queryAPIKey: true
            )
        }
        let needsTranscoding = mediaSource.isSupportsDirectPlay == false
            && mediaSource.isSupportsDirectStream == false
        let streamURL: URL?
        if needsTranscoding {
            guard let transcodingURL = mediaSource.transcodingURL.flatMap({
                normalizedTranscodingURL($0, serverURL: client.configuration.url)
            }) else {
                throw JellyfinProviderError.transcodingUnavailable
            }
            streamURL = transcodingURL
        } else {
            streamURL = directStreamURL
        }
        guard let streamURL else {
            throw JellyfinProviderError.invalidStreamURL
        }
        return JellyfinPlaybackSession(
            itemID: item.id,
            mediaSourceID: mediaSource.id,
            playSessionID: playbackInfo.playSessionID,
            streamURL: streamURL
        )
    }

    private func beginLoadingOperation() -> UUID {
        let operationID = UUID()
        loadingOperationIDs.insert(operationID)
        isLoading = true
        return operationID
    }

    private func endLoadingOperation(_ operationID: UUID) {
        loadingOperationIDs.remove(operationID)
        isLoading = !loadingOperationIDs.isEmpty
    }

    func gamePlayerConfiguration(for item: JellyfinLibraryEntry) -> JellyEmuGameConfiguration? {
        guard item.kind == .game,
              let userID,
              let accessToken,
              let serverURL = normalizedServerURL(serverAddress),
              var components = URLComponents(url: serverURL, resolvingAgainstBaseURL: false) else { return nil }

        let basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.path = "/" + [basePath, "jellyemu", "play", item.id].filter { !$0.isEmpty }.joined(separator: "/")
        components.queryItems = [URLQueryItem(name: "userId", value: userID)]
        guard let playURL = components.url else { return nil }
        return JellyEmuGameConfiguration(itemID: item.id, userID: userID, accessToken: accessToken, playURL: playURL)
    }

    func cacheBookForReading(_ entry: JellyfinLibraryEntry) async throws -> JellyfinCachedBook {
        guard entry.kind == .book, let fileExtension = entry.readableBookExtension else {
            throw JellyfinProviderError.bookFormatUnavailable
        }
        guard let client, let userID else { throw JellyfinProviderError.serverDisconnected }
        guard !bookDownloadIDs.contains(entry.id) else { throw JellyfinProviderError.bookDownloadInProgress }
        bookDownloadIDs.insert(entry.id)
        defer { bookDownloadIDs.remove(entry.id) }

        let accountPartition = artworkCachePartition
        let fileManager = FileManager.default
        let directory = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("UnifiedMedia/JellyfinBooks", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try JellyfinBookCacheProtection.apply(to: directory, fileManager: fileManager)
        let safeID = entry.id.unicodeScalars.map { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" ? String(scalar) : "_"
        }.joined()
        let fileName = "\(cacheIdentifier(accountPartition))-\(safeID).\(fileExtension)"
        let destination = directory.appendingPathComponent(fileName)
        let maximumBookSize: Int64 = 500 * 1_024 * 1_024

        if let attributes = try? fileManager.attributesOfItem(atPath: destination.path),
           let size = attributes[.size] as? NSNumber,
           size.int64Value > 0, size.int64Value <= maximumBookSize {
            try JellyfinBookCacheProtection.apply(to: destination, fileManager: fileManager)
            return makeCachedBook(entry, fileName: fileName, fileExtension: fileExtension, fileURL: destination, userID: userID)
        }
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }

        let sizeLimitDelegate = SizeLimitedDownloadDelegate(maximumBytes: maximumBookSize)
        let downloadedURL: URL
        do {
            let response = try await client.download(
                for: Paths.getDownload(itemID: entry.id),
                delegate: sizeLimitDelegate
            )
            downloadedURL = response.value
        } catch {
            if sizeLimitDelegate.didExceedLimit { throw JellyfinProviderError.bookTooLarge }
            throw error
        }
        defer { try? fileManager.removeItem(at: downloadedURL) }
        guard accountPartition == artworkCachePartition, !Task.isCancelled else {
            throw JellyfinProviderError.connectionChanged
        }
        let attributes = try fileManager.attributesOfItem(atPath: downloadedURL.path)
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else { throw JellyfinProviderError.emptyBookDownload }
        guard size <= maximumBookSize, !sizeLimitDelegate.didExceedLimit else {
            throw JellyfinProviderError.bookTooLarge
        }
        try fileManager.moveItem(at: downloadedURL, to: destination)
        try JellyfinBookCacheProtection.apply(to: destination, fileManager: fileManager)

        return makeCachedBook(entry, fileName: fileName, fileExtension: fileExtension, fileURL: destination, userID: userID)
    }

    func setBookReadingProgress(itemID: String, progression: Double) {
        guard progression.isFinite else { return }
        let boundedProgress = min(max(progression, 0), 1)
        UserDefaults.standard.set(boundedProgress, forKey: "\(readerStateKey(itemID)).progression")
        let lastReadAt = Date.now
        UserDefaults.standard.set(lastReadAt, forKey: "\(readerStateKey(itemID)).lastOpenedAt")
        guard let index = entries.firstIndex(where: { $0.id == itemID && $0.kind == .book }) else { return }
        entries[index].readingProgression = boundedProgress
        entries[index].lastReadAt = lastReadAt
    }

    private func readingProgression(for itemID: String, kind: MediaKind) -> Double {
        guard kind == .book else { return 0 }
        return UserDefaults.standard.double(forKey: "\(readerStateKey(itemID)).progression")
    }

    private func lastReadAt(for itemID: String, kind: MediaKind) -> Date? {
        guard kind == .book else { return nil }
        return UserDefaults.standard.object(forKey: "\(readerStateKey(itemID)).lastOpenedAt") as? Date
    }

    private func readerStateKey(_ itemID: String) -> String {
        "\(client?.configuration.url.absoluteString ?? "")|\(userID ?? "")|\(itemID)"
    }

    private func makeCachedBook(
        _ entry: JellyfinLibraryEntry,
        fileName: String,
        fileExtension: String,
        fileURL: URL,
        userID: String
    ) -> JellyfinCachedBook {
        let item = MediaLibraryRecord(
            id: "jellyfin-book:\(entry.id)",
            providerID: entry.id,
            origin: "Jellyfin",
            kind: .book,
            title: entry.title,
            creator: entry.creator,
            fileName: fileName,
            fileExtension: fileExtension,
            addedAt: entry.dateAdded ?? .now
        )
        return JellyfinCachedBook(
            item: item,
            fileURL: fileURL,
            persistenceKey: readerStateKey(entry.id)
        )
    }

    private func cacheIdentifier(_ value: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }

    func artworkData(for url: URL) async -> Data? {
        guard let client, let accessToken, userID != nil,
              isSameServerOrigin(url, as: client.configuration.url) else { return nil }
        let configuration = client.configuration
        let fields = [
            "DeviceId=\(configuration.deviceID)",
            "Device=\(configuration.deviceName)",
            "Client=\(configuration.client)",
            "Version=\(configuration.version)",
            "Token=\(accessToken)",
        ]
        let authorization = "MediaBrowser \(fields.joined(separator: ", "))"
        return await ArtworkDataCache.shared.data(
            for: url,
            authorizationHeader: authorization,
            cachePartition: artworkCachePartition
        )
    }

    func reportPlaybackStarted(_ session: JellyfinPlaybackSession, positionSeconds: Double) async {
        guard let client else { return }
        let body = playbackState(session, positionSeconds: positionSeconds, isPaused: false)
        try? await client.send(Paths.reportPlaybackStart(body))
    }

    func reportPlaybackProgress(_ session: JellyfinPlaybackSession, positionSeconds: Double, isPaused: Bool) async {
        guard let client else { return }
        let body = playbackState(session, positionSeconds: positionSeconds, isPaused: isPaused)
        try? await client.send(Paths.reportPlaybackProgress(body))
    }

    func reportPlaybackStopped(_ session: JellyfinPlaybackSession, positionSeconds: Double) async {
        guard let client else { return }
        let body = PlaybackStopInfo(
            itemID: session.itemID,
            mediaSourceID: session.mediaSourceID,
            playSessionID: session.playSessionID,
            positionTicks: positionTicks(positionSeconds)
        )
        try? await client.send(Paths.reportPlaybackStopped(body))
    }

    func handlePlaybackFailure(_ error: Error) {
        errorMessage = "Could not start server playback: \(error.localizedDescription)"
    }

    private func playbackState(
        _ session: JellyfinPlaybackSession,
        positionSeconds: Double,
        isPaused: Bool
    ) -> PlaybackStateInfo {
        PlaybackStateInfo(
            canSeek: true,
            isPaused: isPaused,
            itemID: session.itemID,
            mediaSourceID: session.mediaSourceID,
            playSessionID: session.playSessionID,
            positionTicks: positionTicks(positionSeconds)
        )
    }

    private func positionTicks(_ seconds: Double) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int(min(seconds, 86_400 * 365) * 10_000_000)
    }

    private func makeClient(urlString: String, token: String?) -> JellyfinClient? {
        guard let url = normalizedServerURL(urlString) else { return nil }
        return makeClient(url: url, token: token)
    }

    private func makeClient(url: URL, token: String?) -> JellyfinClient {
        let deviceIDKey = "jellyfin.deviceID"
        let deviceID = UserDefaults.standard.string(forKey: deviceIDKey) ?? {
            let value = UUID().uuidString
            UserDefaults.standard.set(value, forKey: deviceIDKey)
            return value
        }()
        let configuration = JellyfinClient.Configuration(
            url: url,
            accessToken: token,
            client: "Unified Media",
            deviceName: UIDevice.current.name,
            deviceID: deviceID,
            version: "1.0"
        )
        return JellyfinClient(configuration: configuration)
    }

    private func normalizedServerURL(_ rawValue: String) -> URL? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              components.host != nil else { return nil }
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        let basePath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.path = basePath.isEmpty ? "" : "/\(basePath)"
        return components.url
    }

    private func mediaKind(for itemType: BaseItemKind?) -> MediaKind? {
        guard let itemType else { return nil }
        switch itemType {
        case .audio, .musicAlbum, .musicArtist, .playlist:
            return MediaKind.music
        case .audioBook, .book:
            return MediaKind.book
        case .boxSet, .episode, .movie, .musicVideo, .video:
            return MediaKind.video
        default:
            return nil
        }
    }

    private func mediaKind(for item: BaseItemDto) -> MediaKind? {
        if item.type == .book,
           item.tags?.contains(where: { $0.caseInsensitiveCompare("JellyEmu") == .orderedSame }) == true {
            return .game
        }
        return mediaKind(for: item.type)
    }

    private func imageURL(for item: BaseItemDto, serverURL: URL) -> URL? {
        guard let id = item.id, item.imageTags?["Primary"] != nil else { return nil }
        var components = URLComponents(url: serverURL, resolvingAgainstBaseURL: false)
        let basePath = components?.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
        components?.path = "/" + [basePath, "Items", id, "Images", "Primary"].filter { !$0.isEmpty }.joined(separator: "/")
        components?.queryItems = [
            URLQueryItem(name: "maxWidth", value: "480"),
            URLQueryItem(name: "quality", value: "82"),
            URLQueryItem(name: "tag", value: item.imageTags?["Primary"]),
        ]
        return components?.url
    }

    private func isSameServerOrigin(_ candidateURL: URL, as serverURL: URL) -> Bool {
        guard let candidate = URLComponents(url: candidateURL, resolvingAgainstBaseURL: false),
              let server = URLComponents(url: serverURL, resolvingAgainstBaseURL: false),
              candidate.scheme?.caseInsensitiveCompare(server.scheme ?? "") == .orderedSame,
              candidate.host?.caseInsensitiveCompare(server.host ?? "") == .orderedSame else { return false }
        let candidatePort = candidate.port ?? (candidate.scheme?.lowercased() == "https" ? 443 : 80)
        let serverPort = server.port ?? (server.scheme?.lowercased() == "https" ? 443 : 80)
        guard candidatePort == serverPort else { return false }
        let basePath = server.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let imagePath = candidate.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return basePath.isEmpty || imagePath == basePath || imagePath.hasPrefix(basePath + "/")
    }

    private var iosDeviceProfile: DeviceProfile {
        DeviceProfile(
            directPlayProfiles: [
                DirectPlayProfile(audioCodec: "mp3,aac,alac,pcm_s16le,flac", container: "mp3,m4a,aac,wav,flac", type: .audio),
                DirectPlayProfile(audioCodec: "aac,alac", container: "mp4,m4v,mov", type: .video, videoCodec: "h264,hevc"),
            ],
            name: "Unified Media iOS",
            subtitleProfiles: [
                SubtitleProfile(format: "vtt", method: .hls),
                SubtitleProfile(format: "srt", method: .external),
            ],
            transcodingProfiles: [
                TranscodingProfile(protocol: .hls, audioCodec: "aac", container: "ts", context: .streaming, maxAudioChannels: "2", type: .audio),
                TranscodingProfile(protocol: .hls, audioCodec: "aac", container: "ts", context: .streaming, enableSubtitlesInManifest: true, maxAudioChannels: "2", type: .video, videoCodec: "h264"),
            ]
        )
    }

    private func normalizedTranscodingURL(_ rawValue: String, serverURL: URL) -> URL? {
        guard var components = URLComponents(string: rawValue),
              let server = URLComponents(url: serverURL, resolvingAgainstBaseURL: false),
              let serverHost = server.host else { return nil }

        if components.scheme == nil {
            components.scheme = server.scheme
            components.host = server.host
            components.port = server.port
        }
        let serverPort = server.port ?? (server.scheme?.lowercased() == "https" ? 443 : 80)
        let streamPort = components.port ?? (components.scheme?.lowercased() == "https" ? 443 : 80)
        guard components.scheme?.caseInsensitiveCompare(server.scheme ?? "") == .orderedSame,
              components.host?.caseInsensitiveCompare(serverHost) == .orderedSame,
              streamPort == serverPort else { return nil }

        let basePath = server.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let streamPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !basePath.isEmpty,
           streamPath != basePath,
           !streamPath.hasPrefix(basePath + "/") {
            components.path = "/\(basePath)/\(streamPath)"
        }

        var queryItems = components.queryItems ?? []
        if !queryItems.contains(where: { $0.name.caseInsensitiveCompare("api_key") == .orderedSame }),
           let accessToken {
            queryItems.append(URLQueryItem(name: "api_key", value: accessToken))
        }
        components.queryItems = queryItems
        return components.url
    }
}

private struct JellyfinCredentials: Codable {
    let serverURL: String
    let username: String
    let userID: String
    let accessToken: String
}

private struct JellyfinCredentialStore {
    private let service = Bundle.main.bundleIdentifier ?? "app.unifiedmedia.ios"
    private let account = "jellyfin-session"

    func load() -> JellyfinCredentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(JellyfinCredentials.self, from: data)
    }

    func save(_ credentials: JellyfinCredentials) throws {
        let data = try JSONEncoder().encode(credentials)
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let updates: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(identity as CFDictionary, updates as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var insert = identity
            updates.forEach { insert[$0.key] = $0.value }
            let status = SecItemAdd(insert as CFDictionary, nil)
            guard status == errSecSuccess else { throw JellyfinProviderError.secureStorage(status) }
        } else if updateStatus != errSecSuccess {
            throw JellyfinProviderError.secureStorage(updateStatus)
        }
    }

    func remove() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

private enum JellyfinProviderError: LocalizedError {
    case incompleteAuthentication
    case secureStorage(OSStatus)
    case playbackUnavailable
    case noMediaSource
    case transcodingUnavailable
    case invalidStreamURL
    case serverDisconnected
    case bookFormatUnavailable
    case bookDownloadInProgress
    case bookTooLarge
    case emptyBookDownload
    case connectionChanged

    var errorDescription: String? {
        switch self {
        case .incompleteAuthentication:
            "The server signed in without returning a usable user session."
        case let .secureStorage(status):
            "iOS could not securely save the server session (Keychain status \(status))."
        case .playbackUnavailable:
            "This server item has no direct playback action. Open a supported EPUB, CBZ, or CBR book, or choose a track or album action."
        case .noMediaSource:
            "The Jellyfin server did not provide a playable media source for this item."
        case .transcodingUnavailable:
            "The Jellyfin server cannot play this source directly and did not provide a compatible HLS stream."
        case .invalidStreamURL:
            "The Jellyfin server returned an invalid stream address."
        case .serverDisconnected:
            "Connect to the Jellyfin server before opening this book."
        case .bookFormatUnavailable:
            "This server book is not an EPUB, CBZ, or CBR file that the app can open."
        case .bookDownloadInProgress:
            "This book is already being downloaded for reading."
        case .bookTooLarge:
            "This book is larger than the 500 MB reading-cache limit."
        case .emptyBookDownload:
            "The Jellyfin server returned an empty book file."
        case .connectionChanged:
            "The Jellyfin connection changed before the book finished downloading. Try again."
        }
    }
}
