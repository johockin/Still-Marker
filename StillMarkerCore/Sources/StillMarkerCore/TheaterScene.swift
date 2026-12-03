import SwiftUI

/// Shared by the live theater and headless render tests.
public struct TheaterScene: View {
    public let frames: [Frame]
    public let transport: TheaterState
    public let image: NSImage?
    public let filename: String
    public let progress: Double
    public let picks: [Frame]
    public let bloomID: UUID?
    public let remaining: Double?
    public let pick: (Frame) -> Void
    public let cancel: () -> Void
    private let gold = Color(red: 0.85, green: 0.7, blue: 0.35)

    public init(frames: [Frame], transport: TheaterState, image: NSImage? = nil,
                filename: String, progress: Double, picks: [Frame], bloomID: UUID? = nil,
                remaining: Double? = nil, pick: @escaping (Frame) -> Void, cancel: @escaping () -> Void) {
        self.frames = frames; self.transport = transport; self.image = image
        self.filename = filename; self.progress = progress; self.picks = picks
        self.bloomID = bloomID; self.remaining = remaining; self.pick = pick; self.cancel = cancel
    }
    private var current: Frame? {
        frames.indices.contains(transport.scrubIndex) ? frames[transport.scrubIndex] : nil
    }
    public var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black
                if let current {
                    Image(nsImage: image ?? current.thumbnail)
                        .resizable().aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(current.id).transition(.opacity)
                }
                RadialGradient(colors: [.clear, .black.opacity(0.28)], center: .center,
                               startRadius: geometry.size.width * 0.2,
                               endRadius: geometry.size.width * 0.7)
                    .allowsHitTesting(false)
                Canvas { context, size in
                    // Deterministic, static grain: no animation or distraction.
                    for i in 0..<1800 {
                        let x = CGFloat((i * 127) % 997) / 997 * size.width
                        let y = CGFloat((i * 239) % 991) / 991 * size.height
                        context.fill(Path(CGRect(x: x, y: y, width: 1, height: 1)), with: .color(.white.opacity(0.025)))
                    }
                }.allowsHitTesting(false)
                VStack(spacing: 12) {
                    header
                    Spacer()
                    strip
                    HStack {
                        Text(current?.formattedTimestamp ?? "")
                        if transport.isPaused { Text("Paused").foregroundStyle(gold) }
                        Spacer()
                        Text("P / Space pick · ← → scrub · Return resume · Esc grid")
                        Button("Cancel", action: cancel).buttonStyle(.plain)
                            .keyboardShortcut(".", modifiers: .command)
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
                }.padding(24)
                VStack { Spacer(); GeometryReader { proxy in
                    Rectangle().fill(gold.opacity(0.7))
                        .frame(width: proxy.size.width * min(1, max(0, progress)))
                }.frame(height: 2).background(.white.opacity(0.06)) }
            }
            .animation(.easeInOut(duration: 0.35), value: current?.id)
        }
        .background(.black)
    }
    private var header: some View {
        HStack(alignment: .top) {
            Text(filename).lineLimit(1).truncationMode(.middle)
            Spacer()
            VStack(alignment: .trailing, spacing: 5) {
                Text("\(frames.count) frames · \(Int(min(1, max(0, progress)) * 100))%")
                if !picks.isEmpty { Text("picks: \(picks.count)").foregroundStyle(gold) }
                if let remaining { Text("about \(max(1, Int(ceil(remaining / 60)))) min remaining") }
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .foregroundStyle(.white.opacity(0.6))
    }
    private var strip: some View {
        HStack(spacing: 4) {
            ForEach(Array(transport.stripWindow), id: \.self) { index in
                if frames.indices.contains(index) {
                    thumbnail(frames[index], active: index == transport.scrubIndex)
                }
            }
        }.frame(maxWidth: 940).frame(maxWidth: .infinity)
    }
    private func thumbnail(_ frame: Frame, active: Bool) -> some View {
        let picked = picks.contains { abs($0.timestamp - frame.timestamp) < 0.01 }
        return Button { pick(frame) } label: {
            Image(nsImage: frame.thumbnail).resizable().aspectRatio(contentMode: .fit)
                .frame(maxWidth: 74).frame(height: 42)
                .background(.black.opacity(0.3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(active ? .white.opacity(0.6) : .clear))
                .overlay(alignment: .bottomTrailing) {
                    if picked {
                        Circle().fill(gold).frame(width: 6, height: 6).padding(4)
                            .shadow(color: gold.opacity(bloomID == frame.id ? 1 : 0), radius: 9)
                            .scaleEffect(bloomID == frame.id ? 1.6 : 1)
                    }
                }
                .opacity(active || picked ? 0.95 : 0.48)
        }.buttonStyle(.plain).help(frame.formattedTimestamp)
            .accessibilityLabel("Pick frame at \(frame.formattedTimestamp)")
    }
}
