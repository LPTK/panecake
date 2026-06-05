import Cocoa
import ScreenCaptureKit

@available(macOS 14.0, *)
class WindowCaptureScreenshots {
    // SCShareableContent.getExcludingDesktopWindows is expensive for the OS; we cache as much as possible.
    // It's read and written from screenshotsQueue, which is concurrent (8 wide), so access goes through a lock
    private static let cacheLock = NSLock()
    private static var _cachedSCWindows = [SCWindow]()
    static var cachedSCWindows: [SCWindow] {
        get { cacheLock.lock(); defer { cacheLock.unlock() }; return _cachedSCWindows }
        set { cacheLock.lock(); _cachedSCWindows = newValue; cacheLock.unlock() }
    }

    /// Window state snapshotted on the main thread. Windows.list, Window properties, Screens.all and the thumbnails
    /// layout are mutated on main; reading them from screenshotsQueue (8-way concurrent) races with that and can
    /// corrupt the heap (crash in Windows.appendWindow; upstream fixed it in v11.1.0, f4a54c8)
    struct CaptureRequest {
        let wid: CGWindowID
        let pixelSize: CGSize?
        let isFullscreen: Bool
    }

    static func oneTimeScreenshots(_ windowsToScreenshot: [Window], _ source: RefreshCausedBy) {
        var requests = [CGWindowID: CaptureRequest]()
        for window in windowsToScreenshot {
            guard let wid = window.cgWindowId, let size = window.size else { continue }
            requests[wid] = CaptureRequest(wid: wid, pixelSize: capturePixelSize(window, size), isFullscreen: window.isFullscreen)
        }
        guard !requests.isEmpty else { return }
        BackgroundWork.screenshotsQueue.addOperation {
            guard source != .refreshOnlyThumbnailsAfterShowUi || App.appIsBeingUsed else { return }
            let (cachedWindows, notCachedWindows) = sortCachedAndNotCached(Array(requests.keys))
            Logger.debug { "cached:\(cachedWindows.map { $0.windowID }) notCached:\(notCachedWindows)" }
            handleCachedWindows(cachedWindows, requests, source)
            handleNotCachedWindows(notCachedWindows, requests, source)
        }
    }

    /// pixels to capture: full size for Preview, otherwise as small as the thumbnails need. Main thread only
    private static func capturePixelSize(_ window: Window, _ size: CGSize) -> CGSize? {
        let scaleFactor = window.screenId.flatMap { Screens.all[$0] }?.backingScaleFactor ?? NSScreen.preferred.backingScaleFactor
        // window.size is logical; it doesn't change with the scaleFactor, but the number of pixels to capture does
        let originalSize = CGSize(width: size.width * scaleFactor, height: size.height * scaleFactor)
        guard originalSize.width > 0, originalSize.height > 0 else { return nil }
        if Preferences.previewSelectedWindow { return originalSize }
        let maxSize = TilesPanel.maxPossibleThumbnailSize
        guard maxSize.width > 0, maxSize.height > 0 else { return nil }
        let scale = min(1.0, maxSize.width / originalSize.width, maxSize.height / originalSize.height)
        return CGSize(width: (originalSize.width * scale).rounded(), height: (originalSize.height * scale).rounded())
    }

    private static func handleCachedWindows(_ cachedWindows: [SCWindow], _ requests: [CGWindowID: CaptureRequest], _ source: RefreshCausedBy) {
        guard !cachedWindows.isEmpty else { return }
        for cachedWindow in cachedWindows {
            guard let request = requests[cachedWindow.windowID] else { continue }
            oneTimeCapture(cachedWindow, request, source)
        }
    }

