import Foundation

// The strap's frame format, the same as the page's Whoop module (app/index.html):
//   [AA][01][u16 LE declared][00 01][u16 LE crc16-modbus of bytes 0..5]
//   [inner, zero-padded to a multiple of 4][u32 LE crc32 of the padded inner]
// Only what the overnight download needs: building its four commands and reading frames back.
enum StrapProtocol {
    static let typeCommand: UInt8 = 0x23
    static let typeHistory: UInt8 = 0x2f
    static let typeMetadata: UInt8 = 0x31
    // Frame types the strap counts in a batch's announced total (history records, events, strap logs
    // and battery-pack wrappers), as in the page's Sync.MEMBERS.
    static let members: Set<UInt8> = [0x2f, 0x30, 0x32, 0x35, 0x36, 0x37]

    // The only commands sent: the same ones the page sends for a download.
    static let opRealtimeHR: UInt8 = 0x03
    static let opAbortHistory: UInt8 = 0x14
    static let opSendHistory: UInt8 = 0x16
    static let opHistoryResult: UInt8 = 0x17

    static let metaStart: UInt8 = 1
    static let metaEnd: UInt8 = 2
    static let metaComplete: UInt8 = 3

    static func crc16(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xffff
        for b in bytes {
            crc ^= UInt16(b)
            for _ in 0..<8 { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xa001 : crc >> 1 }
        }
        return crc
    }

    private static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xedb88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xffffffff
        for b in bytes { crc = table[Int((crc ^ UInt32(b)) & 0xff)] ^ (crc >> 8) }
        return crc ^ 0xffffffff
    }

    static func frame(_ inner: [UInt8]) -> [UInt8] {
        var padded = inner
        while padded.count % 4 != 0 { padded.append(0) }
        let declared = padded.count + 4
        var out: [UInt8] = [0xaa, 0x01, UInt8(declared & 0xff), UInt8(declared >> 8), 0x00, 0x01]
        let h = crc16(out)
        out += [UInt8(h & 0xff), UInt8(h >> 8)]
        out += padded
        out += le32(crc32(padded))
        return out
    }

    static func command(seq: UInt8, op: UInt8, payload: [UInt8]) -> [UInt8] {
        frame([typeCommand, seq, op] + payload)
    }
    static func realtimeHR(seq: UInt8, on: Bool) -> [UInt8] { command(seq: seq, op: opRealtimeHR, payload: [on ? 1 : 0]) }
    static func sendHistory(seq: UInt8) -> [UInt8] { command(seq: seq, op: opSendHistory, payload: []) }
    static func historyAck(seq: UInt8, token: [UInt8]) -> [UInt8] { command(seq: seq, op: opHistoryResult, payload: [0x01] + token) }
    static func abortHistory(seq: UInt8) -> [UInt8] { command(seq: seq, op: opAbortHistory, payload: [0x00]) }

    static func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8(v >> 24)] }
    static func u32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) | (UInt32(b[i + 1]) << 8) | (UInt32(b[i + 2]) << 16) | (UInt32(b[i + 3]) << 24)
    }

    struct Frame { let inner: [UInt8]; let ok: Bool }

    // METADATA: [0x31][seq][kind]; on "end": [9..12] message count, [13..20] the token to echo.
    struct Meta { let kind: UInt8; let expected: UInt32?; let token: [UInt8]? }
    static func metadata(_ inner: [UInt8]) -> Meta? {
        guard inner.count >= 3, inner[0] == typeMetadata else { return nil }
        if inner[2] == metaEnd && inner.count >= 21 {
            return Meta(kind: inner[2], expected: u32(inner, 9), token: Array(inner[13..<21]))
        }
        return Meta(kind: inner[2], expected: nil, token: nil)
    }

    // Unix time of a v18 history record ([1] version 18, [7..10] time), for the log only.
    static func recordTime(_ inner: [UInt8]) -> UInt32? {
        guard inner.count >= 11, inner[0] == typeHistory, inner[1] == 18 else { return nil }
        let t = u32(inner, 7)
        return t > 1_500_000_000 ? t : nil
    }
}

// Length-based: payloads contain 0xAA too, so a frame only starts where a header's own CRC-16
// checks out. One per characteristic. Same as the page's Whoop.Reassembler.
final class Reassembler {
    private var buf: [UInt8] = []
    private(set) var skipped = 0

