import Foundation

public enum ResultsPresentation {
    public static func thumbnailSize(frameCount: Int, zoom: Double) -> Double {
        if zoom > 0 { return zoom }
        switch frameCount {
        case ..<60: return 220
        case ..<200: return 180
        case ..<400: return 140
        default: return 120
        }
    }

    public static func gridDescription(frameCount: Int, interval: Double, duration: Double) -> String {
        let intervalText = String(format: interval >= 1 && interval == floor(interval) ? "%.0f" : "%.1f", interval)
        let sampling = "1 every \(intervalText)s"
        guard duration > 600 else { return "\(frameCount) frames · \(sampling)" }
        let totalMinutes = Int(duration / 60)
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        let durationText = hours > 0 ? "\(hours)h \(minutes)m" : "\(minutes)m"
        return "\(frameCount) moments · \(sampling) across \(durationText)"
    }
}
