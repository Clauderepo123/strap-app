import SwiftUI

// What the widgets look like: a white outline with the number under it, on black.
enum WakeMetric: CaseIterable {
    case sleep, recovery, strain

    var shape: (CGPoint, [[CGFloat]]) {
        switch self {
        case .sleep: return WakeShape.moon
        case .recovery: return WakeShape.heart
        case .strain: return WakeShape.flame
        }
    }
    var name: String {
        switch self {
        case .sleep: return "Sleep"
        case .recovery: return "Recovery"
        case .strain: return "Strain"
        }
    }
    func value(_ n: WidgetNumbers) -> String {
        switch self {
        case .sleep: return n.sleep
        case .recovery: return n.recovery
        case .strain: return n.strain
        }
    }
    var percent: Bool { self != .strain }
}

struct WakeOutline: Shape {
    let metric: WakeMetric
    func path(in r: CGRect) -> Path {
        let k = min(r.width, r.height) / 100, o = CGPoint(x: r.midX - 50 * k, y: r.midY - 50 * k)
        let at: (CGFloat, CGFloat) -> CGPoint = { CGPoint(x: o.x + $0 * k, y: o.y + $1 * k) }
        var p = Path()
        let (start, curves) = metric.shape
        p.move(to: at(start.x, start.y))
        for c in curves { p.addCurve(to: at(c[4], c[5]), control1: at(c[0], c[1]), control2: at(c[2], c[3])) }
        p.closeSubpath()
        return p
    }
}

struct WakeCell: View {
    let metric: WakeMetric
    let numbers: WidgetNumbers
    let art: CGFloat
    let size: CGFloat

    var body: some View {
        let v = metric.value(numbers), has = v != "–"
        VStack(spacing: size * 0.3) {
            WakeOutline(metric: metric)
                .stroke(Color.white, style: StrokeStyle(lineWidth: art * 0.075, lineCap: .round, lineJoin: .round))
                .frame(width: art, height: art)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(v).font(.custom("WakeNumbers-Bold", fixedSize: size)).tracking(-size * 0.035)
                if metric.percent && has {
                    Text("%").font(.custom("WakeNumbers-Bold", fixedSize: size * 0.55)).opacity(0.55)
                }
            }
            .foregroundColor(.white)
            .lineLimit(1)
            .fixedSize()
        }
        .opacity(has ? 1 : 0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metric.name)
        .accessibilityValue(has ? v + (metric.percent ? " percent" : "") : "No data yet")
    }
}

struct WakeSmallView: View {
    let metric: WakeMetric
    let numbers: WidgetNumbers
    var body: some View { WakeCell(metric: metric, numbers: numbers, art: 68, size: 40).frame(maxWidth: .infinity, maxHeight: .infinity) }
}

struct WakeWideView: View {
    let numbers: WidgetNumbers
    var body: some View {
        HStack(spacing: 0) {
            ForEach(WakeMetric.allCases, id: \.self) { WakeCell(metric: $0, numbers: numbers, art: 58, size: 32).frame(maxWidth: .infinity) }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// The round one on the Lock Screen.
struct WakeRoundView: View {
    let metric: WakeMetric
    let numbers: WidgetNumbers
    var body: some View { WakeCell(metric: metric, numbers: numbers, art: 23, size: 17) }
}
