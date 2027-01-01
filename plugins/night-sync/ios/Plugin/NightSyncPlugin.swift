import Foundation
import Capacitor
import CoreBluetooth
import UIKit

// Overnight sync. While Wake is in the background (screen locked), the page's JavaScript is
// paused by iOS, so this native part downloads the strap's stored history on its own every so often
// and keeps it in a file until the page saves it the next time the app is opened.
//
// Safety, the same rules as the page's download:
//  - A batch is written to the file and flushed to disk BEFORE the strap is told it can delete it.
//  - A batch with a damaged message, fewer messages than the strap announced, or no token is not
//    acknowledged: the strap is told to stop and keeps it.
//  - Only the four commands the page itself uses for a download are ever sent: live heart rate
//    on/off (0x03), send history (0x16), acknowledge batch (0x17) and stop history (0x14).
//  - It only runs while the app is in the background, so it never talks to the strap at the same
//    time as the page. Opening the app stops it (an unfinished batch stays on the strap).
@objc(NightSyncPlugin)
public class NightSyncPlugin: CAPPlugin {
    override public func load() {
        NightSyncEngine.shared.start()
        WidgetFeed.shared.start(web: bridge?.webView)
    }

    @objc func configure(_ call: CAPPluginCall) {
        NightSyncEngine.shared.configure(
            enabled: call.getBool("enabled") ?? false,
            deviceId: call.getString("deviceId") ?? "",
            everyMinutes: call.getInt("every") ?? 30,
            pageSyncMs: call.getDouble("pageSync") ?? 0
        ) { call.resolve() }
    }

    @objc func status(_ call: CAPPluginCall) {
        NightSyncEngine.shared.status(takeLog: call.getBool("takeLog") ?? false) { call.resolve($0) }
    }

    @objc func read(_ call: CAPPluginCall) {
        let from = max(0, call.getInt("from") ?? 0)
        let maxBytes = min(4 * 1024 * 1024, max(1024, call.getInt("max") ?? 512 * 1024))
        NightSyncEngine.shared.read(from: from, max: maxBytes) { result in
            switch result {
            case .success(let r): call.resolve(r)
            case .failure(let e): call.reject(e.localizedDescription)
            }
        }
    }

    @objc func clear(_ call: CAPPluginCall) {
        NightSyncEngine.shared.clear(upTo: call.getInt("upTo") ?? 0) { err in
            if let err = err { call.reject(err.localizedDescription) } else { call.resolve() }
        }
    }

    // What the app takes up on this phone, for the Storage page. Only looks; never changes a file.
    @objc func files(_ call: CAPPluginCall) {
        DispatchQueue.global(qos: .userInitiated).async { call.resolve(AppFiles.measure(home: NSHomeDirectory())) }
    }
}

