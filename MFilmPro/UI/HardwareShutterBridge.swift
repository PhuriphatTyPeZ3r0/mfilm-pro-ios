import AVKit
import SwiftUI
import UIKit

/// Invisible UIKit bridge hosting Apple's official AVCaptureEventInteraction (iOS 17.2+)
/// so pressing Hardware Volume Up or Volume Down fires the M-Film shutter cleanly
/// with zero system volume HUD overlay. Safely no-ops on iOS 16.
struct HardwareShutterBridge: UIViewRepresentable {
    let onShutter: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onShutter: onShutter)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        #if !targetEnvironment(simulator)
        if #available(iOS 17.2, *) {
            let interaction = AVCaptureEventInteraction { event in
                if event.phase == .ended {
                    context.coordinator.onShutter()
                }
            }
            view.addInteraction(interaction)
        }
        #endif
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onShutter = onShutter
    }

    final class Coordinator {
        var onShutter: () -> Void
        init(onShutter: @escaping () -> Void) {
            self.onShutter = onShutter
        }
    }
}
