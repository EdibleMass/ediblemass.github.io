import AVFoundation
import SwiftUI
import SweepCore

/// Live preview from the capture session driving the sweep.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer {
            layer as! AVCaptureVideoPreviewLayer
        }
    }
}

struct SweepView: View {
    @ObservedObject var session: SweepSession
    @Environment(\.dismiss) private var dismiss
    @State private var showingTriage = false

    private var status: SweepStatus { session.engine.status }

    var body: some View {
        ZStack {
            CameraPreview(session: session.engine.session)
                .ignoresSafeArea()

            // Candidate markers, drawn where each spot last appeared.
            GeometryReader { geometry in
                ForEach(status.candidates) { candidate in
                    CandidateMarker(candidate: candidate)
                        .position(position(of: candidate, in: geometry.size))
                }
            }
            .allowsHitTesting(false)

            VStack {
                if status.torchIneffective {
                    Banner(
                        text: "The torch is not making a difference. Turn the lights off "
                            + "and draw the curtains, or this sweep proves nothing.",
                        tint: Palette.caution)
                }
                if let error = session.engine.lastError {
                    Banner(text: error, tint: Palette.signal)
                }
                Spacer()
                controls
            }
            .padding()
        }
        .navigationTitle("Sweeping")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { session.beginSweep() }
        .onDisappear { session.endSweep() }
        .navigationDestination(isPresented: $showingTriage) {
            TriageView(session: session)
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            HStack {
                Label("\(status.candidates.count) to look at", systemImage: "viewfinder")
                Spacer()
                Text("\(status.pairsProcessed) frame pairs")
                    .foregroundStyle(.secondary)
            }
            .font(.footnote.monospacedDigit())

            Text("Move slowly, one to four metres from each surface. The app is "
                 + "watching how each bright spot behaves as your angle changes, so "
                 + "holding still tells it nothing.")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            Button {
                session.endSweep()
                showingTriage = true
            } label: {
                Text("Finish sweep").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.signal)
        }
        .padding()
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    /// Maps a candidate's last image position into view coordinates.
    ///
    /// Approximate: the processed image is downsampled and the preview is
    /// aspect-fill cropped, so the marker indicates the region rather than the
    /// exact pixel. Good enough to send someone to the right shelf, which is
    /// all this stage has to do.
    private func position(of candidate: GlintCandidate, in size: CGSize) -> CGPoint {
        let processed = status.processedSize
        guard processed.width > 0, processed.height > 0 else { return .zero }
        let normalisedX = candidate.lastImagePoint.x / processed.width
        let normalisedY = candidate.lastImagePoint.y / processed.height
        return CGPoint(x: min(max(normalisedX, 0), 1) * size.width,
                       y: min(max(normalisedY, 0), 1) * size.height)
    }
}

private struct CandidateMarker: View {
    let candidate: GlintCandidate

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Palette.signal, lineWidth: 2)
                .frame(width: 44, height: 44)
            Text("\(Int(candidate.angularSpanDegrees))°")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .background(Palette.signal, in: Capsule())
                .offset(y: 30)
        }
    }
}

private struct Banner: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(tint, in: RoundedRectangle(cornerRadius: 10))
    }
}