    private static func handleNotCachedWindows(_ notCachedWindows: [CGWindowID], _ requests: [CGWindowID: CaptureRequest], _ source: RefreshCausedBy) {
        guard !notCachedWindows.isEmpty else { return }
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: false) { shareableContent, error in
            guard let shareableContent, error == nil else { Logger.error { "\(shareableContent == nil) \(error)" }; return }
            guard source != .refreshOnlyThumbnailsAfterShowUi || App.appIsBeingUsed else { return }
            // this callback is executed on an undetermined queue; we move execution to screenshotsQueue
            BackgroundWork.screenshotsQueue.addOperation {
                let windows = shareableContent.windows
                cachedSCWindows = windows
                guard source != .refreshOnlyThumbnailsAfterShowUi || App.appIsBeingUsed else { return }
                for notCachedWindow in notCachedWindows {
                    guard let request = requests[notCachedWindow] else { continue }
                    if let cachedWindow = (windows.first { $0.windowID == notCachedWindow }) {
                        oneTimeCapture(cachedWindow, request, source)
                    } else {
                        Logger.debug { "wid:\(notCachedWindow) was not found in SCShareableContent windows" }
                    }
                }
            }
        }
    }

    private static func sortCachedAndNotCached(_ windows: [CGWindowID]) -> ([SCWindow], [CGWindowID]) {
        let cache = cachedSCWindows
        var cachedWindows = [SCWindow]()
        var notCachedWindows = [CGWindowID]()
        for window in windows {
            if let cachedWindow = (cache.first { $0.windowID == window }) {
                cachedWindows.append(cachedWindow)
            } else {
                notCachedWindows.append(window)
            }
        }
        return (cachedWindows, notCachedWindows)
    }

    private static func oneTimeCapture(_ scWindow: SCWindow, _ request: CaptureRequest, _ source: RefreshCausedBy) {
        guard !App.isTerminating else { return }
        let wid = request.wid
        let config = SCStreamConfiguration.forCapture(request.pixelSize)
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let isFullscreen = request.isFullscreen
        // SCK calls return before the OS answers, so screenshotsQueue can't bound them; the gate does
        ActiveWindowCaptures.run(wid) { finish in
            guard shouldStillCapture(source) else { finish(); return }
            // captureSampleBuffer creates and destroys a capture stream per call, which leaks WindowServer
            // memory and floods it with "Screenshots via streams are inefficient" (upstream #5786, #5861).
            // captureScreenshot (macOS 26+) creates no stream, but fails on fullscreen windows whose Space is
            // inactive (SCStreamError -3811), so only those stay on captureSampleBuffer
            if #available(macOS 26.0, *), !isFullscreen {
                captureScreenshot(filter, config, wid, source, finish)
            } else {
                captureSampleBuffer(filter, config, wid, source, finish)
            }
        }
    }

    private static func shouldStillCapture(_ source: RefreshCausedBy) -> Bool {
        guard !App.isTerminating else { return false }
        if source == .refreshOnlyThumbnailsAfterShowUi { return App.appIsBeingUsed }
        return App.appIsBeingUsed || !SleepWakeEvents.screenIsUnavailable
    }

    @available(macOS 26.0, *)
    private static func captureScreenshot(_ filter: SCContentFilter, _ streamConfig: SCStreamConfiguration, _ wid: CGWindowID, _ source: RefreshCausedBy, _ finish: @escaping () -> Void) {
        let config = SCScreenshotConfiguration()
        config.width = streamConfig.width
        config.height = streamConfig.height
        config.showsCursor = false
        config.dynamicRange = .sdr
        SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config) { output, error in
            finish()
            // no captureSampleBuffer fallback: it would silently reintroduce the stream churn this avoids
            guard let cgImage = output?.sdrImage, error == nil else { Logger.error { "wid:\(wid) \(output == nil) \(error)" }; return }
            deliver(wid, source, .cgImage(cgImage))
        }
    }

    private static func captureSampleBuffer(_ filter: SCContentFilter, _ config: SCStreamConfiguration, _ wid: CGWindowID, _ source: RefreshCausedBy, _ finish: @escaping () -> Void) {
        SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: config) { sampleBuffer, error in
            finish()
            guard let sampleBuffer, error == nil else { Logger.error { "wid:\(wid) \(sampleBuffer == nil) \(error)" }; return }
            guard let pixelBuffer = sampleBuffer.pixelBuffer() ?? sampleBuffer.imageBuffer else { Logger.error { "wid:\(wid) no pixelBuffer" }; return }
            deliver(wid, source, .pixelBuffer(pixelBuffer))
        }
    }

    private static func deliver(_ wid: CGWindowID, _ source: RefreshCausedBy, _ contents: CALayerContents) {
        guard source != .refreshOnlyThumbnailsAfterShowUi || App.appIsBeingUsed else { return }
        DispatchQueue.main.async {
            guard source != .refreshOnlyThumbnailsAfterShowUi || App.appIsBeingUsed else { return }
            if let window = (Windows.list.first { $0.cgWindowId == wid }) {
                window.refreshThumbnail(contents)
            }
        }
    }
}

