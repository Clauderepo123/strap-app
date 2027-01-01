import Foundation
import UIKit
import WebKit
import WidgetKit

// Keeps the home screen widget up to date. Reads the three numbers shown on the page's own rings (it only
// looks, it never changes anything on the page or in what Wake saves) and passes them on when they change.
final class WidgetFeed {
    static let shared = WidgetFeed()
    private weak var web: WKWebView?
    private var timer: Timer?
    private var last: WidgetNumbers?
    private var told = ""

    private static let look = """
    (function () { var t = function (id) { var e = document.getElementById(id); return e ? e.textContent : ''; };
      return [t('rSleepVal'), t('rRecVal'), t('rStrainVal')]; })()
    """

    func start(web: WKWebView?) {
        DispatchQueue.main.async {
            guard self.timer == nil else { return }
            self.web = web
            self.timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.check() }
            NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.check() }
        }
    }

    private func check() {
        guard UIApplication.shared.applicationState != .background else { return }
        web?.evaluateJavaScript(Self.look) { [weak self] r, _ in
            guard let self = self, let a = r as? [String], let n = Self.numbers(a, now: Date()), !n.same(as: self.last) else { return }
            let ways = WidgetShare.write(n)
            let line = ways.isEmpty ? "The widget can't be reached: this install gives it no shared place." : "The widget gets its numbers through: " + Array(Set(ways)).sorted().joined(separator: ", ") + "."
            if line != self.told { self.told = line; NightSyncEngine.shared.tell(line) }
            guard !ways.isEmpty else { return }
            self.last = n
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    // "--%" on the sleep ring means the page is still loading, so that's no news.
    static func numbers(_ a: [String], now: Date) -> WidgetNumbers? {
        guard a.count == 3, !a[0].isEmpty, !a[0].hasPrefix("--") else { return nil }
        let clean: (String) -> String = { s in
            let t = s.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            return Double(t) == nil ? "–" : t
        }
        return WidgetNumbers(day: WidgetNumbers.dayKey(now), sleep: clean(a[0]), recovery: clean(a[1]), strain: clean(a[2]), at: now.timeIntervalSince1970)
    }
}
