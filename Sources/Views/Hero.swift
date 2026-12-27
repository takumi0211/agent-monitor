import SwiftUI

struct Hero: View {
    let rows: [Session]

    private var active: [Session] { rows.filter { $0.phase == .running } }
    private var waiting: Int { rows.filter { $0.attention }.count }

    private var output: String {
        let live: [Session] = active
        let known: [Int] = live.compactMap { $0.tokens }
        guard !known.isEmpty else { return "—" }
        let total: Int = known.reduce(0, +)
        let prefix: String = known.count < live.count ? "≥" : ""
        return prefix + OutputRate.formatted(total)
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 18) {
                metric("RUNNING", String(active.count), .ink)
                metric("WAITING", String(waiting), waiting > 0 ? .orange : .muted)
                metric("TOKEN/S", output, output == "—" ? .muted : .ink)
                    .help("稼働中セッションの合計出力速度（直近60秒の平均トークン数／秒）。≥ は一部のみ取得できた下限値、— は未取得")
            }
            TokenStrip(totals: TokenTotals.sum(rows.map(\.totals)), scope: "All listed sessions")
        }.frame(width: 340, height: 82)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .tracking(1.0)
            .foregroundStyle(Color.muted)
            .lineLimit(1)
            .fixedSize()
    }

    private func metric(_ title: String, _ value: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            caption(title)

            Text(value)
                .font(.system(size: 21, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}