class WindowCaptureScreenshotsPrivateApi {
    static func oneTimeScreenshots(_ eligibleWindows: [Window], _ source: RefreshCausedBy) {
        // window ids are read here, on the main thread; Window properties must not be read from screenshotsQueue
        for wid in eligibleWindows.compactMap({ $0.cgWindowId }) {
            BackgroundWork.screenshotsQueue.addOperation {
                guard source != .refreshOnlyThumbnailsAfterShowUi || App.appIsBeingUsed else { return }
                guard let cgImage = oneTimeCapture(wid) else { return }
                guard source != .refreshOnlyThumbnailsAfterShowUi || App.appIsBeingUsed else { return }
                DispatchQueue.main.async {
                    guard source != .refreshOnlyThumbnailsAfterShowUi || App.appIsBeingUsed else { return }
                    (Windows.list.first { $0.cgWindowId == wid })?.refreshThumbnail(.cgImage(cgImage))
                }
            }
        }
    }

    private static func oneTimeCapture(_ wid: CGWindowID) -> CGImage? {
        // capturing while the screen is locked can block unlocking it with an Apple Watch (upstream #5713)
        guard !App.isTerminating, App.appIsBeingUsed || !SleepWakeEvents.screenIsUnavailable else { return nil }
        // we use CGSHWCaptureWindowList because it can screenshot minimized windows, which CGWindowListCreateImage can't
        var windowId_ = wid
        var list = [CGImage]()
        ActiveWindowCaptures.runSync {
            list = CGSHWCaptureWindowList(CGS_CONNECTION, &windowId_, 1, [.ignoreGlobalClipShape, .bestResolution, .fullSize]).takeRetainedValue() as! [CGImage]
        }
        return list.first
    }
}

