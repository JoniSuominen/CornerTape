import CornerCore
import SwiftUI

struct MeasureScreen: View {
    @StateObject private var controller = ARController()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @State private var controlsHeight: CGFloat = 0
    @State private var resultFrame: CGRect?

    var body: some View {
        ZStack { content }
            .statusBarHidden()
            .persistentSystemOverlays(.hidden)
            .onChange(of: reduceMotion, initial: true) { controller.reduceMotion = reduceMotion }
            .task { await controller.start() }
    }

    @ViewBuilder private var content: some View {
        switch controller.phase {
        case .askCamera:
            Color.black.ignoresSafeArea()
        case .cameraDenied:
            ContentUnavailableView {
                Label("Camera access is off", systemImage: "camera")
            } description: {
                Text("CornerTape measures with the camera and LiDAR.")
            } actions: {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
        case .noLidar:
            ContentUnavailableView("CornerTape needs an iPhone with LiDAR.", systemImage: "ruler")
        case .failed:
            ContentUnavailableView {
                Label("The camera stopped", systemImage: "camera")
            } actions: {
                Button("Try again", action: controller.retry)
            }
        case .measuring:
            measuring
        }
    }

    private var measuring: some View {
        ZStack {
            CameraView(controller: controller, loupeShown: controller.loupe != nil, controlsHeight: controlsHeight,
                       resultMoved: { resultFrame = $0 })
                .ignoresSafeArea()
            if let loupe = controller.loupe {
                Loupe(image: loupe)
                    .padding(.top, Layout.belowTop)
                    .padding(.trailing, Layout.side)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            if let length = controller.ui.finalLength, let resultFrame {
                spokenResult(length, over: resultFrame)
            }
            controls
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            if let message = controller.ui.message {
                MessageCapsule(message: message)
            }
            ControlRow(ui: controller.ui, add: controller.add, undo: controller.undo, toggleSnap: controller.toggleSnap)
        }
        .padding(.bottom, 24)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { controlsHeight = $0 }
    }

    /// VoiceOver does not see the overlay, and Apple does not promise it would reach a label in a view
    /// that takes no touches, so this clear element lies over the drawn one.
    private func spokenResult(_ length: Float, over frame: CGRect) -> some View {
        Color.clear
            .frame(width: frame.width, height: frame.height)
            .accessibilityElement()
            .accessibilityLabel("Distance, \(spokenLength(length))")
            .accessibilityAddTraits(.isStaticText)
            .allowsHitTesting(false)
            // The overlay's coordinates are the whole screen's.
            .position(x: frame.midX, y: frame.midY)
            .ignoresSafeArea()
    }
}

/// The pixels under the marker, enlarged: a centimetre far away is only a few points on screen.
private struct Loupe: View {
    let image: CGImage

    var body: some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(.high)
            .frame(width: Layout.loupeSide, height: Layout.loupeSide)
            .overlay(GapPlus().stroke(.yellow, lineWidth: 1.5))
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct GapPlus: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (x, y) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1)] as [(CGFloat, CGFloat)] {
            path.move(to: CGPoint(x: rect.midX + x * 4, y: rect.midY + y * 4))
            path.addLine(to: CGPoint(x: rect.midX + x * 14, y: rect.midY + y * 14))
        }
        return path
    }
}
