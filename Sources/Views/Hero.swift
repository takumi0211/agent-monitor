import SwiftUI

struct Hero: View {
    let rows: [Session]
    var hourly: Double? = nil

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
        HStack(alignment: .bottom, spacing: 38) {
            VStack(alignment: .leading, spacing: 2) {
                caption("RUNNING")
                Text(String(active.count))
                    .font(.system(size: 47, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .fixedSize()
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Running")
            .accessibilityValue(String(active.count))
            .help("現在稼働中のセッション数(Claude Code・Codex・Antigravity の合計)")

            VStack(spacing: 6) {
                metric(
                    "WAITING", String(waiting),
                    waiting > 0 ? Color(red: 0.97, green: 0.75, blue: 0.40) : Color.muted
                )
                .help("承認待ち・入力待ちのセッション数")
                metric(
                    "COST/H", hourly.map(Charge.money) ?? "—",
                    hourly == nil ? .muted : .accentInk
                )
                .help(
                    "Recorded API-equivalent change per hour · rolling window up to 10 min · needs two fresh readings"
                )
                metric("TOKEN/S", output, output == "—" ? Color.muted : Color.ink)
                    .help("稼働中セッションの合計出力速度（直近60秒の平均トークン数／秒）。≥ は一部のみ取得できた下限値、— は未取得")
            }
            .padding(.bottom, 1)
        }
        .frame(width: 340, height: 82)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .tracking(1.7)
            .foregroundStyle(Color.muted)
            .lineLimit(1)
            .fixedSize()
    }

    private func metric(_ title: String, _ value: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            caption(title)
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 16, weight: .regular, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}