// @available(macOS 12.3, *)
// class WindowCaptureVideos {
//     private static var streams = [CGWindowID: SCStream]()
//     private static var streamOutputs = [CGWindowID: StreamOutput]()
//     // SCStream.backgroundColor is [unowned], so we must keep own these variables
//     static let scStreamBackgroundColorDark = NSColor(white: 0.23, alpha: 1).cgColor
//     static let scStreamBackgroundColorLight = NSColor.white.cgColor
//
//     static func startCapturing(_ windowsWhichMayHaveChanged: [Window]) {
//         let windowsToShow = Set<CGWindowID>(Windows.list.filter { !$0.isWindowlessApp && $0.shouldShowTheUser }.compactMap { $0.cgWindowId })
//         let windowsAlreadyStreaming = Set<CGWindowID>(streams.keys)
//         let windowsToStop = windowsAlreadyStreaming.subtracting(windowsToShow)
//         stopCaptures(windowsToStop)
//         let windowsToStart = windowsToShow.subtracting(windowsAlreadyStreaming)
//         let windowsWhichMayHaveChanged_ = windowsWhichMayHaveChanged.compactMap { $0.cgWindowId }
//         if !windowsToStart.isEmpty || !windowsWhichMayHaveChanged_.isEmpty {
//             SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: false) { shareableContent, error in
//                 guard let shareableContent, error == nil else {
//                     Logger.error { "\(shareableContent == nil) \(error)" }
//                     return
//                 }
//                 // this callback is executed on an undetermined queue
//                 // we move execution to main-thread to avoid races with starting/stopping streams and the app being shown/hidden
//                 DispatchQueue.main.async {
//                     guard App.appIsBeingUsed else { return }
//                     startCaptures(windowsToStart, shareableContent)
//                     updateCaptures(windowsWhichMayHaveChanged_, shareableContent)
//                     Logger.debug { streams.keys }
//                 }
//             }
//         }
//     }
//
//     static func stopCapturing() {
//         Logger.debug { streams.keys }
//         for stream in streams.values {
//             stream.stopCapture()
//         }
//         streams.removeAll()
//         streamOutputs.removeAll()
//     }
//
//     private static func updateCaptures(_ windowsWhichMayHaveChanged: [CGWindowID], _ shareableContent: SCShareableContent) {
//         for wid in windowsWhichMayHaveChanged {
//             if let stream = streams[wid],
//                let scWindow = shareableContent.windows.first(where: { $0.windowID == wid }) {
//                 stream.updateConfiguration(SCStreamConfiguration.forWindow(scWindow, true)) { error in
//                     if let error { Logger.error { error } }
//                 }
//             }
//         }
//     }
//
//     private static func startCaptures(_ windowsToStart: Set<CGWindowID>, _ shareableContent: SCShareableContent) {
//         for wid in windowsToStart {
//             if let scWindow = shareableContent.windows.first(where: { $0.windowID == wid }) {
//                 startCapture(scWindow)
//             }
//         }
//     }
//
//
//     private static func startCapture(_ window: SCWindow) {
//         let wid = window.windowID
//         let output = StreamOutput(wid)
//         let config = SCStreamConfiguration.forWindow(window, true)
//         let filter = SCContentFilter(desktopIndependentWindow: window)
//         let stream = SCStream(filter: filter, configuration: config, delegate: output)
//         do {
//             try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: BackgroundWork.screenshotsQueue.strongUnderlyingQueue)
//             stream.startCapture { error in
//                 if let error { Logger.error { error } }
//             }
//             streams[wid] = stream
//             streamOutputs[wid] = output
//         } catch {
//             Logger.error { error }
//         }
//     }
//
//     private static func stopCaptures(_ windowsToStop: Set<CGWindowID>) {
//         for wid in windowsToStop {
//             stopCapture(wid)
//         }
//     }
//
//     private static func stopCapture(_ wid: CGWindowID) {
//         if let stream = streams[wid] {
//             stream.stopCapture()
//             streams.removeValue(forKey: wid)
//             streamOutputs.removeValue(forKey: wid)
//         }
//     }
//
//     class StreamOutput: NSObject, SCStreamOutput, SCStreamDelegate {
//         let wid: CGWindowID
//
//         init(_ wid: CGWindowID) {
//             self.wid = wid
//         }
//
//         // from SCStreamOutput; handle captured samples
//         func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
//             BackgroundWork.screenshotsQueue.trackCallbacks {
//                 if sampleBuffer.isValid,
//                    let pixelBuffer = sampleBuffer.pixelBuffer() {
//                     DispatchQueue.main.async {
//                         if let window = (Windows.list.first { $0.cgWindowId == self.wid }) {
//                             window.refreshThumbnail(.pixelBuffer(pixelBuffer))
//                         }
//                     }
//                 }
//             }
//         }
//
//         // from SCStreamDelegate; handle errors when opening a stream
//         func stream(_ stream: SCStream, didStopWithError error: any Error) {
//             BackgroundWork.screenshotsQueue.trackCallbacks {
//                 Logger.error { error }
//             }
//         }
//     }
// }

@available(macOS 12.3, *)
extension SCStreamConfiguration {
    /// pixelSize is computed on the main thread by the caller; this runs on screenshotsQueue and must not read Window state
    static func forCapture(_ pixelSize: CGSize?) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        if let pixelSize {
            config.width = Int(pixelSize.width)
            config.height = Int(pixelSize.height)
        }
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        // if video {
        //     config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(60))
        //     config.queueDepth = 8
        //     // ~60% memory reduction compared to kCVPixelFormatType_32BGRA
        //     config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        //     // kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange doesn't have transparency, so we end up with an opaque background color around the window corners
        //     // we use a background color that try and hide these corners as much as possible
        //     config.backgroundColor = Appearance.currentTheme == .dark ? WindowCaptureVideos.scStreamBackgroundColorDark : WindowCaptureVideos.scStreamBackgroundColorLight
        // }
        // config.scalesToFit = true
        return config
    }
}

