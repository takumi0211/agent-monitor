import SwiftUI

struct TokenStrip: View {
    let totals: TokenTotals
    let scope: String

    var body: some View {
        HStack(spacing: 8) {
            item("IN", totals.input, "New input, including cache writes", Color(red: 0.55, green: 0.72, blue: 1))
            item("CACHE", totals.cached, "Input read from cache", Color(red: 0.77, green: 0.64, blue: 1))
            item("OUT", totals.output, "Output", Color(red: 0.53, green: 0.85, blue: 0.68))
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.ink.opacity(0.045)))
    }

    static func compact(_ count: Int, partial: Bool = false) -> String {
        let style = FloatingPointFormatStyle<Double>.number.locale(Locale(identifier: "en_US_POSIX"))
            .precision(.significantDigits(1...3)).rounded(rule: partial ? .down : .toNearestOrEven)
        for (scale, suffix) in [(1_000_000_000, "B"), (1_000_000, "M"), (1_000, "k")] {
            if count >= scale || (!partial && Double(count) >= Double(scale) * 0.9995 && scale > 1000) {
                return (Double(count) / Double(scale)).formatted(style) + suffix
            }
        }
        return String(count)
    }

    private func item(_ label: String, _ count: Int?, _ description: String, _ tint: Color) -> some View {
        let prefix = totals.partial ? "≥" : ""
        let exact = count.map { prefix + $0.formatted() } ?? "—"
        let short = count.map { prefix + Self.compact($0, partial: totals.partial) } ?? "—"
        return HStack(spacing: 5) {
            Text(label).font(.system(size: 9, weight: .semibold)).tracking(0.6).foregroundStyle(tint)
            Text(short).font(.system(size: 13, weight: .medium, design: .rounded)).monospacedDigit()
                .foregroundStyle(count == nil ? Color.muted : Color.ink).minimumScaleFactor(0.7)
        }
        .lineLimit(1).frame(maxWidth: .infinity)
        .help("\(scope) · \(description)\n\(exact) tokens")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(scope + ", " + description).accessibilityValue(exact)
    }
}
