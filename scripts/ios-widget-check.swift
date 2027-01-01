// Runs on the build Mac: checks how the numbers are handed over and, with "draw", draws the widgets with
// their real code.
import AppKit
import SwiftUI

@main
struct Check {
    @MainActor static func main() {
        var bad = 0
        func ok(_ name: String, _ v: Bool) { print(v ? "PASS" : "FAIL", name); if !v { bad += 1 } }

        // what sideloading tools do to the shared folder's name
        func profile(_ groups: [String]) -> Data {
            let p: [String: Any] = ["Entitlements": ["com.apple.developer.team-identifier": "AB12CD34EF", "com.apple.security.application-groups": groups]]
            let xml = try! PropertyListSerialization.data(fromPropertyList: p, format: .xml, options: 0)
            return Data([0x30, 0x82, 0xff, 0x00]) + xml + Data([0x00, 0xa0, 0x99])
        }
        let renamed = WidgetShare.entitlements(inProfile: profile(["group.other", "group.com.personal.straphr.AB12CD34EF"]))
        let g = WidgetShare.groups(renamed, info: [:])
        ok("finds the shared folder under its new name", g.first == WidgetShare.baseGroup && g.dropFirst().first == "group.com.personal.straphr.AB12CD34EF" && g.last == "group.other")
        ok("works with no profile at all", WidgetShare.groups(WidgetShare.entitlements(inProfile: Data("nothing".utf8)), info: [:]) == [WidgetShare.baseGroup])
        let n = WidgetNumbers(day: "2027-01-01", sleep: "55", recovery: "62", strain: "9.3", at: 5)
        ok("numbers survive being saved", (try? JSONDecoder().decode(WidgetNumbers.self, from: JSONEncoder().encode(n))) == n)
        var later = n; later.at = 9
        ok("same numbers aren't sent twice", n.same(as: later) && !n.same(as: nil))

        ok("number font loads", CTFontManagerRegisterFontsForURL(URL(fileURLWithPath: "ios-widget/WakeNumbers-Bold.ttf") as CFURL, .process, nil) && NSFont(name: "WakeNumbers-Bold", size: 20) != nil)
        guard CommandLine.arguments.contains("draw") else { exit(bad == 0 ? 0 : 1) }

        let full = WidgetNumbers(day: "", sleep: "100", recovery: "100", strain: "20.8", at: 0), none = WidgetNumbers(day: "", sleep: "–", recovery: "–", strain: "0.4", at: 0)
        func tile<V: View>(_ v: V, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat = 26) -> some View { v.frame(width: w, height: h).background(Color.black).clipShape(RoundedRectangle(cornerRadius: r, style: .continuous)) }
        let sheet = VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 18) { ForEach(WakeMetric.allCases, id: \.self) { tile(WakeSmallView(metric: $0, numbers: n), 170, 170) } }
            HStack(spacing: 18) { tile(WakeWideView(numbers: n), 364, 170); tile(WakeSmallView(metric: .recovery, numbers: full), 170, 170) }
            HStack(spacing: 18) { tile(WakeWideView(numbers: full), 364, 170); ForEach(WakeMetric.allCases, id: \.self) { tile(WakeRoundView(metric: $0, numbers: n), 72, 72, 36) } }
            HStack(spacing: 18) { tile(WakeWideView(numbers: none), 364, 170); tile(WakeWideView(numbers: full), 329, 155); tile(WakeSmallView(metric: .sleep, numbers: full), 141, 141) }
        }.padding(24).background(Color(white: 0.16))
        // Into a plain bitmap, as some build Macs have no graphics chip. Printed too, to look at from the log.
        var png: Data?
        ImageRenderer(content: sheet).render { size, draw in
            guard let c = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            c.scaleBy(x: 2, y: 2)
            draw(c)
            png = c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        }
        ok("draws the widgets", png != nil)
        if let d = png {
            try? d.write(to: URL(fileURLWithPath: "widgets.png"))
            d.base64EncodedString(options: .lineLength76Characters).split(whereSeparator: \.isNewline).forEach { print("PIC", $0) }
        }
        exit(bad == 0 ? 0 : 1)
    }
}
