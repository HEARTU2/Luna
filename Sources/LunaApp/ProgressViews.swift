import LunaCore
import SwiftUI

/// Luna's one progress presentation: what's happening, a native bar, and a percentage when Luna can
/// measure it. Below the bar, the measured amount on the left and the time spent on this step on the
/// right, so a step that stops moving is easy to see.
struct OperationProgress: View {
    let label: String
    /// 0...1, or nil for work Luna can't measure (the bar then runs indeterminate).
    let fraction: Double?
    var detail: String?
    /// When the current step began. Shows a running clock.
    var since: Date?
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(label)
                    .font(compact ? .callout : .body)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let fraction {
                    Text(fraction, format: .percent.precision(.fractionLength(0)))
                        .font(compact ? .callout : .body)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .contentTransition(.numericText(value: fraction))
                }
            }
            Group {
                if let fraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView()
                }
            }
            .progressViewStyle(.linear)
            .controlSize(compact ? .small : .regular)
            .accessibilityHidden(true)
            if detail != nil || since != nil {
                HStack(spacing: 12) {
                    if let detail {
                        Text(detail)
                    }
                    Spacer(minLength: 0)
                    if let since {
                        TimelineView(.periodic(from: since, by: 1)) { context in
                            Text(elapsed(since, context.date))
                        }
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
        }
        .animation(.smooth(duration: 0.4), value: fraction)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: String {
        var parts: [String] = []
        if let fraction { parts.append(fraction.formatted(.percent.precision(.fractionLength(0)))) }
        if let detail { parts.append(detail) }
        return parts.joined(separator: ", ")
    }

    private func elapsed(_ start: Date, _ now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        return Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

extension ByteProgress {
    /// "12.4 MB of 340 MB", or "12.4 MB" when the total isn't known.
    var description: String {
        let received = ByteCountFormatter.string(fromByteCount: received, countStyle: .file)
        guard let expected else { return received }
        return "\(received) of \(ByteCountFormatter.string(fromByteCount: max(expected, self.received), countStyle: .file))"
    }
}
