import AppKit
import ImageIO

private let spriteWidth = 68
private let spriteHeight = 150
let clockInk = ClockInk.sumi.color

struct PrototypeError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private func rgbaContext() -> CGContext? {
    CGContext(data: nil, width: spriteWidth, height: spriteHeight, bitsPerComponent: 8,
              bytesPerRow: spriteWidth * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
}

private func pixels(_ context: CGContext) -> [UInt8] {
    Array(UnsafeRawBufferPointer(start: context.data, count: spriteWidth * spriteHeight * 4))
}

private func isPaper(_ rgba: [UInt8], at i: Int) -> Bool {
    let red = Int(rgba[i]), green = Int(rgba[i + 1]), blue = Int(rgba[i + 2])
    return red + green + blue >= 750
}

private func paperMask(_ sprite: CGImage) throws -> CGImage {
    guard let context = rgbaContext() else { throw PrototypeError("Could not allocate a paper mask.") }
    context.draw(sprite, in: CGRect(x: 0, y: 0, width: spriteWidth, height: spriteHeight))
    let rgba = pixels(context)
    let gray = stride(from: 0, to: rgba.count, by: 4).map { i -> UInt8 in
        // Same white-paper threshold as the original scene. Foreground pieces
        // with white outlines are protected by the overlay drawn last.
        isPaper(rgba, at: i) ? 255 : 0
    }
    guard let provider = CGDataProvider(data: Data(gray) as CFData),
          let mask = CGImage(width: spriteWidth, height: spriteHeight, bitsPerComponent: 8,
                             bitsPerPixel: 8, bytesPerRow: spriteWidth, space: CGColorSpaceCreateDeviceGray(),
                             bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                             provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    else { throw PrototypeError("Could not create a paper mask.") }
    return mask
}

struct ClockArt {
    private struct Metadata: Decodable {
        struct Pose: Decodable { let board: [[Double]]; let overlay: Bool }
        let poses: [Pose]
        let digits: [[String]]
        let words: [String: [String]]
        let inset: Double
    }

    struct Sprite {
        let base: CGImage
        let overlay: CGImage?
        let mask: CGImage
        let signs: [CGPath]
        let board: CGAffineTransform

        /// Paints the sign in a normalized paper plane with y pointing down.
        func draw(in context: CGContext, rect: CGRect, digit: Int? = nil, ink: CGColor = clockInk,
                  sign: ((CGContext) -> Void)? = nil) {
            context.saveGState()
            context.interpolationQuality = .none
            context.draw(base, in: rect)
            if digit != nil || sign != nil {
                context.saveGState()
                context.clip(to: rect, mask: mask)
                context.translateBy(x: rect.minX, y: rect.maxY)
                context.scaleBy(x: rect.width / CGFloat(spriteWidth), y: -rect.height / CGFloat(spriteHeight))
                context.setShouldAntialias(false)
                context.setFillColor(ink)
                if let digit {
                    context.addPath(signs[digit])
                    context.fillPath()
                } else if let sign {
                    context.concatenate(board)
                    sign(context)
                }
                context.restoreGState()
            }
            if let overlay { context.draw(overlay, in: rect) }
            context.restoreGState()
        }
    }

    let sprites: [Sprite]
    let digits: [[String]]
    let words: [String: [String]]
    let inset: CGFloat

    init(resources: URL) throws {
        let data = try Data(contentsOf: resources.appendingPathComponent("ClockArt.json"))
        let metadata = try JSONDecoder().decode(Metadata.self, from: data)
        guard metadata.poses.count == 10, metadata.digits.count == 10,
              (0..<0.5).contains(metadata.inset),
              metadata.digits.allSatisfy({ $0.count == 14 && $0.allSatisfy { $0.count == 9 } }),
              metadata.poses.allSatisfy({ $0.board.count == 3 && $0.board.allSatisfy { $0.count == 2 } })
        else { throw PrototypeError("The bundled clock art is incomplete.") }
        digits = metadata.digits
        words = metadata.words
        inset = metadata.inset

        func image(_ name: String) throws -> CGImage {
            let url = resources.appendingPathComponent(name).appendingPathExtension("png")
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  image.width == spriteWidth && image.height == spriteHeight
            else { throw PrototypeError("Could not read the bundled image \(name).") }
            return image
        }

        sprites = try metadata.poses.enumerated().map { index, pose in
            let base = try image("pose\(index)")
            let overlay = pose.overlay ? try image("ov\(index)") : nil
            let signs = metadata.digits.map { Self.signPath(rows: $0, board: pose.board, inset: metadata.inset) }
            let a = pose.board[0], b = pose.board[1], c = pose.board[2]
            let plane = CGAffineTransform(a: b[0] - a[0], b: b[1] - a[1], c: c[0] - a[0], d: c[1] - a[1], tx: a[0], ty: a[1])
            return Sprite(base: base, overlay: overlay, mask: try paperMask(base), signs: signs, board: plane)
        }
    }

    private static func signPath(rows: [String], board: [[Double]], inset: Double) -> CGPath {
        let path = CGMutablePath()
        let scale = (1 - 2 * inset) / 14
        let xPad = (1 - 9 * scale) / 2
        func point(_ x: Int, _ y: Int) -> CGPoint {
            let u = xPad + Double(x) * scale, v = inset + Double(y) * scale
            let a = board[0], b = board[1], c = board[2]
            return CGPoint(x: a[0] + u * (b[0] - a[0]) + v * (c[0] - a[0]),
                           y: a[1] + u * (b[1] - a[1]) + v * (c[1] - a[1]))
        }
        for (y, row) in rows.enumerated() {
            for (x, pixel) in row.enumerated() where pixel == "1" {
                path.addLines(between: [point(x, y), point(x + 1, y), point(x + 1, y + 1), point(x, y + 1)])
                path.closeSubpath()
            }
        }
        return path
    }

    // Test the actual Core Graphics drawing, not only the imported metadata.
    func verifyInk() throws {
        let rect = CGRect(x: 0, y: 0, width: spriteWidth, height: spriteHeight)
        for (pose, sprite) in sprites.enumerated() {
            guard let reference = rgbaContext() else { throw PrototypeError("Cannot allocate smoke-test bitmap.") }
            sprite.draw(in: reference, rect: rect, digit: nil)
            let original = pixels(reference)
            for (digit, ink) in [(0, ClockInk.sumi), (8, .sakura), (0, .moss)] {
                guard let painted = rgbaContext() else { throw PrototypeError("Cannot allocate smoke-test bitmap.") }
                sprite.draw(in: painted, rect: rect, digit: digit, ink: ink.color)
                let result = pixels(painted)
                let expected = (ink.color.components ?? []).prefix(3).map { UInt8(($0 * 255).rounded()) }
                var foundInk = false
                for i in stride(from: 0, to: original.count, by: 4) {
                    guard original[i + 3] == result[i + 3] else { throw PrototypeError("Alpha changed on pose \(pose).") }
                    if original[i..<i + 3] != result[i..<i + 3] {
                        if result[i..<i + 3].elementsEqual(expected) { foundInk = true }
                        guard isPaper(original, at: i) else { throw PrototypeError("Ink escaped the paper on pose \(pose).") }
                    }
                }
                guard foundInk else { throw PrototypeError("No \(ink.title) ink for digit \(digit) on pose \(pose).") }
            }
        }
    }
}

func clockDigits(_ date: Date, calendar: Calendar = .autoupdatingCurrent) -> [Int] {
    let hour = calendar.component(.hour, from: date), minute = calendar.component(.minute, from: date)
    return [hour / 10, hour % 10, minute / 10, minute % 10]
}
