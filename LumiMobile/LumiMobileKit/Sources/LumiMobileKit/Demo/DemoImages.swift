import CoreGraphics
import Foundation
import ImageIO

/// The picture demo mode's Claude `Read`s: a letter board drawn in code.
enum DemoImages {
    static let boardID = "demo-board"

    static func board() -> Data? {
        let cell = 90, columns = 6, rows = 4, gap = 10
        let width = columns * cell + gap, height = rows * cell + gap
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0.10, green: 0.10, blue: 0.18, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for row in 0..<rows {
            for column in 0..<columns where row < 2 || (row + column) % 3 != 0 {
                // The bottom row sits too low — the bug the demo talks about.
                let y = row * cell + gap - (row == 0 ? gap * 2 : 0)
                context.setFillColor(CGColor(red: 0.65, green: 0.55 - 0.08 * Double(row), blue: 0.98, alpha: 1))
                context.fill(CGRect(x: column * cell + gap, y: y, width: cell - gap, height: cell - gap))
            }
        }
        let output = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
