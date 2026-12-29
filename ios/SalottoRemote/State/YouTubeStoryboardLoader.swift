import Foundation
import Observation
import UIKit

/// Gestisce anteprima fotogrammi e cursore temporale live per YouTube sulla TV,
/// rispecchiando la logica di `web/keyboard.js` (storyboard sprite sheets + tick 1 s ancorato a Lounge).
@MainActor
@Observable
final class YouTubeStoryboardLoader {
    private(set) var currentVideoId: String?
    private(set) var videoTitle: String = ""
    private(set) var durationSeconds: Int = 0
    private(set) var storyboardSpec: StoryboardSpec?
    private(set) var previewImage: UIImage?
    private(set) var isLoadingStoryboard: Bool = false

    var seekSeconds: Int = 0
    var seekTimeText: String = "00:00"
    var isPreviewVisible: Bool = true
    var isEditingManualTime: Bool = false

    private var posterImage: UIImage?
    private var sheetCache: [String: UIImage] = [:]
    private var sheetInsertionOrder: [String] = []
    private var loadingSheets: Set<String> = []
    private var lastPaintedTileKey: String = ""

    private var liveBaseSeconds: Int?
    private var liveBaseDate: Date?
    private var livePlaybackState: Int?
    private var userScrubUntil: Date?

    private static let maxCachedSheets = 16

    var sliderUpperBound: Double {
        Double(max(durationSeconds > 0 ? durationSeconds : 3600, seekSeconds, 60))
    }

    var formattedReadout: String {
        let current = YouTubeInputValidator.formatTime(seekSeconds)
        let total = durationSeconds > 0 ? YouTubeInputValidator.formatTime(durationSeconds) : "--:--"
        return "\(current) / \(total)"
    }

    var formattedCurrentTime: String {
        YouTubeInputValidator.formatTime(seekSeconds)
    }

    func reset() {
        currentVideoId = nil
        videoTitle = ""
        durationSeconds = 0
        storyboardSpec = nil
        previewImage = nil
        posterImage = nil
        isLoadingStoryboard = false
        sheetCache.removeAll()
        sheetInsertionOrder.removeAll()
        loadingSheets.removeAll()
        lastPaintedTileKey = ""
        liveBaseSeconds = nil
        liveBaseDate = nil
        livePlaybackState = nil
        userScrubUntil = nil
        seekSeconds = 0
        seekTimeText = "00:00"
    }

    func syncVideo(id videoId: String, client: SmartTVClient) {
        guard YouTubeInputValidator.isValidVideoID(videoId) else { return }
        guard videoId != currentVideoId else { return }

        currentVideoId = videoId
        videoTitle = ""
        durationSeconds = 0
        storyboardSpec = nil
        previewImage = nil
        posterImage = nil
        sheetCache.removeAll()
        sheetInsertionOrder.removeAll()
        loadingSheets.removeAll()
        lastPaintedTileKey = ""
        liveBaseSeconds = nil
        liveBaseDate = nil
        livePlaybackState = nil

        let targetId = videoId
        isLoadingStoryboard = true

        // 1) Carica subito il poster hqdefault.jpg come fallback immediato.
        Task { [weak self] in
            guard let url = URL(string: "https://i.ytimg.com/vi/\(targetId)/hqdefault.jpg") else { return }
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                      let image = UIImage(data: data)
                else { return }
                guard let self, self.currentVideoId == targetId else { return }
                self.posterImage = image
                if self.storyboardSpec == nil {
                    self.previewImage = image
                }
            } catch {
                // Il poster è opzionale: lo storyboard proverà comunque a caricarsi.
            }
        }

