# Implementation progress

## Progress report — 2026-12-25

These are engineering-completion estimates, not release-readiness claims. They count implemented scope and account for remaining runtime and live-service verification.

| Area | Estimate | Current state |
|---|---:|---|
| Unified shell, design system, navigation, settings, and shared search | 80% | Original SwiftUI shell, shared artwork/palette, category browsing, unified search, persistent accent palettes, source notices, and customizable recent/continue/addition shelves are in place; accessibility and device polish still need review. |
| Local catalog and music | 70% | Import, metadata, playback queue, playlists, grouping, and reusable local/music views are implemented; end-to-end device checks remain. |
| Video | 64% | AVPlayer playback, embedded track selection, session-based SRT/WebVTT overlays, and adjustable external-subtitle sync are implemented. Subtitle parsing is size-bounded and loading is guarded against a playback change; device verification, format-gap analysis, and MPVKit decision remain. |
| Books | 68% | Readium EPUB/CBZ reading and initial UnrarKit-backed CBR page extraction with bounded chunk reads share saved progress, bookmarks, themes, and comic navigation; package resolution, archive samples, and simulator verification remain. |
| Jellyfin | 76% | Authentication, paginated catalog and BoxSet member browsing, a dedicated collections filter, search, favorites, artwork, playback, progress reporting, and cached server EPUB/CBZ/CBR reading with device-side continuation are wired; live-server validation remains. |
| Games | 41% | Local catalog and JellyEmu-hosted game launch are represented, with native loading/error/retry states around the server player; no native local emulator runtime is linked, and live plugin/device checks remain. |
| Integration and release verification | 30% | Recent GitHub checkpoints have validated multiple refactors and importer behavior; broader device, server, licensing, and distribution checks remain. |

**Overall estimate: about 66%.** Core cross-media structure and several useful workflows are present, but game-runtime scope, live-server/device testing, format coverage, and release audits keep this well short of a finished product.

## Phase 1 — Product shell and source assessment

- [x] Inspect the six available source checkouts and record platform, extension points, and licensing constraints.
- [x] Establish an original SwiftUI navigation shell and shared design language.
- [x] Mark empty states and unavailable integrations accurately.
- [x] Add a persisted four-option accent palette shared across the shell and media features (static review complete; runner verification pending).
- [x] Add an in-app open-source notices screen with bundled license text and source revisions for the included Fast-Font asset, Jellyfin SDK, Readium, and the selectively adapted LocalMusic metadata reader (static review complete; runner verification pending).

## Phase 2 — Shared local catalog and baseline playback (in progress)

