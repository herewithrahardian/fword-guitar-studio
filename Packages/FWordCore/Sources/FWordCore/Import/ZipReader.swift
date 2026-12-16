import Foundation

/// Reads entries of a ZIP archive (as used by compressed MusicXML, `.mxl`). Supports stored and
/// deflated entries; encrypted entries and ZIP64 are reported as unsupported.
struct ZipReader {
    struct Entry {
        var name: String
        var method: UInt16
        var compressedSize: Int
        var uncompressedSize: Int
        var localHeaderOffset: Int
        var flags: UInt16
    }

    let data: [UInt8]
    private(set) var entries: [Entry] = []

    static func isZip(_ data: Data) -> Bool { data.count >= 4 && data.prefix(4).elementsEqual([0x50, 0x4B, 0x03, 0x04]) }

    init(_ data: Data) throws {
        self.data = [UInt8](data)
        try readCentralDirectory()
    }

    private func u16(_ o: Int) -> UInt16 { UInt16(data[o]) | UInt16(data[o + 1]) << 8 }
    private func u32(_ o: Int) -> UInt32 { UInt32(u16(o)) | UInt32(u16(o + 2)) << 16 }

    private mutating func readCentralDirectory() throws {
        // End of central directory record: signature 0x06054b50, searched from the end
        // (it may be followed by a comment of up to 65535 bytes).
        guard data.count >= 22 else { throw SheetImportError.malformed("The ZIP archive is truncated.") }
        var eocd = -1
        let lowest = max(0, data.count - 22 - 65_535)
        var i = data.count - 22
        while i >= lowest {
            if data[i] == 0x50 && data[i + 1] == 0x4B && data[i + 2] == 0x05 && data[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw SheetImportError.malformed("The ZIP archive has no central directory.") }
        let count = Int(u16(eocd + 10))
        let cdOffset = Int(u32(eocd + 16))
        if cdOffset == 0xFFFF_FFFF || count == 0xFFFF { throw SheetImportError.unsupported("ZIP64 archives are not supported.") }
        var p = cdOffset
        for _ in 0..<count {
            guard p + 46 <= data.count, u32(p) == 0x0201_4B50 else { throw SheetImportError.malformed("The ZIP central directory is damaged.") }
            let flags = u16(p + 8)
            let method = u16(p + 10)
            let csize = Int(u32(p + 20))
            let usize = Int(u32(p + 24))
            let nameLen = Int(u16(p + 28))
            let extraLen = Int(u16(p + 30))
            let commentLen = Int(u16(p + 32))
            let local = Int(u32(p + 42))
            guard p + 46 + nameLen <= data.count else { throw SheetImportError.malformed("The ZIP central directory is damaged.") }
            let name = String(decoding: data[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            entries.append(Entry(name: name, method: method, compressedSize: csize, uncompressedSize: usize,
                                 localHeaderOffset: local, flags: flags))
            p += 46 + nameLen + extraLen + commentLen
        }
    }

    /// Hard cap on one inflated entry, so a hostile archive cannot exhaust memory.
    static let maxEntrySize = 64 * 1024 * 1024

    func read(_ name: String) throws -> Data {
        guard let e = entries.first(where: { $0.name == name }) else { throw SheetImportError.malformed("\(name) is missing from the archive.") }
        if e.flags & 1 != 0 { throw SheetImportError.unsupported("Encrypted ZIP entries are not supported.") }
        guard e.uncompressedSize <= Self.maxEntrySize else { throw SheetImportError.unsupported("The file inside the archive is too large.") }
        let h = e.localHeaderOffset
        guard h + 30 <= data.count, u32(h) == 0x0403_4B50 else { throw SheetImportError.malformed("The ZIP entry header is damaged.") }
        let start = h + 30 + Int(u16(h + 26)) + Int(u16(h + 28))
        guard start + e.compressedSize <= data.count else { throw SheetImportError.malformed("The ZIP entry is truncated.") }
        let raw = Array(data[start..<(start + e.compressedSize)])
        switch e.method {
        case 0: return Data(raw)
        case 8: return Data(try Inflate.inflate(raw, expectedSize: e.uncompressedSize, limit: Self.maxEntrySize))
        default: throw SheetImportError.unsupported("ZIP compression method \(e.method) is not supported.")
        }
    }
}

/// Raw DEFLATE decoder (RFC 1951), written in Swift so it runs the same on iOS and Linux.
enum Inflate {
    private struct Huffman {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int] = []
        init(lengths: [Int]) {
            for l in lengths { counts[l] += 1 }
            counts[0] = 0
            var offs = [Int](repeating: 0, count: 16)
            for i in 1..<16 { offs[i] = offs[i - 1] + counts[i - 1] }
            symbols = [Int](repeating: 0, count: lengths.count)
            for (s, l) in lengths.enumerated() where l != 0 { symbols[offs[l]] = s; offs[l] += 1 }
        }
    }

    private struct BitReader {
        let bytes: [UInt8]
        var pos = 0
        var bit = 0
        mutating func bits(_ n: Int) throws -> Int {
            var v = 0
            for i in 0..<n {
                guard pos < bytes.count else { throw SheetImportError.malformed("The compressed data is truncated.") }
                v |= Int((bytes[pos] >> UInt8(bit)) & 1) << i
                bit += 1
                if bit == 8 { bit = 0; pos += 1 }
            }
            return v
        }
        mutating func alignToByte() { if bit != 0 { bit = 0; pos += 1 } }
        mutating func decode(_ h: Huffman) throws -> Int {
            var code = 0, first = 0, index = 0
            for len in 1..<16 {
                code |= try bits(1)
                let count = h.counts[len]
                if code - count < first { return h.symbols[index + (code - first)] }
                index += count
                first += count
                first <<= 1
                code <<= 1
            }
            throw SheetImportError.malformed("The compressed data is damaged.")
        }
    }

    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]

    static func inflate(_ input: [UInt8], expectedSize: Int = 0, limit: Int) throws -> [UInt8] {
        var r = BitReader(bytes: input)
        var out: [UInt8] = []
        out.reserveCapacity(min(max(expectedSize, input.count * 4), limit))
        let fixedLit = Huffman(lengths: (0..<288).map { $0 < 144 ? 8 : $0 < 256 ? 9 : $0 < 280 ? 7 : 8 })
        let fixedDist = Huffman(lengths: [Int](repeating: 5, count: 30))
        var final = 0
        repeat {
            final = try r.bits(1)
            let type = try r.bits(2)
            switch type {
            case 0:
                r.alignToByte()
                guard r.pos + 4 <= input.count else { throw SheetImportError.malformed("The compressed data is truncated.") }
                let len = Int(input[r.pos]) | Int(input[r.pos + 1]) << 8
                r.pos += 4
                guard r.pos + len <= input.count, out.count + len <= limit else { throw SheetImportError.malformed("The compressed data is damaged.") }
                out += input[r.pos..<(r.pos + len)]
                r.pos += len
            case 1:
                try block(&r, &out, fixedLit, fixedDist, limit)
            case 2:
                let hlit = try r.bits(5) + 257
                let hdist = try r.bits(5) + 1
                let hclen = try r.bits(4) + 4
                let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
                var clens = [Int](repeating: 0, count: 19)
                for i in 0..<hclen { clens[order[i]] = try r.bits(3) }
                let clh = Huffman(lengths: clens)
                var lengths: [Int] = []
                while lengths.count < hlit + hdist {
                    let sym = try r.decode(clh)
                    switch sym {
                    case 0..<16: lengths.append(sym)
                    case 16:
                        guard let prev = lengths.last else { throw SheetImportError.malformed("The compressed data is damaged.") }
                        lengths += [Int](repeating: prev, count: 3 + (try r.bits(2)))
                    case 17: lengths += [Int](repeating: 0, count: 3 + (try r.bits(3)))
                    default: lengths += [Int](repeating: 0, count: 11 + (try r.bits(7)))
                    }
                }
                guard lengths.count == hlit + hdist else { throw SheetImportError.malformed("The compressed data is damaged.") }
                try block(&r, &out, Huffman(lengths: Array(lengths[0..<hlit])), Huffman(lengths: Array(lengths[hlit...])), limit)
            default:
                throw SheetImportError.malformed("The compressed data is damaged.")
            }
        } while final == 0
        return out
    }

    private static func block(_ r: inout BitReader, _ out: inout [UInt8], _ lit: Huffman, _ dist: Huffman, _ limit: Int) throws {
        while true {
            let sym = try r.decode(lit)
            if sym < 256 {
                out.append(UInt8(sym))
            } else if sym == 256 {
                return
            } else {
                let li = sym - 257
                guard li < lengthBase.count else { throw SheetImportError.malformed("The compressed data is damaged.") }
                let len = lengthBase[li] + (try r.bits(lengthExtra[li]))
                let di = try r.decode(dist)
                guard di < distBase.count else { throw SheetImportError.malformed("The compressed data is damaged.") }
                let d = distBase[di] + (try r.bits(distExtra[di]))
                guard d <= out.count, out.count + len <= limit else { throw SheetImportError.malformed("The compressed data is damaged.") }
                let from = out.count - d
                for k in 0..<len { out.append(out[from + k]) }
            }
        }
    }
}
