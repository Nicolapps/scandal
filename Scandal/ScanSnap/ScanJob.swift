import Foundation

enum ColorMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case color, gray
    var id: Self { self }
}

enum Resolution: Int, CaseIterable, Codable, Sendable, Identifiable {
    case standard = 150
    case high = 300
    case maximum = 600
    var id: Self { self }
}

struct ScanSettings: Equatable, Sendable {
    var colorMode: ColorMode = .color
    var resolution: Resolution = .high
}

/// One sheet as delivered by the scanner: a ready-made JPEG per side.
struct RawSheet: Sendable {
    var front: Data
    var back: Data
    var dpi: Int
}

/// The scan sequence on an open scan channel, as captured from ScanSnap Home:
///
/// ```
/// D5 00 00 01 08 08   open session
/// D8                  start
/// E9                  set window (32 B: dpi, scan area in 1/1200 inch)
/// D4                  set mode (80 B: color mode, dpi)
/// 03                  REQUEST SENSE
/// per sheet:
///   E0                feed → CHECK CONDITION + sense 3/80/03 once the feeder is empty
///   28 …              JPEG chunks, front/back alternating, until sense EOM per side
///   28 00 80 …        image info
/// D6                  release (always, also after errors)
/// ```
struct ScanJob {
    /// Scan area sent by ScanSnap Home, in 1/1200 inch.
    static let areaWidth: UInt32 = 0x28D0
    static let areaHeight: UInt32 = 0x44DC

    /// D4 block of a gray/150 scan, byte-identical to the capture. Byte 13, 34–37 and 40 vary.
    private static let modeTemplate = Bytes(hex: "00030101d000c18080808080800000000000000000000000000000000000003000100096009605810500000028d0000044dc04")! + Bytes(zeros: 29)

    let channel: ScsiChannel
    let settings: ScanSettings

    /// E9 data block (32 bytes).
    static func windowBlock(_ settings: ScanSettings) -> Bytes {
        let dpi = UInt16(settings.resolution.rawValue)
        var block = Bytes()
        block.appendU16BE(dpi)
        block.appendU16BE(dpi)
        block.appendU32BE(areaWidth)
        block.appendU32BE(areaHeight)
        block.append(0x05)
        return block + Bytes(zeros: 32 - block.count)
    }

    /// D4 data block (80 bytes). Gray/150 and color/600 match the captures byte for byte; color/300
    /// was accepted in live tests; the other combinations are derived the same way.
    static func modeBlock(_ settings: ScanSettings) -> Bytes {
        var block = modeTemplate
        let color = settings.colorMode == .color
        let dpi = UInt16(settings.resolution.rawValue)
        block[13] = color ? 0x80 : 0x00
        block.putU16BE(dpi, at: 34)
        block.putU16BE(dpi, at: 36)
        block[40] = color ? 0x0A : 0x05
        return block
    }

    /// Bytes requested per image read; taken from the captures.
    static func readLength(_ settings: ScanSettings) -> Int {
        settings.colorMode == .gray && settings.resolution == .standard ? 0x30_0000 : 0x2_0000
    }

    /// Scans every sheet in the feeder. Calls `onSheet` after each sheet; `shouldStop` is checked
    /// between sheets. Returns the number of sheets. Throws `.noPaper` if the feeder was empty.
    func run(onSheet: (RawSheet) -> Void, shouldStop: () -> Bool) throws -> Int {
        try channel.checked([0xD5, 0, 0, 0x01, 0x08, 0x08], out: Bytes(zeros: 8), inLength: 8)
        defer { _ = try? channel.command([0xD6, 0, 0, 0, 0, 0]) }

        try channel.checked([0xD8, 0, 0, 0, 0, 0])
        try channel.checked([0xE9, 0, 0, 0, 0, 0, 0, 0x20, 0, 0], out: Self.windowBlock(settings))
        try channel.checked([0xD4, 0, 0, 0, 0x50, 0], out: Self.modeBlock(settings))
        _ = try channel.requestSense()

        var sheets = 0
        while !shouldStop() {
            let feed = try channel.command([0xE0, 0, 0, 0, 0, 0])
            if feed.status == ScsiChannel.checkCondition {
                let sense = try channel.requestSense()
                if sense.isNoPaper {
                    if sheets == 0 { throw ScanSnapError.noPaper }
                    break
                }
                throw sense.error ?? .scsi("feed failed")
            } else if feed.status != 0 {
                throw ScanSnapError.scsi("feed status \(feed.status)")
            }

            let (sides, lastSide) = try readSheet()
            let info = try channel.checked(Self.infoCDB(side: lastSide), inLength: 0x20).data
            let dpi = Int(info.u16BE(at: 16))
            sheets += 1
            onSheet(RawSheet(front: Data(sides[0]), back: Data(sides[1]), dpi: dpi > 0 ? dpi : settings.resolution.rawValue))
        }
        return sheets
    }

    /// Reads both sides of the current sheet. The scanner always scans both sides; the chunks of
    /// the front and the back are read alternately. Every chunk starts with two bytes (side, chunk
    /// number); a side is complete when the read ends with CHECK CONDITION and sense EOM.
    private func readSheet() throws -> (sides: [Bytes], lastSide: Int) {
        let length = Self.readLength(settings)
        var parts: [Bytes] = [[], []]
        var done = [false, false]
        var chunk: [UInt8] = [0, 0]
        var lastSide = 0
        while !(done[0] && done[1]) {
            for side in 0...1 where !done[side] {
                let response = try channel.command(Self.readCDB(side: side, chunk: chunk[side], length: length), inLength: length)
                guard response.data.count >= 2, response.data[0] == UInt8(side), response.data[1] == chunk[side] else {
                    throw ScanSnapError.protocolError("unexpected image chunk")
                }
                parts[side] += response.data[2...]
                chunk[side] &+= 1
                if response.status == ScsiChannel.checkCondition {
                    let sense = try channel.requestSense()
                    guard sense.eom else { throw sense.error ?? .scsi("read failed") }
                    done[side] = true
                    lastSide = side
                } else if response.status != 0 {
                    throw ScanSnapError.scsi("read status \(response.status)")
                }
            }
        }
        return (parts.map(Self.trimToJPEG), lastSide)
    }

    /// `28 00 00 02 00 <80 for the back> <3-byte length> 00 <side> <chunk>`
    static func readCDB(side: Int, chunk: UInt8, length: Int) -> Bytes {
        [0x28, 0, 0, 0x02, 0, side == 1 ? 0x80 : 0,
         UInt8(length >> 16 & 0xFF), UInt8(length >> 8 & 0xFF), UInt8(length & 0xFF),
         0, UInt8(side), chunk]
    }

    /// Image info (0x20 bytes): width, max height, width, height, dpi x, dpi y.
    static func infoCDB(side: Int) -> Bytes {
        [0x28, 0, 0x80, 0, 0, side == 1 ? 0x80 : 0, 0, 0, 0x20, 0, UInt8(side), 0]
    }

    /// Defensive: start at the JPEG SOI marker in case of leading bytes.
    static func trimToJPEG(_ data: Bytes) -> Bytes {
        guard data.count > 3, !(data[0] == 0xFF && data[1] == 0xD8) else { return data }
        let limit = min(data.count - 2, 64)
        for i in 0..<limit where data[i] == 0xFF && data[i + 1] == 0xD8 {
            return Bytes(data[i...])
        }
        return data
    }
}
