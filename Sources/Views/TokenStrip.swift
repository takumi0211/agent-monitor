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

    private func item(_ label: String, _ count: Int?, _ description: String, _ tint: Color) -> some View {
        let prefix = totals.partial ? "≥" : ""
        let exact = count.map { prefix + $0.formatted() } ?? "—"
        let short =
            count.map { n in
                prefix
                    + (n < 10000
                        ? n.formatted()
                        : n.formatted(
                            .number.notation(.compactName).precision(.significantDigits(1...3)).rounded(
                                rule: totals.partial ? .down : .toNearestOrEven)))
            } ?? "—"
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