    func feed(_ chunk: [UInt8]) -> [StrapProtocol.Frame] {
        buf += chunk
        var frames: [StrapProtocol.Frame] = []
        while true {
            guard let start = buf.firstIndex(of: 0xaa) else { skipped += buf.count; buf.removeAll(); return frames }
            if start > 0 { buf.removeFirst(start); skipped += start }
            if buf.count < 8 { return frames }
            let declared = Int(buf[2]) | (Int(buf[3]) << 8)
            let headerCrc = UInt16(buf[6]) | (UInt16(buf[7]) << 8)
            if StrapProtocol.crc16(Array(buf[0..<6])) != headerCrc || declared < 4 || declared > 16384 {
                buf.removeFirst(); skipped += 1; continue
            }
            let total = 8 + declared
            if buf.count < total { return frames }
            let inner = Array(buf[8..<(total - 4)])
            let stored = StrapProtocol.u32(buf, total - 4)
            frames.append(StrapProtocol.Frame(inner: inner, ok: stored == StrapProtocol.crc32(inner)))
            buf.removeFirst(total)
        }
    }
}

// Saved batches waiting for the page. Each message is [u32 LE received unix time][u8 channel]
// [u16 LE length][the frame's inner bytes]. A batch is appended and flushed to disk before the
// strap is told it can delete it.
final class PendingFile {
    let url: URL
    init(url: URL) { self.url = url }

    var size: Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.intValue ?? 0
    }

    static func encode(_ messages: [(channel: UInt8, inner: [UInt8])], at time: UInt32) -> Data {
        var d = Data()
        for m in messages {
            d.append(contentsOf: StrapProtocol.le32(time))
            d.append(m.channel)
            d.append(contentsOf: [UInt8(m.inner.count & 0xff), UInt8(m.inner.count >> 8)])
            d.append(contentsOf: m.inner)
        }
        return d
    }

    func append(_ data: Data) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: url.path) {
            #if os(iOS)
            // Readable and writable while the phone is locked (after the first unlock since it started).
            let attrs: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
            #else
            let attrs: [FileAttributeKey: Any] = [:]
            #endif
            guard fm.createFile(atPath: url.path, contents: nil, attributes: attrs) else {
                throw NSError(domain: "NightSync", code: 1, userInfo: [NSLocalizedDescriptionKey: "could not create the file"])
            }
        }
        let h = try FileHandle(forWritingTo: url)
        defer { try? h.close() }
        try h.seekToEnd()
        try h.write(contentsOf: data)
        try h.synchronize()
    }

    func read(from: Int, max: Int) throws -> Data {
        guard FileManager.default.fileExists(atPath: url.path) else { return Data() }
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        try h.seek(toOffset: UInt64(from))
        return try h.read(upToCount: max) ?? Data()
    }

    // Drops the first upTo bytes (the part the page has saved), keeping anything added since.
    func clear(upTo: Int) throws {
        let total = size
        if upTo <= 0 { return }
        if upTo >= total { try? FileManager.default.removeItem(at: url); return }
        let rest = try read(from: upTo, max: total - upTo)
        try rest.write(to: url, options: .atomic)
    }

    // Cuts off a half-written message at the end (if the app was stopped mid-write), so later
    // batches line up. Returns how many bytes were cut.
    @discardableResult
    func repair() throws -> Int {
        let total = size
        guard total > 0 else { return 0 }
        let all = [UInt8](try read(from: 0, max: total))
        var i = 0
        while i + 7 <= all.count {
            let len = Int(all[i + 5]) | (Int(all[i + 6]) << 8)
            if i + 7 + len > all.count { break }
            i += 7 + len
        }
        if i == all.count { return 0 }
        let h = try FileHandle(forWritingTo: url)
        defer { try? h.close() }
        try h.truncate(atOffset: UInt64(i))
        try h.synchronize()
        return all.count - i
    }
}

// The space taken by the app's own folder: everything together, and the biggest files by name.
enum AppFiles {
    static func measure(home: String, top: Int = 12) -> [String: Any] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        let root = URL(fileURLWithPath: home).resolvingSymlinksInPath()
        var total = 0, count = 0
        var all: [(path: String, bytes: Int)] = []
        if let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true }) {
            for case let url as URL in e {
                guard let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true else { continue }
                let bytes = v.totalFileAllocatedSize ?? v.fileSize ?? 0
                total += bytes
                count += 1
                if bytes >= 1_000_000 {
                    let p = url.resolvingSymlinksInPath().path
                    all.append((path: p.hasPrefix(root.path) ? String(p.dropFirst(root.path.count + 1)) : p, bytes: bytes))
                }
            }
        }
        all.sort { $0.bytes > $1.bytes }
        let biggest: [[String: Any]] = all.prefix(top).map { ["path": $0.path, "bytes": $0.bytes] }
        return ["total": total, "count": count, "biggest": biggest]
    }
}
