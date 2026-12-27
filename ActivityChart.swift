import SwiftUI

struct ActivityChart: View {
    let rows: [Session]
    let now: Date
    @State private var hovered: Provider?

    private let span: TimeInterval = 3600
    private let labelWidth: CGFloat = 76
    private let totalWidth: CGFloat = 52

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
        guard let p = hovered else { return "Last hour" }
        let total = seconds(merged(p))
        return total > 0 ? "\(p.rawValue) · \(format(total)) active" : "\(p.rawValue) · No activity"
    }

    private func lane(_ p: Provider) -> some View {
        let spans: [DateInterval] = merged(p)
        let total: TimeInterval = seconds(spans)
        let tint: Color = p == .agy ? Color(red:0.64,green:0.76,blue:0.83) : p == .claude ? Color.accentInk : Color.ink
        let summary: String = total > 0 ? "\(format(total)) active in the last hour" : "No activity in the last hour"
        return HStack(spacing: 0) {
            Text(p.rawValue)
                .font(.system(size: 11))
                .foregroundStyle(total > 0 ? Color.ink : Color.muted)
                .frame(width: labelWidth, alignment: .leading)
            Canvas { context, size in
                draw(spans, tint: tint, context: context, size: size)
            }
            .frame(height: 22)
            Text(total > 0 ? format(total) : "—")
                .font(.system(size: 10)).monospacedDigit()
                .foregroundStyle(Color.muted)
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
            Text("−60m").frame(maxWidth: .infinity, alignment: .leading)
            Text("−30m").frame(maxWidth: .infinity, alignment: .center)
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
        let window = DateInterval(start: now.addingTimeInterval(-span), end: now)
        var clipped: [DateInterval] = []
        for row in rows where row.provider == p {
            for i in row.intervals {
                if let c = i.intersection(with: window), c.duration > 0 { clipped.append(c) }
            }
        }
        clipped.sort { $0.start < $1.start }
        var result: [DateInterval] = []
        for c in clipped {
            if let last = result.last, c.start <= last.end {
                result[result.count - 1] = DateInterval(start: last.start, end: max(last.end, c.end))
            } else { result.append(c) }
        }
        return result
    }

    private func seconds(_ spans: [DateInterval]) -> TimeInterval { spans.reduce(0) { $0 + $1.duration } }

    private func format(_ t: TimeInterval) -> String {
        let s = max(1, Int(t.rounded()))
        return s < 60 ? "\(s)s" : String(format: "%dm %02ds", s / 60, s % 60)
    }
}