- [x] Add a shared SwiftData catalog record for local and future provider-backed media.
- [x] Add document-picker import into the app container for audio, video, EPUB, CBZ, and CBR files.
- [x] Clean up copied files and artwork when an import or catalog save fails, and report zero imports when the catalog transaction fails (latest user-confirmed GitHub checkpoint passed after fixing the cleanup scope compile error).
- [x] Add local search, favorites, recents, and per-category empty states.
- [x] Add a Home Continue shelf for unfinished local music, video, and books, excluding active playback and completed positions (runner verification pending).
- [x] Show playback or reading progress bars on local and Jellyfin Continue shelf rows (user-confirmed GitHub checkpoint passed).
- [x] Add a Jellyfin Recently Added Home shelf sorted by server item creation dates (runner and live-server verification pending).
- [x] Add Settings toggles to show or hide local Continue, Jellyfin Continue, and Recently Added Home shelves (runner verification pending).
- [x] Add customizable local and Jellyfin Recently Played or Read shelves, including saved Readium last-opened dates and Jellyfin last-played/book-read dates (static review complete; runner and live-server verification pending).
- [x] Browse local media by favorites across music, video, books, and games while retaining the distinct music-playlist view (runner verification pending).
- [x] Add a persistent library sort setting for recent additions, recent openings, or title while retaining home recency ordering (runner verification pending).
- [x] Group unified search results by local/Jellyfin source, trim surrounding query whitespace, filter both sources by media kind, show a no-results state, and provide a clear-search action (user-confirmed GitHub checkpoint passed).
- [x] Surface missing imported files in local media details, disable open/play actions for missing files, and roll back local favorite changes when persistence fails (runner verification pending).
- [x] Move local media rows and details, including persistence-aware favorites/removal and Readium launch, into a local-library feature source while preserving use from category browsing and unified search (user-confirmed GitHub checkpoint passed).
- [x] Move playlist editing, playlist details/reordering, and album/artist track detail screens into a dedicated music-library feature file (user-confirmed GitHub checkpoint passed).
- [x] Move the now-playing sheet, full-screen video controls, and Up Next queue panel into a playback presentation feature file while keeping coordinator ownership in the app environment (user-confirmed GitHub checkpoint passed).
- [x] Confirm media removal, delete its imported file and artwork after catalog save, remove playlist references and queued entries, and stop it if currently playing.
- [x] Add AVPlayer-based local audio/video controls and progress checkpoints.
- [x] Add a manually triggered GitHub Actions workflow and first importer unit tests.
- [x] Adapt LocalMusic metadata tags and embedded artwork into shared records and artwork rendering; extend import recognition to FLAC and Opus.
- [x] Add a shared playback queue, previous/next controls, lock-screen/remote commands, now-playing metadata, audio interruption handling, and headphone-removal pause behavior.
- [x] Add VoiceOver labels and a 15-second adjustable seek action, announce playback time, and provide a mini-player open-controls hint (user-confirmed GitHub checkpoint passed).
- [x] Deactivate the audio session on stop, rebuild now-playing metadata when switching items so old artwork cannot leak across tracks, and load local lock-screen artwork asynchronously through the shared cache (runner verification pending).
- [x] Expose selected state for the category tabs, music browse modes, and library filters (static review complete; runner verification pending).
- [x] Stop and clear any previous playback session when a selected local media file is missing before presenting the unavailable-file error (runner verification pending).
- [x] Stop and clear stale playback if AVAudioSession activation fails while starting a replacement item (runner verification pending).
- [x] Add an Up Next panel to the player with queue selection, reordering, and removal controls.
- [x] Add persistent local music playlists with create/edit/delete, reorderable track membership, playlist browsing, and playlist queue playback.
- [x] Restore the prior playlist order and surface an error when saving a reorder fails; restore a deleted playlist in the view context when deletion cannot be saved (runner verification pending).
- [x] Keep the playlist editor open and show a recoverable error when saving fails; revert failed edits and discard failed new playlist inserts (runner verification pending).
- [x] Add grouped album and artist browsing with detail lists and queue playback.
- [x] Add a playlist persistence unit test for ordered track IDs.
- [x] Verify playlist ordered-ID persistence with the new GitHub iOS unit test (checkpoint run #20 passed).
- [ ] Verify playlist editing, unavailable tracks, and playback progression on an iOS simulator/device.
- [ ] Verify album and artist grouping/detail playback on the GitHub iOS runner/device.
- [ ] Verify music tags/artwork, queue progression, background controls, interruptions, and supported formats on the GitHub iOS runner/device.
- [ ] Verify import/play/resume/unavailable-file behavior on an iOS device or simulator.

## Phase 3 — Readium and typography

- [x] Add Readium Shared, Streamer, and Navigator from the checked-out revision through a pinned Swift package dependency.
- [x] Add Readium EPUB navigation, saved locators, bookmarks, table of contents, and font-size controls.
- [x] Add a persisted light/sepia/dark reading theme to EPUB preferences and comic page surfaces while keeping app-wide accent settings separate (static review complete; runner verification pending).
- [x] Add Readium publication text search for searchable books, showing chapter titles and highlighted context and navigating to the selected match (static review complete; runner verification pending).
- [x] Reuse the shared reader for Jellyfin EPUB/CBZ/CBR items and save locator, progress, last-read time, and bookmarks in a server-account-scoped device store.
- [x] Explicitly save EPUB/CBZ reading positions and bookmark changes through SwiftData and surface persistence errors (runner verification pending).
- [x] Offer retry actions after EPUB opening or CBZ page-loading failures (runner verification pending).
- [x] Avoid creating duplicate reader bookmarks for the exact same saved location (runner verification pending).
- [x] Add editable bookmark-list deletion for EPUB and CBZ saved positions (runner verification pending).
- [x] Add CBZ parsing with an app-owned page navigator over Readium's image resources (no CBZ navigator implementation exists in the checked-out source), including saved-page restoration and bookmark navigation.
- [x] Map CBZ progress to one-based viewed-page count so the final page reaches 100% and leaves the Continue shelf (static review complete; runner verification pending).
- [x] Add horizontal swipe navigation to the CBZ reader while retaining visible previous/next controls (runner verification pending).
- [x] Add VoiceOver labels to CBZ previous/next page controls (runner verification pending).
- [x] Downsample CBZ page images to a 2800-pixel maximum dimension before display to reduce peak decoded-image memory use (runner verification pending).
- [x] Reject CBZ image resources estimated or measured above 128 MB before decoding, with a page-specific error (static review complete; runner verification pending).
- [x] Discard cancelled or superseded CBZ page reads so rapid navigation cannot display a stale page or save the wrong locator (runner verification pending).
- [x] Ignore cancellation errors from superseded CBZ page loads instead of replacing the active page with a stale error state (runner verification pending).
- [x] Include the MIT-licensed Fast Serif face as an optional reader font.
- [ ] Verify EPUB/CBZ rendering, restored positions, bookmarks, and font injection on the GitHub iOS simulator.
- [ ] Verify server EPUB/CBZ download, Readium open, restored locator, and bookmark persistence against a live server and on the GitHub iOS runner.
- [x] Inspect UnrarKit's current iOS SwiftPM source, API, package requirements, tests, and both its BSD-2-Clause wrapper license and separate UnRAR extraction license; pin the source and bundle both notices (static source review complete; iOS resolution/build pending).
- [x] Add local and Jellyfin CBR routing through a read-only UnrarKit adapter and the shared comic-page navigator, with image-entry filtering, natural filename ordering, preflight expanded-size checks, bounded/cancellable chunk extraction capped at 128 MiB, saved locators, bookmarks, and progress (static review complete; runner and archive-sample verification pending).
- [x] Add focused unit coverage proving the CBR page buffer rejects over-limit chunks without retaining them and accepts chunks through its configured cap (syntax-only review complete; runner pending).
- [ ] Verify CBR archive indexing/extraction, page order, expanded-size rejection, restored progress, and bookmarks on the GitHub iOS runner with legal test fixtures.

## Phase 4 — Jellyfin server provider (in progress)

- [x] Add Jellyfin Swift SDK 2.0.0 as a pinned Swift package dependency; 3.4.0 failed in SDK WebSocket source under the GitHub runner's Swift compiler.
- [x] Add manual URL and username/password sign-in and save the returned session token in iOS Keychain (password is not retained).
- [x] Fetch server audio, albums, videos, episodes, and books and normalize title, creator, category, duration, and primary-artwork URL for the shared search/library UI.
- [x] Add server browsing, media-type filters, local-plus-server search, refresh, and disconnect controls.
- [x] Page through Jellyfin library results in batches of 200 until the server's total record count is reached.
- [x] Deduplicate Jellyfin pages and stop pagination when a proxy repeats a page without honoring the requested start index; keep stale refreshes from replacing newer library state or repopulating a disconnected catalog.
- [x] Clear connection state before awaiting Jellyfin sign-out so a slow sign-out cannot leave the server library appearing connected.
- [x] Add Jellyfin-backed favorite state and toggle actions in server item details; show favorite markers in server browse rows.
- [x] Include Jellyfin BoxSet collections in Video and unified Search; load paged collection members into a consistent, retryable detail view with direct member playback, and add focused BoxSet/movie mapping tests (syntax-only review complete; runner/live-server verification pending).
- [x] Add a Collections filter with a matching-item count to the Jellyfin library sheet; clear the filter when switching to a media type that cannot contain BoxSets (syntax-only review complete; runner verification pending).
- [ ] Verify BoxSet discovery, collection member ordering/pagination, artwork, and playback against a live Jellyfin server.
- [x] Filter the Jellyfin server library by favorites while retaining the selected media-type filter (user-confirmed GitHub checkpoint passed).
- [x] Show origin-separated local and Jellyfin items inside each media category, reuse the existing Jellyfin detail/playback route, include server favorites in the category Favorites filter, and include JellyEmu game systems in the game system filter (user-confirmed GitHub checkpoint passed on the current checkpoint).
- [x] Move the Jellyfin library sheet into its own feature source file and expose only the shared palette/artwork/list/detail view boundaries needed by the app shell (user-confirmed GitHub checkpoint passed).
- [x] Move Jellyfin item details, remote artwork, list rows, and server playback setup into feature sources, and extract the shared palette/artwork views from the app shell while leaving app-wide navigation and playback-session ownership in the shell/coordinator (user-confirmed GitHub checkpoint passed).
- [x] Extract grouped local/Jellyfin search, media-kind filters, and server-result detail routing into `UnifiedSearchSheet` with callbacks for shell navigation (user-confirmed GitHub checkpoint passed).
- [x] Browse tracks within Jellyfin music albums and start a selected server track from the album detail.
- [x] Include Jellyfin music artists in the server catalog and browse each artist's albums before opening album tracks.
- [x] Include Jellyfin playlists in the server catalog and browse playlist tracks with individual playback actions.
- [x] Download Jellyfin EPUB/CBZ/CBR books through the authenticated SDK, validate cached file size and format, and open them in the shared reader with account-scoped on-device reading positions and bookmarks (runner/live-server verification pending).
- [x] Surface unfinished Jellyfin book progress in the Continue on Jellyfin shelf and order it by the last reading time (runner/live-server verification pending).
- [x] Queue Jellyfin album and playlist tracks in the shared Up Next controls, including next/previous, automatic advance, reordering, and removal.
- [x] Ignore stale Jellyfin queue-item preparations after the user stops playback or selects another item, so a delayed server response cannot restart an outdated stream (static review complete; runner verification pending).
- [x] Stop Jellyfin-origin playback and await the server stop report before signing out, so disconnect does not leave a stream active or discard its final position (static review complete; runner verification pending).
- [x] Track overlapping Jellyfin connect, refresh, and playback-preparation work independently so one completed request cannot clear the loading state of another (static review complete; runner verification pending).
- [x] Clear automatic audio-interruption resume intent when the user changes playback or removes the active audio route, preventing an unexpected resume after a manual pause (static review complete; runner verification pending).
- [x] Surface AVPlayer end-of-item playback failures and buffering stalls in the shared playback error state.
- [x] Send an iOS playback device profile to Jellyfin and prefer its HLS transcode URL when the server reports the source cannot be played directly.
- [x] Add a shared bounded memory cache for local and remote artwork; send Jellyfin credentials in a same-origin Authorization header, partition cached artwork by server account, and use an ephemeral remote session to keep authenticated artwork out of the shared disk URL cache.
- [x] Open Jellyfin search results in an in-app detail view with direct playback for playable items, shared-reader routes for EPUB/CBZ/CBR books, and an explicit unsupported-format state for other server book types.
- [x] Download supported Jellyfin EPUB/CBZ/CBR books into an account-scoped cache for the shared reader; persist per-account reading locators, bookmarks, and Continue progress on-device; cancel advertised or observed downloads above 500 MB and reject empty files (static review complete; GitHub runner and live-server verification pending).
- [x] Wire Jellyfin playback-info/stream URLs into the shared AVPlayer and report server playback start, periodic progress, stop, and resume position.
- [x] Surface unfinished Jellyfin music/video items on Home using saved resume positions and last-played timestamps (runner and live-server verification pending).
- [ ] Verify package resolution, authentication, artwork, paginated loading, and network failures with a live Jellyfin server on the GitHub runner/device; revisit a newer SDK pin after upstream compiler compatibility is confirmed.
- [ ] Verify Jellyfin album track listing and selected-track playback against a live server.
- [ ] Verify Jellyfin artist album browsing against a live server.
- [ ] Verify Jellyfin playlist item loading and selected-track playback against a live server.
- [ ] Verify Jellyfin collection queue progression, remote controls, reordering, and removal against a live server.
- [ ] Verify playback error and buffering recovery behavior with unavailable local files and interrupted Jellyfin streams.
- [ ] Verify Jellyfin chooses direct play or HLS transcoding correctly, including subtitle/audio track selection, against a live server.
- [ ] Verify shared artwork caching and fallback states across local items, Jellyfin rows, albums, and details.
- [ ] Verify server-book cache behavior and 500 MB transfer cancellation with a live server and controlled responses, including unknown content length.
- [x] Apply `completeUntilFirstUserAuthentication` protection to the Jellyfin book cache directory and files so cached content remains usable after the first device unlock; add a test for both attributes (syntax-only review complete; runner pending).
- [ ] Verify the effective cache file-protection attributes and read behavior on an iOS simulator/device.
- [ ] Verify remote audio/video streaming, resume seeking, Jellyfin session progress/stopped reporting, and transcoded subtitle delivery against a live server.

## Phase 5 — Video engine decision

- [x] Add embedded audio and subtitle selection for AVPlayer-supported video assets.
- [x] Add a dedicated full-screen video surface for local and Jellyfin playback, with audio/subtitle track menus and an expand action from the unified player.
- [x] Parse local SRT/WebVTT sidecars and display synchronized external captions in the unified and full-screen AVPlayer surfaces for the active playback session (static review complete; runner verification pending).
- [x] Bound subtitle input to 20 MB, cap timestamp component lengths before arithmetic, and read at most one byte above the limit when file metadata cannot establish its size.
- [x] Prevent an asynchronously loaded subtitle file from attaching to a different video, and make embedded-track selection or Off consistently replace external captions.
- [x] Add per-session external subtitle sync controls in 0.5-second steps, clamp the adjustment to ±10 seconds, and test positive and negative cue timing (static review complete; runner verification pending).
- [x] Add parser unit tests for SubRip timing/markup, WebVTT identifiers/settings/multiline cues, malformed input, oversized data, and overflowing timestamps (added; GitHub runner verification pending).
- [x] Read local video title, creator, and duration tags and save embedded cover art or an asynchronously generated poster frame.
- [x] Inspect MPVKit's Package.swift, native demo entry points, bundled binary target structure, and stated maintenance scope; defer production linkage pending a Mac prototype and binary/license audit.
- [ ] Verify embedded track selection and SRT/WebVTT import, synchronization after seeking, delay adjustment/reset, and external/embedded subtitle switching on sample local and Jellyfin assets; other external subtitle formats remain unsupported.
- [ ] Verify imported video metadata and poster extraction on the GitHub iOS runner/device.
- [ ] Compare AVPlayer format coverage with the desired formats using sample files.
- [ ] Review MPVKit binary provenance, transitive licenses, distribution size, and thermal behavior.
- [ ] Decide whether MPVKit's LGPL product is needed for formats AVPlayer cannot play, then validate its iOS integration and distribution costs.

## Phase 6 — Retro games

- [x] Import local game files for the listed cartridge and disc image extensions, identify the associated system, and use shared favorites/search/catalog details.
- [x] Filter the local game library by detected system or favorites, including empty states (runner verification pending).
- [x] Clearly mark game launch unavailable until a suitable licensed and iOS-compatible core runtime is linked.
- [x] Verify local game-file import and system classification with the GitHub iOS unit test (checkpoint run #20 passed).
- [ ] Verify game browsing and favorites on an iOS simulator/device.
- [ ] Select a Libretro boundary and audit each proposed core's license and iOS build.
- [x] Inspect the added JellyEmu source: it is a .NET 9/Jellyfin server plugin, not a linkable iOS emulator. Confirm its Jellyfin book/tag catalog convention, web player route, ROM streaming, saves, sessions, and RetroArch playlist API.
- [x] Classify JellyEmu-tagged Jellyfin book items as games, expose the game system tag and Games filter, and connect game details to the plugin's `/jellyemu/play/{itemId}` route in a native-hosted WKWebView with its expected token hook.
- [x] Restrict the Jellyfin token hook to the top-level configured server origin and ignore session-end messages from other origins or subframes.
- [x] Wait for JellyEmu's session-end message after its stop/playtime requests settle; if no message arrives within 12 seconds, offer an explicit force-close action instead of silently dismissing.
- [x] Show a connecting state, surface WKWebView navigation, process, and HTTP error responses, and let users retry loading a JellyEmu game without leaving its detail flow (static review complete; runner/device verification pending).
- [x] Inspect JellyEmu's game template and input script: the hosted page renders a virtual touch controller for touch devices and polls the browser Gamepad API; physical controller visibility in iOS WKWebView still needs runtime verification.
- [ ] Verify plugin compatibility, player loading, touch/gamepad controls, save-state behavior, and exit/session handling on a supported iOS simulator/device with a live server; this integration is currently unverified.
- [ ] Verify token access remains functional on the configured Jellyfin origin and external navigation/subframe messages cannot end a JellyEmu session on a live plugin-enabled server.
- [ ] Verify JellyEmu's session-end confirmation and force-close fallback against a slow or unavailable plugin server.
- [ ] Verify Jellyfin favorite toggling and restored favorite state against a live server.
- [ ] Audit EmulatorJS and emulator core licenses/provenance independently from JellyEmu's MIT license.
- [ ] Implement controller mapping, save paths, favorites, and game metadata without bundling copyrighted game content.

## Verification policy

This project is being edited on Windows without Xcode or iOS Simulator. The current checkout is `main` at `80dc5d0`; the accent palette, navigation/filter accessibility, Readium text search and persisted reading themes, CBZ/CBR comic navigation and per-page size guards, the pinned UnrarKit package and bundled BSD/UnRAR notices, SRT/WebVTT subtitle support, safeguards and sync controls, parser/timing/format-routing tests, Jellyfin refresh/paging and session lifecycle hardening, JellyEmu loading/failure/retry states, authenticated artwork-request changes, Jellyfin EPUB/CBZ/CBR download-to-read and Continue shelf integration with transfer-limit handling, now-playing artwork lifecycle changes, customizable local/Jellyfin recent-activity shelves, BoxSet mapping/member browsing and the Jellyfin Collections filter are uncommitted and have not been run on the GitHub iOS runner. A Swift 6.4 syntax-only parse passed for all 31 Swift files under `Sources` and `Tests` after the current subtitle-sync and collection-filter edits; this does not type-check platform frameworks/dependencies, resolve the new UnrarKit package, or establish an iOS build/runtime result. Static review also checked the pinned UnrarKit manifest/API, separate license requirements, Jellyfin BoxSet request types and paging, cache file-protection calls, Readium's theme and archive resource APIs, CBR page ordering and saved locator routing, transfer cancellation, and notice/resource mappings. GitHub iOS checkpoint run #81 passed at commit `80dc5d0`; that run did not include the current uncommitted changes. User-confirmed earlier CI checkpoints include the full-screen player on `936f09a`, Jellyfin pagination (`ca55c2e`), album track browsing (`f682068`), artist album browsing (`5d40a98`), playlist browsing (`808bf2a`), remote queue support (`586b42e`), AVPlayer failure reporting (`49ac323`), HLS playback negotiation (`772858c`), artwork caching (`7eee169`), and JellyEmu origin scoping (`789a70d`). User also confirmed later checkpoints for the local-library, music-library, and playback-presentation feature extractions and the playback-control accessibility pass. Local device behavior and all live-server checks remain separate requirements: game playback still needs a JellyEmu-enabled server/device, while video formats, external subtitle sync, EPUB/CBZ/CBR reading, metadata extraction, and Jellyfin streaming/progress need runtime verification.

Static review confirmed that UnrarKit exposes chunked CBR extraction with cancellation. Page extraction now accumulates at most 128 MiB and cancels immediately when a chunk would exceed the cap, even if archive size metadata is inaccurate. The pinned package API and source were reviewed; Swift package resolution, iOS type-check/build, and archive-sample runtime behavior remain unverified.