extension CMSampleBuffer {
    @available(macOS 12.3, *)
    func pixelBuffer() -> CVPixelBuffer? {
        if let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(self, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let attachments = attachmentsArray.first,
           let statusRawValue = attachments[SCStreamFrameInfo.status] as? Int,
           let status = SCFrameStatus(rawValue: statusRawValue),
           status == .complete || status == .started { // new frame was generated
            return imageBuffer
        }
        return nil
    }

    @available(macOS 12.3, *)
    func metalTexture(_ device: MTLDevice) -> MTLTexture? {
        guard let pixelBuffer = pixelBuffer(),
              let surface = CVPixelBufferGetIOSurface(pixelBuffer)?.takeUnretainedValue() else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: CVPixelBufferGetWidth(pixelBuffer),
            height: CVPixelBufferGetHeight(pixelBuffer),
            mipmapped: false
        )
        return device.makeTexture(descriptor: desc, iosurface: surface, plane: 0)
    }
}

/// Gate on in-flight window captures (backported from upstream v11.8+), and the counter main.swift drains at quit
/// (macOS pops permission dialogs for a capture still outstanding when the process dies).
/// replayd serves screenshot requests one at a time, so more than 2 in flight only makes each wait inside the OS,
/// where a switcher that closed can no longer drop them. Measured upstream: 43 windows land in the same 1.7s with
/// 2 in flight as with 16, while each capture comes back 4x sooner.
class ActiveWindowCaptures {
    typealias Capture = (@escaping () -> Void) -> Void
    private static let maxInFlight = 2
    private static let maxWaiting = 256
    /// a capture the OS never answers must not hold its slot forever
    private static let watchdogSeconds = 5.0
    private static let lock = NSLock()
    private static var inFlight = 0
    /// requests not yet sent to the OS; a newer request for the same window replaces the queued one in place
    private static var waiting = [(key: CGWindowID, capture: Capture)]()

    static func run(_ key: CGWindowID, _ capture: @escaping Capture) {
        lock.lock()
        guard !App.isTerminating else { lock.unlock(); return }
        guard inFlight < maxInFlight else {
            enqueue(key, capture)
            lock.unlock()
            return
        }
        inFlight += 1
        lock.unlock()
        start(capture)
    }

    /// For the synchronous private-API path: a blocking call can't lose its answer, and its 8-wide queue is the bound
    static func runSync(_ capture: () -> Void) {
        lock.lock()
        guard !App.isTerminating else { lock.unlock(); return }
        inFlight += 1
        lock.unlock()
        capture()
        release()
    }

    static func value() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return inFlight
    }

    private static func enqueue(_ key: CGWindowID, _ capture: @escaping Capture) {
        if let i = (waiting.firstIndex { $0.key == key }) {
            waiting[i].capture = capture
        } else if waiting.count < maxWaiting {
            waiting.append((key, capture))
        } else {
            Logger.warning { "dropped a window capture at the \(maxWaiting)-request waiting cap" }
        }
    }

    private static func start(_ capture: @escaping Capture) {
        let done = FinishOnce()
        let watchdog = DispatchWorkItem {
            guard done.claim() else { return }
            Logger.warning { "a window capture never answered after \(Int(watchdogSeconds))s; releasing its slot" }
            release()
        }
        let finish = {
            watchdog.cancel()
            if done.claim() { release() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + watchdogSeconds, execute: watchdog)
        capture(finish)
    }

    private static func release() {
        lock.lock()
        inFlight -= 1
        var next: Capture?
        if App.isTerminating {
            waiting.removeAll()
        } else if !waiting.isEmpty {
            next = waiting.removeFirst().capture
            inFlight += 1
        }
        lock.unlock()
        if let next { start(next) }
    }

    private class FinishOnce {
        private let lock = NSLock()
        private var claimed = false

        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if claimed { return false }
            claimed = true
            return true
        }
    }
}
