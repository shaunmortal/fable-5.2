import ImageIO
import JarvisCore
@preconcurrency import ScreenCaptureKit  // its filters are not marked Sendable, but nothing changes them once made
import UniformTypeIdentifiers

/// Takes pictures of the screen, without anything Jarvis itself draws on it.
public actor Camera {
    private static let quality = 0.6  // text stays readable, and the file is small enough to send quickly

    private var filters: [CGDirectDisplayID: SCContentFilter] = [:]

    public init() {}

    /// Forgets what it knows about the displays. Needed when one is added or removed.
    public func reset() { filters = [:] }

    /// The first picture after launch takes 400 ms, later ones 55. Take that one before the user needs it.
    public func warmUp(_ display: Display) async { _ = try? await picture(of: display, size: CGSize(width: 64, height: 40)) }

    /// - Parameter region: part of the display in screen points; nil for all of it.
    func picture(of display: Display, size: CGSize, region: CGRect? = nil) async throws -> Data {
        let configuration = Self.configuration(size)
        if let region { configuration.sourceRect = region.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY) }
        do {
            return try await Self.shoot(try await filter(for: display), configuration)
        } catch let error as HandsError {
            throw error
        } catch {
            filters[display.id] = nil  // the display may have changed under us
            return try await Self.shoot(try await filter(for: display), configuration)
        }
    }

    /// One window, even when others cover it.
    func picture(ofWindow number: Int, size: CGSize) async throws -> Data {
        let content = try await Self.content(onScreenOnly: false)
        guard let window = content.windows.first(where: { Int($0.windowID) == number }) else { throw HandsError("The window is gone.") }
        let configuration = Self.configuration(size)
        configuration.ignoreShadowsSingleWindow = true
        return try await Self.shoot(SCContentFilter(desktopIndependentWindow: window), configuration)
    }

    private func filter(for display: Display) async throws -> SCContentFilter {
        if let known = filters[display.id] { return known }
        let content = try await Self.content(onScreenOnly: true)
        guard let match = content.displays.first(where: { $0.displayID == display.id }) else { throw HandsError("That display is gone.") }
        let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: match, excludingApplications: own, exceptingWindows: [])
        if !own.isEmpty { filters[display.id] = filter }  // before its first window is up, Jarvis cannot be excluded yet
        return filter
    }

    private static func content(onScreenOnly: Bool) async throws -> SCShareableContent {
        do {
            return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: onScreenOnly)
        } catch let error as SCStreamError where error.code == .userDeclined {
            throw HandsError("I can't see the screen. Allow Jarvis under System Settings > Privacy & Security > Screen & System Audio Recording.")
        }
    }

    private static func configuration(_ size: CGSize) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = Int(size.width)
        configuration.height = Int(size.height)
        configuration.showsCursor = false
        configuration.captureResolution = .best
        return configuration
    }

    private static func shoot(_ filter: SCContentFilter, _ configuration: SCStreamConfiguration) async throws -> Data {
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw HandsError("The screenshot could not be saved.") }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(file) else { throw HandsError("The screenshot could not be saved.") }
        return data as Data
    }
}
