import CGVirtualDisplayPrivate
import CoreGraphics
import Foundation
import Observation

/// Creates a software display that macOS treats like a real monitor. With the lid
/// closed it gives Screen Sharing / remote desktop clients a proper screen to draw.
/// The display exists exactly as long as the `CGVirtualDisplay` object is alive.
@MainActor @Observable
final class VirtualDisplayManager {
    private(set) var displayID: CGDirectDisplayID?
    private(set) var activePreset: DisplayPreset?
    private(set) var activeHiDPI = false
    /// Created by the lid-close automation (and so removed again when the lid opens).
    private(set) var createdAutomatically = false

    @ObservationIgnored private var display: CGVirtualDisplay?

    var isActive: Bool { displayID != nil }

    enum Failure: LocalizedError {
        case unavailable
        var errorDescription: String? { "macOS refused to create the virtual display." }
    }

    func create(preset: DisplayPreset, hiDPI: Bool, refreshRate: Int, automatic: Bool) throws {
        destroy()

        let scale = hiDPI ? 2 : 1
        let pixelsWide = preset.width * scale
        let pixelsHigh = preset.height * scale
        // Report a plausible physical size (~110 points per inch) so macOS picks sane defaults.
        let mmPerPoint = 25.4 / 110.0

        let descriptor = CGVirtualDisplayDescriptor()
        descriptor.setDispatchQueue(DispatchQueue.main)
        descriptor.name = "Vigil Virtual Display"
        descriptor.maxPixelsWide = UInt32(pixelsWide)
        descriptor.maxPixelsHigh = UInt32(pixelsHigh)
        descriptor.sizeInMillimeters = CGSize(width: Double(preset.width) * mmPerPoint,
                                              height: Double(preset.height) * mmPerPoint)
        descriptor.vendorID = 0x5647   // "VG"
        descriptor.productID = 0x0001
        descriptor.serialNum = 0x0001
        descriptor.terminationHandler = { [weak self] _, _ in
            Task { @MainActor in self?.handleTermination() }
        }

        guard let display = CGVirtualDisplay(descriptor: descriptor), display.displayID != 0 else {
            throw Failure.unavailable
        }

        let settings = CGVirtualDisplaySettings()
        settings.hiDPI = hiDPI ? 1 : 0
        var modes = [CGVirtualDisplayMode(width: UInt32(pixelsWide), height: UInt32(pixelsHigh),
                                          refreshRate: Double(refreshRate))]
        if hiDPI {
            modes.append(CGVirtualDisplayMode(width: UInt32(preset.width), height: UInt32(preset.height),
                                              refreshRate: Double(refreshRate)))
        }
        settings.modes = modes
        guard display.apply(settings) else { throw Failure.unavailable }

        self.display = display
        displayID = display.displayID
        activePreset = preset
        activeHiDPI = hiDPI
        createdAutomatically = automatic

        if hiDPI { selectHiDPIMode(for: preset, attempts: 10) }
    }

    func destroy() {
        display = nil // releasing the object removes the display
        displayID = nil
        activePreset = nil
        createdAutomatically = false
    }

    private func handleTermination() {
        display = nil
        displayID = nil
        activePreset = nil
        createdAutomatically = false
    }

    /// macOS defaults to the 1× mode; switch to the "looks like W×H" Retina mode once it's online.
    private func selectHiDPIMode(for preset: DisplayPreset, attempts: Int) {
        guard let id = displayID, attempts > 0 else { return }
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        let modes = (CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode]) ?? []
        if let mode = modes.first(where: {
            $0.width == preset.width && $0.height == preset.height && $0.pixelWidth == preset.width * 2
        }) {
            var config: CGDisplayConfigRef?
            if CGBeginDisplayConfiguration(&config) == .success {
                CGConfigureDisplayWithDisplayMode(config, id, mode, nil)
                CGCompleteDisplayConfiguration(config, .permanently)
            }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.selectHiDPIMode(for: preset, attempts: attempts - 1)
            }
        }
    }
}
