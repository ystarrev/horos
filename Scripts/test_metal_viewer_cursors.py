"""Exercise real AppKit cursor artwork without building or launching Horos."""

from pathlib import Path
import unittest

from test_planar_roi_window import declaration, run_swift


ROOT = Path(__file__).resolve().parents[1]
MODELS = (ROOT / "Horos/Sources/MetalViewer/MetalViewerModels.swift").read_text()
VIEW = (ROOT / "Horos/Sources/MetalViewer/MetalImageView.swift").read_text()
ARTWORK = declaration(MODELS, "enum MetalViewerMouseTool:") + "\n" + declaration(MODELS, "enum MetalViewerMouseToolArtwork")


class MetalViewerCursorTests(unittest.TestCase):
    def test_toolbar_images_are_independent_of_cursor_artwork(self):
        images = declaration(MODELS, "    private static func makeImage(for tool:")
        for name in ("WLWW", "Move", "Zoom", "Rotate", "Stack", "Length"):
            self.assertIn(f'return namedImage("{name}")', images)
        self.assertIn("return tumourSeedTargetImage()", images)
        self.assertIn("return roiAnchorImage(deleting: false)", images)
        self.assertIn("return roiAnchorImage(deleting: true)", images)
        cursor = declaration(MODELS, "    private static func makeCursor(for tool:")
        self.assertNotIn("image(for:", cursor)
        self.assertIn("[.measure, .tumourSeed, .roiAnchor, .deleteROIAnchor]", cursor)

    def test_all_precision_placement_paths_use_the_shared_crosshair(self):
        self.assertIn("private static let roiWindowCursor = MetalViewerMouseToolArtwork.openCenterCrosshairCursor", VIEW)
        self.assertIn("addCursorRect(bounds, cursor: MetalViewerMouseToolArtwork.openCenterCrosshairCursor)", VIEW)
        self.assertEqual(VIEW.count("MetalViewerMouseToolArtwork.openCenterCrosshairCursor.set()"), 2)
        self.assertNotIn("NSCursor.crosshair", VIEW)
        # Keep the angle-aware MPR line cursors and translation hands intact.
        self.assertIn("mprLineCursor(for: pointer).set()", VIEW)
        self.assertIn("NSCursor.openHand.set()", VIEW)

    def test_actual_cursor_pixels_hotspots_caching_and_badge_contrast(self):
        run_swift("import AppKit\n" + ARTWORK + r'''
@main struct Check {
    static func raster(_ image: NSImage) -> NSBitmapImageRep {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
            pixelsWide: Int(ceil(image.size.width * 2)), pixelsHigh: Int(ceil(image.size.height * 2)),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current!.cgContext.scaleBy(x: 2, y: 2)
        image.draw(in: NSRect(origin: .zero, size: image.size), from: .zero,
                   operation: .copy, fraction: 1, respectFlipped: false, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }

    static func checkOpenCenter(_ cursor: NSCursor) {
        let bitmap = raster(cursor.image)
        precondition(cursor.hotSpot == NSPoint(x: 8.5, y: 8.5))
        for y in 13...20 {
            for x in 13...20 {
                precondition(bitmap.colorAt(x: x, y: y)!.alphaComponent == 0,
                             "Crosshair center must not cover the target")
            }
        }
        precondition((0..<bitmap.pixelsHigh).contains { y in
            (0..<bitmap.pixelsWide).contains { x in bitmap.colorAt(x: x, y: y)!.alphaComponent > 0 }
        }, "Crosshair must be visible")
    }

    static func main() throws {
        _ = NSApplication.shared
        let precision: Set<MetalViewerMouseTool> = [.measure, .tumourSeed, .roiAnchor, .deleteROIAnchor]
        checkOpenCenter(MetalViewerMouseToolArtwork.openCenterCrosshairCursor)
        precondition(MetalViewerMouseToolArtwork.openCenterCrosshairCursor.image.size == NSSize(width: 17, height: 17))
        for tool in MetalViewerMouseTool.allCases {
            let cursor = MetalViewerMouseToolArtwork.cursor(for: tool)
            precondition(cursor === MetalViewerMouseToolArtwork.cursor(for: tool), "Cursors must stay cached")
            precondition(cursor.image.size.height == 24)
            let primaryWidth: CGFloat
            if precision.contains(tool) {
                checkOpenCenter(cursor)
                primaryWidth = 17
            } else {
                primaryWidth = 13
                precondition(cursor.hotSpot == NSPoint(x: 1.5, y: 1.5))
                let bitmap = raster(cursor.image)
                precondition(bitmap.colorAt(x: 3, y: 3)!.alphaComponent > 0,
                             "Pointer tip must be drawn at the hotspot")
                precondition(bitmap.colorAt(x: 5, y: 16)!.alphaComponent > 0,
                             "The pointer itself must be visible, not just its badge")
            }
            precondition(cursor.image.size.width == primaryWidth + 14, "Tool symbol must sit beside the pointer")
            let bitmap = raster(cursor.image)
            var lightPixels = 0
            var darkPixels = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in Int((primaryWidth + 1) * 2)..<bitmap.pixelsWide {
                    let color = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                    if color.alphaComponent > 0.1 {
                        if color.redComponent > 0.8 { lightPixels += 1 }
                        if color.redComponent < 0.2 { darkPixels += 1 }
                    }
                }
            }
            precondition(lightPixels > 0 && darkPixels > 0, "Tool badge needs light and dark contrast")
        }

        if let path = ProcessInfo.processInfo.environment["HOROS_CURSOR_PREVIEW_PATH"] {
            let tools = MetalViewerMouseTool.allCases
            let preview = NSImage(size: NSSize(width: 720, height: CGFloat(tools.count * 56 + 40)), flipped: false) { _ in
                let backgrounds: [NSColor] = [.black, .white, NSColor(calibratedWhite: 0.45, alpha: 1)]
                for (column, background) in backgrounds.enumerated() {
                    let left = CGFloat(column * 240)
                    background.setFill()
                    NSRect(x: left, y: 0, width: 240, height: CGFloat(tools.count * 56 + 40)).fill()
                    let textColor: NSColor = column == 1 ? .black : .white
                    for (row, tool) in tools.enumerated() {
                        let y = CGFloat(tools.count * 56 - row * 56)
                        let text = "\(tool)" as NSString
                        text.draw(at: NSPoint(x: left + 8, y: y), withAttributes: [.foregroundColor: textColor, .font: NSFont.systemFont(ofSize: 12)])
                        let cursor = MetalViewerMouseToolArtwork.cursor(for: tool)
                        let image = cursor.image
                        image.draw(in: NSRect(x: left + 125, y: y - 5, width: image.size.width, height: image.size.height))
                        let enlarged = NSRect(x: left + 168, y: y - 5, width: image.size.width * 2, height: image.size.height * 2)
                        NSGraphicsContext.current?.imageInterpolation = .none
                        image.draw(in: enlarged)
                    }
                }
                return true
            }
            try raster(preview).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
        }
        print("All tool cursors: compact badges, clear precision targets, accurate hotspots and cached artwork passed")
    }
}
''')


if __name__ == "__main__":
    unittest.main()