        // 2) Richiede i metadati e le specifiche storyboard al server locale.
        Task { [weak self] in
            defer {
                if let self, self.currentVideoId == targetId {
                    self.isLoadingStoryboard = false
                }
            }
            do {
                let response = try await client.fetchYouTubeStoryboard(videoId: targetId)
                guard let self, self.currentVideoId == targetId else { return }
                self.videoTitle = response.title
                if response.duration > 0 {
                    self.durationSeconds = response.duration
                }
                if let spec = response.storyboard {
                    self.storyboardSpec = spec
                    self.lastPaintedTileKey = ""
                    self.updatePreviewFrame(for: self.seekSeconds, force: true)
                }
            } catch {
                // Mantiene il poster se lo storyboard non è disponibile.
            }
        }
    }

    func syncProgress(_ progress: YouTubeProgress, client: SmartTVClient) {
        if let vid = progress.videoId, !vid.isEmpty {
            syncVideo(id: vid, client: client)
        }
        if let dur = progress.duration, dur > 0 {
            let rounded = Int(dur.rounded())
            if rounded != durationSeconds {
                durationSeconds = rounded
            }
        }
        if let state = progress.state {
            livePlaybackState = state
        }
        if let cur = progress.currentTime, cur >= 0 {
            liveBaseSeconds = Int(cur.rounded())
            liveBaseDate = Date()
            tickLiveTiming()
        }
    }

    func tickLiveTiming() {
        guard let base = liveBaseSeconds else { return }
        if isEditingManualTime { return }
        if let scrubDeadline = userScrubUntil, Date() < scrubDeadline { return }

        let target: Int
        if livePlaybackState == 1, let baseDate = liveBaseDate {
            let elapsed = max(0, Int(Date().timeIntervalSince(baseDate)))
            let sum = base + elapsed
            target = durationSeconds > 0 ? min(durationSeconds, sum) : sum
        } else {
            target = base
        }

        applySeekUI(seconds: target, updateTextField: true)
        updatePreviewFrame(for: target, force: false)
    }

    func scrub(to seconds: Int, updateTextField: Bool = true) {
        userScrubUntil = Date().addingTimeInterval(12)
        applySeekUI(seconds: seconds, updateTextField: updateTextField)
        updatePreviewFrame(for: seekSeconds, force: false)
    }

    func step(by delta: Int) {
        let upper = durationSeconds > 0 ? durationSeconds : max(3600, seekSeconds)
        let next = max(0, min(upper, seekSeconds + delta))
        scrub(to: next, updateTextField: true)
    }

    func handleManualTimeInput(_ text: String) {
        seekTimeText = text
        userScrubUntil = Date().addingTimeInterval(12)
        if let parsed = YouTubeInputValidator.parseSeekTime(text) {
            applySeekUI(seconds: parsed, updateTextField: false)
            updatePreviewFrame(for: parsed, force: false)
        }
    }

    func normalizeManualTimeInput() {
        if let parsed = YouTubeInputValidator.parseSeekTime(seekTimeText) {
            applySeekUI(seconds: parsed, updateTextField: true)
        }
    }

    func commitSeek(to seconds: Int) {
        userScrubUntil = nil
        liveBaseSeconds = seconds
        liveBaseDate = Date()
        applySeekUI(seconds: seconds, updateTextField: true)
        updatePreviewFrame(for: seconds, force: true)
    }

    func togglePreviewVisibility() {
        isPreviewVisible.toggle()
        if isPreviewVisible {
            updatePreviewFrame(for: seekSeconds, force: true)
        }
    }

    // MARK: - Storyboard Tile Cropping

    private func applySeekUI(seconds: Int, updateTextField: Bool) {
        let clamped = max(0, min(YouTubeInputValidator.maxSeekSeconds, seconds))
        seekSeconds = clamped
        if updateTextField {
            seekTimeText = YouTubeInputValidator.formatTime(clamped)
        }
    }

    private func updatePreviewFrame(for seconds: Int, force: Bool) {
        guard isPreviewVisible,
              let videoId = currentVideoId,
              let spec = storyboardSpec,
              spec.count > 0,
              spec.cols > 0,
              spec.rows > 0
        else {
            if previewImage == nil, let posterImage {
                previewImage = posterImage
            }
            return
        }

        let target = max(0, seconds)
        let frameIndex: Int
        if spec.intervalMs > 0 {
            frameIndex = min(spec.count - 1, max(0, (target * 1000) / spec.intervalMs))
        } else if durationSeconds > 0 {
            let ratio = Double(target) / Double(durationSeconds)
            frameIndex = min(spec.count - 1, max(0, Int(floor(ratio * Double(spec.count)))))
        } else {
            frameIndex = 0
        }

        let perSheet = spec.framesPerSheet
        let totalSheets = spec.totalSheets
        let sheetIndex = min(totalSheets - 1, frameIndex / perSheet)
        let cellIndex = frameIndex % perSheet
        let col = cellIndex % spec.cols
        let row = cellIndex / spec.cols
        let tileKey = "\(videoId):\(sheetIndex):\(col):\(row)"

        if !force && tileKey == lastPaintedTileKey {
            return
        }

        let sheetKey = "\(videoId):\(sheetIndex)"
        if let sheet = sheetCache[sheetKey] {
            if let cropped = Self.cropTile(from: sheet, spec: spec, col: col, row: row) {
                previewImage = cropped
                lastPaintedTileKey = tileKey
            }
        } else {
            loadSheet(videoId: videoId, spec: spec, sheetIndex: sheetIndex, paintIfStillMatching: (col, row, tileKey))
        }

        // Precarica gli sprite sheet adiacenti per uno scrubbing istantaneo.
        if sheetIndex + 1 < totalSheets {
            loadSheet(videoId: videoId, spec: spec, sheetIndex: sheetIndex + 1, paintIfStillMatching: nil)
        }
        if sheetIndex - 1 >= 0 {
            loadSheet(videoId: videoId, spec: spec, sheetIndex: sheetIndex - 1, paintIfStillMatching: nil)
        }
    }

    private func loadSheet(
        videoId: String,
        spec: StoryboardSpec,
        sheetIndex: Int,
        paintIfStillMatching: (col: Int, row: Int, tileKey: String)?
    ) {
        let sheetKey = "\(videoId):\(sheetIndex)"
        if sheetCache[sheetKey] != nil || loadingSheets.contains(sheetKey) { return }
        guard let url = spec.sheetURL(index: sheetIndex) else { return }

        loadingSheets.insert(sheetKey)
        Task { [weak self] in
            defer {
                self?.loadingSheets.remove(sheetKey)
            }
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                      let image = UIImage(data: data)
                else { return }
                guard let self, self.currentVideoId == videoId else { return }

                self.storeSheet(image, forKey: sheetKey)
                if let match = paintIfStillMatching,
                   self.isPreviewVisible,
                   let cropped = Self.cropTile(from: image, spec: spec, col: match.col, row: match.row)
                {
                    self.previewImage = cropped
                    self.lastPaintedTileKey = match.tileKey
                }
            } catch {
                // Ignora errori singoli di rete per uno sprite sheet; il prossimo scrub può ritentare.
            }
        }
    }

    private func storeSheet(_ image: UIImage, forKey key: String) {
        if sheetCache[key] == nil {
            sheetInsertionOrder.append(key)
        }
        sheetCache[key] = image
        while sheetInsertionOrder.count > Self.maxCachedSheets {
            let oldest = sheetInsertionOrder.removeFirst()
            sheetCache.removeValue(forKey: oldest)
        }
    }

    private static func cropTile(from sheet: UIImage, spec: StoryboardSpec, col: Int, row: Int) -> UIImage? {
        guard let cgImage = sheet.cgImage else { return nil }
        let sx = col * spec.width
        let sy = row * spec.height
        guard sx >= 0, sy >= 0,
              sx + spec.width <= cgImage.width + 1,
              sy + spec.height <= cgImage.height + 1
        else {
            return nil
        }
        let cropWidth = min(spec.width, cgImage.width - sx)
        let cropHeight = min(spec.height, cgImage.height - sy)
        guard cropWidth > 0, cropHeight > 0 else { return nil }
        let rect = CGRect(x: sx, y: sy, width: cropWidth, height: cropHeight)
        guard let cropped = cgImage.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cropped)
    }
}
