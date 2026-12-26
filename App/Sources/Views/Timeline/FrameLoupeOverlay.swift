import CoreGraphics
import SwiftUI

/// A pixel-sharp macOS SwiftUI magnifying loupe for inspecting paused video frames
/// (e.g., verifying license plate legibility before capturing an evidence frame).
@MainActor
struct FrameLoupeOverlay: View {
    let image: CGImage?
    let normalizedPoint: CGPoint
    let zoomFactor: CGFloat
    let size: CGSize

    init(
        image: CGImage?,
        normalizedPoint: CGPoint,
        zoomFactor: CGFloat = 3.0,
        size: CGSize = CGSize(width: 216, height: 156)
    ) {
        self.image = image
        self.normalizedPoint = normalizedPoint
        self.zoomFactor = zoomFactor
        self.size = size
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        if let sample = makeSample() {
            ZStack(alignment: .bottomTrailing) {
                Image(decorative: sample.croppedImage, scale: 1.0)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: size.width, height: size.height)

                ReticleCrosshair(
                    center: CGPoint(
                        x: sample.reticleNormalized.x * size.width,
                        y: sample.reticleNormalized.y * size.height
                    )
                )

                // Compact zoom & pixel coordinate readout
                HStack(spacing: 5) {
                    Text(String(format: "%.1f×", sample.effectiveZoom))
                        .fontWeight(.semibold)
                    Text("·")
                        .foregroundStyle(.white.opacity(0.55))
                    Text("\(sample.pixelX), \(sample.pixelY)")
                        .foregroundStyle(.white.opacity(0.85))
                }
                .font(.system(size: 10, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.black.opacity(0.72), in: Capsule())
                .padding(7)
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .overlay(
                shape
                    .strokeBorder(.black.opacity(0.75), lineWidth: 3)
            )
            .overlay(
                shape
                    .strokeBorder(.white.opacity(0.92), lineWidth: 1.25)
            )
            .shadow(color: .black.opacity(0.55), radius: 14, x: 0, y: 6)
            .allowsHitTesting(false)
        }
    }

    private struct LoupeSample {
        let croppedImage: CGImage
        let reticleNormalized: CGPoint
        let effectiveZoom: CGFloat
        let pixelX: Int
        let pixelY: Int
    }

    private func makeSample() -> LoupeSample? {
        guard let image, image.width > 0, image.height > 0 else {
            return nil
        }

        let safeZoom = max(1.0, zoomFactor)
        let imgW = CGFloat(image.width)
        let imgH = CGFloat(image.height)

        let clampedX = min(max(normalizedPoint.x, 0.0), 1.0)
        let clampedY = min(max(normalizedPoint.y, 0.0), 1.0)

        let cropW = min(imgW, max(16.0, (size.width / safeZoom).rounded(.down)))
        let cropH = min(imgH, max(16.0, (size.height / safeZoom).rounded(.down)))

        let centerPixelX = clampedX * imgW
        let centerPixelY = clampedY * imgH

        let originX = min(max(0.0, (centerPixelX - cropW / 2.0).rounded()), max(0.0, imgW - cropW))
        let originY = min(max(0.0, (centerPixelY - cropH / 2.0).rounded()), max(0.0, imgH - cropH))

        let cropRect = CGRect(x: originX, y: originY, width: cropW, height: cropH).integral
        guard cropRect.width >= 1, cropRect.height >= 1,
              let cropped = image.cropping(to: cropRect) else {
            return nil
        }

        let reticleX = min(max((centerPixelX - cropRect.minX) / cropRect.width, 0.0), 1.0)
        let reticleY = min(max((centerPixelY - cropRect.minY) / cropRect.height, 0.0), 1.0)

        return LoupeSample(
            croppedImage: cropped,
            reticleNormalized: CGPoint(x: reticleX, y: reticleY),
            effectiveZoom: safeZoom,
            pixelX: min(max(Int(centerPixelX.rounded()), 0), image.width - 1),
            pixelY: min(max(Int(centerPixelY.rounded()), 0), image.height - 1)
        )
    }
}

/// Crisp open-center reticle crosshair so inspected license plate characters stay unobstructed.
@MainActor
private struct ReticleCrosshair: View {
    let center: CGPoint
    private let gapRadius: CGFloat = 9
    private let armLength: CGFloat = 14

    var body: some View {
        Canvas { context, _ in
            var path = Path()
            // Left arm
            path.move(to: CGPoint(x: center.x - gapRadius - armLength, y: center.y))
            path.addLine(to: CGPoint(x: center.x - gapRadius, y: center.y))
            // Right arm
            path.move(to: CGPoint(x: center.x + gapRadius, y: center.y))
            path.addLine(to: CGPoint(x: center.x + gapRadius + armLength, y: center.y))
            // Top arm
            path.move(to: CGPoint(x: center.x, y: center.y - gapRadius - armLength))
            path.addLine(to: CGPoint(x: center.x, y: center.y - gapRadius))
            // Bottom arm
            path.move(to: CGPoint(x: center.x, y: center.y + gapRadius))
            path.addLine(to: CGPoint(x: center.x, y: center.y + gapRadius + armLength))

            // Center open box
            let boxRect = CGRect(
                x: center.x - gapRadius,
                y: center.y - gapRadius,
                width: gapRadius * 2,
                height: gapRadius * 2
            )
            let boxPath = Path(roundedRect: boxRect, cornerRadius: 3)

            // Dark outline for contrast on bright daylight plates
            context.stroke(path, with: .color(.black.opacity(0.65)), lineWidth: 2.5)
            context.stroke(boxPath, with: .color(.black.opacity(0.65)), lineWidth: 2.2)

            // High-visibility amber/white inner reticle
            context.stroke(path, with: .color(Color.yellow.opacity(0.9)), lineWidth: 1.0)
            context.stroke(boxPath, with: .color(.white.opacity(0.92)), lineWidth: 1.0)
        }
        .allowsHitTesting(false)
    }
}