final class NightSyncEngine: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let shared = NightSyncEngine()

    private static let base = "-cce1-4033-93ce-002d5875f58a"
    private let serviceUUID = CBUUID(string: "fd4b0001" + base)
    private let commandInUUID = CBUUID(string: "fd4b0002" + base)
    // Notify channels and the byte that names each in the file (the page maps them back).
    private let listenUUIDs: [CBUUID: UInt8] = [
        CBUUID(string: "fd4b0003" + base): 3,   // commandOut
        CBUUID(string: "fd4b0004" + base): 4,   // events
        CBUUID(string: "fd4b0005" + base): 5,   // data
        CBUUID(string: "fd4b0007" + base): 7,   // data2
    ]

    private let q = DispatchQueue(label: "strap.nightsync")
    private let defaults = UserDefaults.standard
    private lazy var file: PendingFile = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NightSync", isDirectory: true)
        return PendingFile(url: dir.appendingPathComponent("pending.bin"))
    }()

    private var started = false
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var commandIn: CBCharacteristic?
    private var channels: [CBUUID: UInt8] = [:]
    private var reassemblers: [UInt8: Reassembler] = [:]
    private var ready = false
    private var inBackground = false
    private var seq: UInt8 = 0x80

    // The download in progress.
    private var syncing = false
    private var batch: [(channel: UInt8, inner: [UInt8])] = []
    private var damaged = 0
    private var lastToken: [UInt8]?
    private var runBatches = 0, runRecords = 0, runMessages = 0
    private var runFirst: UInt32 = 0, runLast: UInt32 = 0
    private var runStart = Date()
    private var idleTimer: DispatchSourceTimer?
    private var lastFrameAt = Date()
    private var bgTask: UIBackgroundTaskIdentifier = .invalid
    private var fails = 0

    // Settings from the page, kept so they survive the app being restarted.
    private var enabled: Bool { defaults.bool(forKey: "ns.enabled") }
    private var deviceId: String { defaults.string(forKey: "ns.deviceId") ?? "" }
    private var everyMinutes: Int { max(10, defaults.integer(forKey: "ns.every")) }

    // MARK: - set-up and the page's calls

    func start() {
        q.async {
            guard !self.started else { return }
            self.started = true
            if let cut = try? self.file.repair(), cut > 0 { self.note("Cut \(cut) half-written bytes off the end of the saved file.") }
            let nc = NotificationCenter.default
            nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in
                self?.q.async { self?.enterBackground() }
            }
            nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { [weak self] _ in
                self?.q.async { self?.enterForeground() }
            }
        }
    }

    func configure(enabled: Bool, deviceId: String, everyMinutes: Int, pageSyncMs: Double, done: @escaping () -> Void) {
        q.async {
            let was = self.enabled
            self.defaults.set(enabled && !deviceId.isEmpty, forKey: "ns.enabled")
            if !deviceId.isEmpty { self.defaults.set(deviceId, forKey: "ns.deviceId") }
            self.defaults.set(everyMinutes, forKey: "ns.every")
            if pageSyncMs > 0 { self.defaults.set(pageSyncMs / 1000, forKey: "ns.pageSync") }
            if was != self.enabled { self.note(self.enabled ? "Turned on." : "Turned off.") }
            if !self.enabled && self.inBackground { self.stopDownload(ok: false, why: "it was turned off", counts: false); self.dropConnection() }
            done()
        }
    }

    func status(takeLog: Bool, done: @escaping ([String: Any]) -> Void) {
        q.async {
            let lines = self.defaults.stringArray(forKey: "ns.log") ?? []
            if takeLog { self.defaults.set([String](), forKey: "ns.log") }
            done([
                "enabled": self.enabled,
                "pending": self.file.size,
                "lastRun": self.defaults.double(forKey: "ns.lastRun") * 1000,
                "syncing": self.syncing,
                "log": lines,
            ])
        }
    }

    func read(from: Int, max: Int, done: @escaping (Result<[String: Any], Error>) -> Void) {
        q.async {
            do {
                let size = self.file.size
                let d = try self.file.read(from: from, max: max)
                done(.success(["data": d.base64EncodedString(), "next": from + d.count, "size": size]))
            } catch { done(.failure(error)) }
        }
    }

    func clear(upTo: Int, done: @escaping (Error?) -> Void) {
        q.async {
            do { try self.file.clear(upTo: upTo); done(nil) } catch { done(error) }
        }
    }

    // A line for the page's log from elsewhere in the app.
    func tell(_ line: String) { q.async { self.note(line) } }

    // MARK: - background and foreground

    private func enterBackground() {
        inBackground = true
        guard enabled, UUID(uuidString: deviceId) != nil else { return }
        if central == nil {
            // Created on first use; connecting carries on in centralManagerDidUpdateState.
            central = CBCentralManager(delegate: self, queue: q, options: [CBCentralManagerOptionShowPowerAlertKey: false])
            return
        }
        connectIfNeeded()
    }

    private func enterForeground() {
        inBackground = false
        if syncing {
            write(StrapProtocol.abortHistory(seq: nextSeq()))
            stopDownload(ok: false, why: "the app was opened, so the page carries on from here", counts: false)
        }
        // Give the last commands a moment to go out, then let go of this connection. The page's own
        // connection is separate and stays; iOS keeps the link while either one uses it.
        q.asyncAfter(deadline: .now() + 1.5) {
            if !self.inBackground { self.dropConnection() }
        }
    }

    private func dropConnection() {
        if let p = peripheral, let c = central, p.state != .disconnected { c.cancelPeripheralConnection(p) }
        ready = false
        commandIn = nil
        channels = [:]
    }

    private func connectIfNeeded() {
        guard inBackground, enabled, let c = central, c.state == .poweredOn, let uuid = UUID(uuidString: deviceId) else { return }
        if peripheral?.identifier != uuid {
            peripheral = c.retrievePeripherals(withIdentifiers: [uuid]).first
            peripheral?.delegate = self
        }
        guard let p = peripheral else { note("This iPhone doesn't know the strap; open the app and connect once."); return }
        if p.state == .connected && ready { checkDue(); return }
        if p.state == .disconnected { c.connect(p, options: nil) }   // waits as long as needed for the strap to be near
    }

    // MARK: - CoreBluetooth

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn { connectIfNeeded() }
        else { ready = false; if syncing { stopDownload(ok: false, why: "Bluetooth is off", counts: false) } }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.delegate = self
        peripheral.discoverServices([serviceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        note("Couldn't connect: \(error?.localizedDescription ?? "unknown reason").")
        if inBackground && enabled { q.asyncAfter(deadline: .now() + 60) { self.connectIfNeeded() } }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        ready = false
        commandIn = nil
        channels = [:]
        if syncing { stopDownload(ok: false, why: "the connection dropped; nothing unsaved was acknowledged", counts: true) }
        if inBackground && enabled {
            note("Lost the strap; will reconnect when it's near.")
            central.connect(peripheral, options: nil)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let svc = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else {
            note("The strap's data service wasn't found\(error.map { ": \($0.localizedDescription)" } ?? ".")")
            return
        }
        peripheral.discoverCharacteristics([commandInUUID] + Array(listenUUIDs.keys), for: svc)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] {
            if c.uuid == commandInUUID { commandIn = c }
            else if let code = listenUUIDs[c.uuid] {
                channels[c.uuid] = code
                peripheral.setNotifyValue(true, for: c)
            }
        }
        ready = commandIn != nil && channels.values.contains(5)
        // Live heart rate on (the page turns it on too): its messages are what wake the app.
        if ready { write(StrapProtocol.realtimeHR(seq: nextSeq(), on: true)); checkDue() } else { note("The strap's channels weren't all found.") }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error { note("Couldn't listen on a strap channel: \(error.localizedDescription)") }
    }

    // Live heart rate arrives about once a second while the app is in the background, and each one
    // wakes the app briefly: that is when it checks whether a download is due.
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let value = characteristic.value, let code = channels[characteristic.uuid] else { return }
        guard syncing else { checkDue(); return }
        let r = reassemblers[code] ?? Reassembler()
        reassemblers[code] = r
        for f in r.feed([UInt8](value)) { onFrame(f, channel: code) }
    }

    // MARK: - the download

    private func checkDue() {
        guard inBackground, ready, enabled, !syncing else { return }
        let now = Date().timeIntervalSince1970
        let last = max(defaults.double(forKey: "ns.lastRun"), defaults.double(forKey: "ns.pageSync"))
        if now - last < Double(everyMinutes * 60) || now < defaults.double(forKey: "ns.retryAt") { return }
        startDownload()
    }

    private func startDownload() {
        do { try file.repair() } catch { note("The saved file couldn't be checked (\(error.localizedDescription)); not downloading."); return }
        syncing = true
        batch = []; damaged = 0; lastToken = nil
        runBatches = 0; runRecords = 0; runMessages = 0; runFirst = 0; runLast = 0; runStart = Date()
        reassemblers = [:]
        beginBackgroundTime()
        // Live heart rate shares the data channel; pause it so history comes in faster.
        write(StrapProtocol.realtimeHR(seq: nextSeq(), on: false))
        write(StrapProtocol.sendHistory(seq: nextSeq()))
        kick()
    }

    // Stops the download if the strap goes quiet for 20 s (checked every 5 s).
    private func kick() {
        lastFrameAt = Date()
        if idleTimer != nil { return }
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 5, repeating: 5)
        t.setEventHandler { [weak self] in
            guard let self = self, self.syncing, Date().timeIntervalSince(self.lastFrameAt) >= 20 else { return }
            if self.runBatches > 0 || !self.batch.isEmpty {
                self.write(StrapProtocol.abortHistory(seq: self.nextSeq()))
                self.stopDownload(ok: false, why: "the strap went quiet in the middle of a batch; everything acknowledged is saved", counts: true)
            } else {
                self.stopDownload(ok: true, why: "the strap sent no history", counts: true)
            }
        }
        idleTimer = t
        t.resume()
    }

    private func onFrame(_ f: StrapProtocol.Frame, channel: UInt8) {
        kick()
        guard let type = f.inner.first else { return }
        if !f.ok { damaged += 1; return }
        if StrapProtocol.members.contains(type) {
            batch.append((channel: channel, inner: f.inner))
            return
        }
        guard type == StrapProtocol.typeMetadata, let m = StrapProtocol.metadata(f.inner) else { return }
        switch m.kind {
        case StrapProtocol.metaStart:
            batch = []; damaged = 0
        case StrapProtocol.metaEnd:
            endOfBatch(m)
        case StrapProtocol.metaComplete:
            stopDownload(ok: true, why: "done", counts: true)
        default:
            break
        }
    }

    private func endOfBatch(_ m: StrapProtocol.Meta) {
        // The strap repeats a batch's end marker when the acknowledgement is slow in coming. Same token
        // and nothing new since means that batch again: acknowledge again (the reply was lost).
        if let tok = m.token, tok == lastToken, batch.isEmpty {
            write(StrapProtocol.historyAck(seq: nextSeq(), token: tok))
            return
        }
        lastToken = m.token
        let got = batch.count
        var why: String?
        if damaged > 0 { why = "\(damaged) message(s) in a batch arrived damaged" }
        else if let exp = m.expected, got < Int(exp) { why = "the strap announced \(exp) messages but only \(got) arrived" }
        else if m.token == nil { why = "the strap didn't send the code needed to acknowledge a batch" }
        if let why = why {
            write(StrapProtocol.abortHistory(seq: nextSeq()))
            stopDownload(ok: false, why: why + ", so that batch stays on the strap", counts: true)
            return
        }
        do {
            try file.append(PendingFile.encode(batch, at: UInt32(Date().timeIntervalSince1970)))
        } catch {
            write(StrapProtocol.abortHistory(seq: nextSeq()))
            stopDownload(ok: false, why: "saving failed (\(error.localizedDescription)), so that batch stays on the strap", counts: true)
            return
        }
        for msg in batch {
            if let t = StrapProtocol.recordTime(msg.inner) {
                runRecords += 1
                if runFirst == 0 || t < runFirst { runFirst = t }
                if t > runLast { runLast = t }
            } else if msg.inner.first == StrapProtocol.typeHistory {
                runRecords += 1
            } else {
                runMessages += 1
            }
        }
        batch = []
        runBatches += 1
        // Saved and flushed: now the strap may delete it.
        write(StrapProtocol.historyAck(seq: nextSeq(), token: m.token ?? []))
    }

    // counts: whether it counts as an attempt (a failure waits before trying again; being stopped
    // because the app was opened doesn't).
    private func stopDownload(ok: Bool, why: String, counts: Bool) {
        guard syncing else { return }
        syncing = false
        idleTimer?.cancel(); idleTimer = nil
        batch = []
        write(StrapProtocol.realtimeHR(seq: nextSeq(), on: true))
        let now = Date().timeIntervalSince1970
        if ok {
            fails = 0
            defaults.set(now, forKey: "ns.lastRun")
            defaults.set(0.0, forKey: "ns.retryAt")
        } else if counts {
            fails += 1
            defaults.set(now + Double(min(30, 1 << min(fails, 5)) * 60), forKey: "ns.retryAt")
        }
        let secs = Int(Date().timeIntervalSince(runStart).rounded())
        var msg = ok ? "Downloaded" : "Stopped (\(why)) after"
        msg += " \(runRecords) records in \(runBatches) batch\(runBatches == 1 ? "" : "es"), \(secs) s"
        if runFirst > 0 {
            let f = DateFormatter(); f.dateFormat = "EEE HH:mm"
            msg += ", covering \(f.string(from: Date(timeIntervalSince1970: TimeInterval(runFirst)))) to \(f.string(from: Date(timeIntervalSince1970: TimeInterval(runLast))))"
        }
        if ok && runRecords == 0 { msg = "Checked the strap: no new history (\(why))" }
        note(msg + ".")
        endBackgroundTime()
    }

    // MARK: - helpers

    private func nextSeq() -> UInt8 { seq = seq &+ 1; return seq }

    private func write(_ bytes: [UInt8]) {
        guard let p = peripheral, p.state == .connected, let c = commandIn else { return }
        p.writeValue(Data(bytes), for: c, type: .withResponse)
    }

    // Extra time so a download can finish (and its timeout can fire) even if iOS would otherwise
    // suspend the app between Bluetooth messages.
    private func beginBackgroundTime() {
        DispatchQueue.main.async {
            let id = UIApplication.shared.beginBackgroundTask(withName: "StrapNightSync") { [weak self] in
                self?.q.async {
                    guard let self = self else { return }
                    if self.syncing {
                        self.write(StrapProtocol.abortHistory(seq: self.nextSeq()))
                        self.stopDownload(ok: false, why: "iOS ended the background time", counts: true)
                    }
                    self.endBackgroundTime()
                }
            }
            self.q.async {
                if self.syncing && self.bgTask == .invalid { self.bgTask = id }
                else { DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(id) } }
            }
        }
    }

    private func endBackgroundTime() {
        let id = bgTask
        bgTask = .invalid
        if id != .invalid { DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(id) } }
    }

    // A short log the page shows in More > log the next time it's opened.
    private func note(_ text: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        var lines = defaults.stringArray(forKey: "ns.log") ?? []
        lines.append("\(f.string(from: Date())) \(text)")
        if lines.count > 80 { lines.removeFirst(lines.count - 80) }
        defaults.set(lines, forKey: "ns.log")
    }
}
