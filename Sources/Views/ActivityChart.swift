import SwiftUI

struct ActivityChart: View {
    let lanes: ActivityWindow.Lanes
    let now: Date
    @State private var hovered: Provider?

    private let span = ActivityWindow.span
    private let labelWidth: CGFloat = 30
    private let totalWidth: CGFloat = 61

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("ACTIVITY").tracking(1.7).foregroundStyle(Color.muted)
                Spacer()
                Text(headline).monospacedDigit()
                    .foregroundStyle(hovered == nil ? Color.muted : Color.ink)
            }
            .font(.system(size: 10, weight: .medium))
            .frame(height: 14)
            Spacer(minLength: 0)
            lane(.claude)
            lane(.codex)
            lane(.agy)
            Spacer(minLength: 0)
            axis
        }
        .frame(width: 340, height: 112)
    }

    private var headline: String {
        guard let p = hovered else { return "Last 24h" }
        let total = seconds(merged(p))
        return total > 0 ? "\(p.rawValue) · \(format(total)) active" : "\(p.rawValue) · No activity"
    }

    private func lane(_ p: Provider) -> some View {
        let spans: [DateInterval] = merged(p)
        let total: TimeInterval = seconds(spans)
        let tint: Color =
            switch p {
            case .claude: Color(red: 1, green: 0.54, blue: 0.36)
            case .codex: Color(red: 0.49, green: 0.57, blue: 1)
            case .agy: Color(red: 0.26, green: 0.83, blue: 0.94)
            }
        let summary: String =
            total > 0 ? "\(format(total)) active in the last 24 hours" : "No activity in the last 24 hours"
        return HStack(spacing: 0) {
            ProviderMark(provider: p)
                .frame(width: 18, height: 18)
                .opacity(total > 0 ? 1 : 0.52)
                .frame(width: labelWidth, alignment: .leading)
            Canvas { context, size in
                draw(spans, tint: tint, context: context, size: size)
            }
            .frame(height: 22)
            Text(total > 0 ? format(total) : "—")
                .font(.system(size: 10)).monospacedDigit()
                .foregroundStyle(total > 0 ? tint : Color.muted)
                .frame(width: totalWidth, alignment: .trailing)
        }
        .frame(height: 24)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hovered = p } else if hovered == p { hovered = nil }
        }
        .help("\(p.rawValue): \(summary)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(p.rawValue)
        .accessibilityValue(summary)
    }

    private var axis: some View {
        ZStack {
            Text("−24h").frame(maxWidth: .infinity, alignment: .leading)
            Text("−12h").frame(maxWidth: .infinity, alignment: .center)
            Text("Now").frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 9)).monospacedDigit()
        .foregroundStyle(Color.muted)
        .padding(.leading, labelWidth)
        .padding(.trailing, totalWidth)
        .frame(height: 12)
        .accessibilityHidden(true)
    }

    private func draw(_ spans: [DateInterval], tint: Color, context: GraphicsContext, size: CGSize) {
        let track = CGRect(x: 0, y: size.height / 2 - 0.5, width: size.width, height: 1)
        context.fill(Path(track), with: .color(Color.ink.opacity(0.12)))
        for i in 0...4 {
            let x: CGFloat = (size.width - 1) * CGFloat(i) / 4
            let tick = CGRect(x: x, y: size.height / 2 - 3, width: 1, height: 6)
            context.fill(Path(tick), with: .color(Color.ink.opacity(0.14)))
        }
        let origin: Date = now.addingTimeInterval(-span)
        for s in spans {
            let w: CGFloat = max(2, size.width * CGFloat(s.duration / span))
            let raw: CGFloat = size.width * CGFloat(s.start.timeIntervalSince(origin) / span)
            let bar = CGRect(x: min(raw, size.width - w), y: size.height / 2 - 6, width: w, height: 12)
            let shape = Path(roundedRect: bar, cornerRadius: min(2.5, w / 2))
            context.fill(shape, with: .color(tint))
        }
    }

    private func merged(_ p: Provider) -> [DateInterval] {
        lanes[p] ?? []
    }

    private func seconds(_ spans: [DateInterval]) -> TimeInterval { spans.reduce(0) { $0 + $1.duration } }

    private func format(_ t: TimeInterval) -> String {
        let s = max(1, Int(t.rounded()))
        if s >= 3600 { return String(format: "%dh %02dm", s / 3600, s / 60 % 60) }
        return s < 60 ? "\(s)s" : String(format: "%dm %02ds", s / 60, s % 60)
    }
}
