import CryptoKit
import Foundation

/// Unpacks a Windows installer made with Inno Setup 5: a Setup.exe,
/// alone or with its Setup-1.bin, Setup-2.bin… beside it. The official
/// RPG Maker RTPs come this way.
///
/// The .exe has a small table that says where the installer's data is:
/// two blocks, one with the list of files (names and options) and one
/// with where each file sits in the compressed chunks. The chunks are
/// in the .exe itself or in the .bin files ("slices").
///
/// The list of files is not parsed from its start: everything before
/// it (languages, texts, options) changes with every Inno version. The
/// file records are found by their shape instead, and each one has to
/// point at a real chunk.
struct InnoSetup {
    private struct Version: Comparable {
        let parts: [Int]
        static func < (a: Version, b: Version) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
    }

    /// Where one file is: which chunk, and where inside it.
    private struct Location {
        let firstSlice: Int
        let lastSlice: Int
        let chunkOffset: UInt64
        let fileOffset: UInt64
        let size: UInt64
        let chunkSize: UInt64
        let hash: Data
        let encrypted: Bool
        let compressed: Bool
    }

    private let exe: URL
    /// Where the chunks start inside the .exe; 0 when they are in .bin files.
    private let dataOffset: UInt64
    private let files: [(path: String, location: Int)]
    private let locations: [Location]

    // MARK: Reading the installer

    /// Nil when `exe` is not an Inno Setup installer.
    init?(exe: URL) throws {
        guard let data = try? Data(contentsOf: exe, options: .alwaysMapped),
              let table = Self.offsetTable(in: data) else { return nil }
        self.exe = exe
        dataOffset = UInt64(table.data)

        let signature = data.subdata(in: table.header..<table.header + 64)
        guard let version = Self.version(in: signature) else { return nil }
        let unicode = signature.range(of: Data("(u)".utf8)) != nil

        var position = table.header + 64
        guard let names = try Self.block(in: data, at: &position),
              let places = try Self.block(in: data, at: &position),
              let locations = Self.locations(in: places, version: version)
        else { throw Self.unsupported(exe) }
        self.locations = locations
        files = Self.files(in: names, version: version, unicode: unicode, count: locations.count)
        guard !files.isEmpty else { throw Self.unsupported(exe) }
    }

    private static func unsupported(_ exe: URL) -> ArchiveExtractor.ExtractError {
        .installer(exe.lastPathComponent)
    }

    /// The loader's table (Inno Setup 5.1.5 and later), near the start.
    private static func offsetTable(in data: Data) -> (header: Int, data: Int)? {
        let id = Data([0x72, 0x44, 0x6C, 0x50, 0x74, 0x53, 0xCD, 0xE6, 0xD7, 0x7B, 0x0B, 0x2A])
        let limit = min(data.count, 8 << 20)
        guard let found = data.range(of: id, in: 0..<limit), found.lowerBound + 44 <= data.count else { return nil }
        let header = Int(data.u32(found.lowerBound + 32))
        let payload = Int(data.u32(found.lowerBound + 36))
        guard header + 64 < data.count, payload < data.count,
              data.subdata(in: header..<header + 22) == Data("Inno Setup Setup Data ".utf8) else { return nil }
        return (header, payload)
    }

    private static func version(in signature: Data) -> Version? {
        let text = String(decoding: signature, as: UTF8.self)
        guard let range = text.range(of: #"\d+\.\d+\.\d+"#, options: .regularExpression) else { return nil }
        return Version(parts: text[range].split(separator: ".").compactMap { Int($0) })
    }

    /// One header block: stored in 4 KB pieces, each with its CRC.
    private static func block(in data: Data, at position: inout Int) throws -> Data? {
        guard position + 9 <= data.count else { return nil }
        let size = Int(data.u32(position + 4))
        let compressed = data[position + 8] != 0
        guard crc32(data.subdata(in: position + 4..<position + 9)) == data.u32(position) else { return nil }
        position += 9
        let end = position + size
        guard end <= data.count else { return nil }
        var stored = Data(capacity: size)
        while position + 4 < end {
            let piece = data.subdata(in: position + 4..<min(position + 4 + 4096, end))
            guard crc32(piece) == data.u32(position) else { return nil }
            stored.append(piece)
            position += 4 + piece.count
        }
        position = end
        guard compressed else { return stored }

        var result = Data()
        let reader = try ChunkReader(kind: .lzma) { offset, count in
            stored.subdata(in: min(offset, stored.count)..<min(offset + count, stored.count))
        }
        while let piece = try reader.next() {
            result.append(piece)
            // A header is a few MB at most; more is a crafted file.
            guard result.count < 256 << 20 else { return nil }
        }
        return result
    }

    private static func locations(in data: Data, version: Version) -> [Location]? {
        let hashSize = version < Version(parts: [5, 3, 9]) ? 16 : 20
        // The flags take one or two bytes, by version. The right size
        // divides the block evenly and gives records that make sense.
        for flagSize in [2, 1] {
            let size = 36 + hashSize + 16 + flagSize
            guard !data.isEmpty, data.count % size == 0 else { continue }
            var result: [Location] = []
            for start in stride(from: 0, to: data.count, by: size) {
                let flags = Int(data[start + size - flagSize]) | (flagSize == 2 ? Int(data[start + size - 1]) << 8 : 0)
                result.append(Location(
                    firstSlice: Int(data.u32(start)), lastSlice: Int(data.u32(start + 4)),
                    chunkOffset: UInt64(data.u32(start + 8)),
                    fileOffset: data.u64(start + 12), size: data.u64(start + 20),
                    chunkSize: data.u64(start + 28),
                    hash: data.subdata(in: start + 36..<start + 36 + hashSize),
                    encrypted: flags & 0x40 != 0, compressed: flags & 0x80 != 0))
            }
            if result.allSatisfy({ $0.firstSlice <= $0.lastSlice && $0.lastSlice < 1000
                && $0.size < 1 << 40 && $0.fileOffset < 1 << 40 && $0.chunkSize < 1 << 40 }) {
                return result
            }
        }
        return nil
    }

    /// The file records: a destination ("{app}\Graphics\…"), the other
    /// strings, the Windows versions, then the number of its location.
    private static func files(in data: Data, version: Version, unicode: Bool,
                              count: Int) -> [(path: String, location: Int)] {
        // Font, assembly name (5.2.5+), components, tasks, languages,
        // check, after install, before install.
        let strings = version < Version(parts: [5, 2, 5]) ? 7 : 8
        let brace = unicode ? Data([0x7B, 0x00]) : Data([0x7B])
        var found: [(path: String, location: Int)] = []
        var search = 0
        while let hit = data.range(of: brace, in: search..<data.count) {
            search = hit.lowerBound + 1
            let start = hit.lowerBound - 4
            guard start >= 0 else { continue }
            var position = start
            guard let raw = string(in: data, at: &position, limit: 2048),
                  let path = destination(raw, unicode: unicode) else { continue }
            var complete = true
            for _ in 0..<strings where complete {
                complete = string(in: data, at: &position, limit: 4096) != nil
            }
            // Windows versions (20), location, attributes, size of an
            // outside file (0 for one in the installer), permissions.
            guard complete, position + 38 <= data.count else { continue }
            let location = Int(data.u32(position + 20))
            guard location < count, data.u64(position + 28) == 0 else { continue }
            let permission = UInt16(data[position + 36]) | UInt16(data[position + 37]) << 8
            guard permission == 0xFFFF || permission < 64 else { continue }
            found.append((path, location))
            search = position
        }
        // A folder's record can pass for a file's: files are what is
        // left without anything inside.
        let folders = Set(found.flatMap { file -> [String] in
            var parents: [String] = []
            var path = file.path.lowercased() as NSString
            while path.contains("/") {
                path = path.deletingLastPathComponent as NSString
                parents.append(path as String)
            }
            return parents
        })
        return found.filter { !folders.contains($0.path.lowercased()) }
    }

    private static func string(in data: Data, at position: inout Int, limit: Int) -> Data? {
        guard position + 4 <= data.count else { return nil }
        let length = Int(data.u32(position))
        guard length <= limit, position + 4 + length <= data.count else { return nil }
        defer { position += 4 + length }
        return data.subdata(in: position + 4..<position + 4 + length)
    }

    /// "{app}\Audio\BGM\Airship.ogg" → "Audio/BGM/Airship.ogg".
    private static func destination(_ raw: Data, unicode: Bool) -> String? {
        let decoded = unicode ? String(data: raw, encoding: .utf16LittleEndian)
            : (String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .shiftJIS)
                ?? String(data: raw, encoding: .windowsCP1252))
        guard let text = decoded, text.hasPrefix("{"), text.contains("}\\") else { return nil }
        let parts = text.split(separator: "\\").dropFirst().map(String.init)
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains("."),
              !parts.contains(where: { $0.contains("/") || $0.contains("\0") }) else { return nil }
        return parts.joined(separator: "/")
    }

    // MARK: Unpacking

    /// Writes every file under `destination`, checked against the
    /// installer's own hashes.
    func extract(to destination: URL) throws {
        let fm = FileManager.default
        let slices = try Slices(exe: exe, dataOffset: dataOffset)

        // Several names can share one file; many files share one chunk,
        // which only reads forward.
        var names: [Int: [String]] = [:]
        for file in files { names[file.location, default: []].append(file.path) }
        let chunks = Dictionary(grouping: names.keys) { key in
            [UInt64(locations[key].firstSlice), locations[key].chunkOffset]
        }
        for chunk in chunks.keys.sorted(by: { $0.lexicographicallyPrecedes($1) }) {
            let members = chunks[chunk]!.sorted {
                (locations[$0].fileOffset, $0) < (locations[$1].fileOffset, $1)
            }
            let first = locations[members[0]]
            if first.encrypted { throw ArchiveExtractor.ExtractError.encrypted }
            let reader = try slices.chunk(first.firstSlice, offset: first.chunkOffset,
                                          size: first.chunkSize, compressed: first.compressed)
            var position: UInt64 = 0
            var pending = Data()
            var written: (offset: UInt64, url: URL)?

            for member in members {
                let location = locations[member]
                let targets = names[member]!.map { destination.appendingPathComponent($0) }
                for target in targets {
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? fm.removeItem(at: target)
                }
                let target = targets[0]
                if let written, written.offset == location.fileOffset, location.size > 0 {
                    // The same bytes under another record.
                    try fm.copyItem(at: written.url, to: target)
                } else {
                    guard location.fileOffset >= position else { throw Self.unsupported(exe) }
                    guard fm.createFile(atPath: target.path, contents: nil) else {
                        throw ArchiveExtractor.ExtractError.failed(target.lastPathComponent)
                    }
                    let output = try FileHandle(forWritingTo: target)
                    defer { try? output.close() }
                    var skip = location.fileOffset - position
                    var left = location.size
                    var sha = Insecure.SHA1()
                    var md5 = Insecure.MD5()
                    while skip > 0 || left > 0 {
                        if pending.isEmpty {
                            guard let more = try reader.next() else {
                                throw ArchiveExtractor.ExtractError.failed(target.lastPathComponent)
                            }
                            pending = more
                            continue
                        }
                        if skip > 0 {
                            let step = min(UInt64(pending.count), skip)
                            pending = Data(pending.dropFirst(Int(step)))
                            skip -= step
                            continue
                        }
                        let step = min(UInt64(pending.count), left)
                        let piece = Data(pending.prefix(Int(step)))
                        pending = Data(pending.dropFirst(Int(step)))
                        try output.write(contentsOf: piece)
                        if location.hash.count == 20 { sha.update(data: piece) } else { md5.update(data: piece) }
                        left -= step
                    }
                    position = location.fileOffset + location.size
                    let hash = location.hash.count == 20 ? Data(sha.finalize()) : Data(md5.finalize())
                    // Programs are stored transformed; Ember has no use
                    // for them, and their hash is of the original.
                    let program = ["exe", "dll"].contains(target.pathExtension.lowercased())
                    guard program || hash == location.hash else {
                        throw ArchiveExtractor.ExtractError.failed(target.lastPathComponent)
                    }
                    written = (location.fileOffset, target)
                }
                for copy in targets.dropFirst() where copy != target {
                    try? fm.removeItem(at: copy)
                    try fm.copyItem(at: target, to: copy)
                }
            }
        }
    }

    /// The installer's data: inside the .exe, or in Setup-1.bin,
    /// Setup-2.bin… read as one.
    private final class Slices {
        private let exe: URL
        private let dataOffset: UInt64
        private var handles: [Int: (handle: FileHandle, size: UInt64)] = [:]

        init(exe: URL, dataOffset: UInt64) throws {
            self.exe = exe
            self.dataOffset = dataOffset
        }

        deinit { handles.values.forEach { try? $0.handle.close() } }

        private func slice(_ index: Int) throws -> (handle: FileHandle, size: UInt64) {
            if let open = handles[index] { return open }
            let url: URL
            if dataOffset > 0 {
                guard index == 0 else { throw InnoSetup.unsupported(exe) }
                url = exe
            } else {
                let wanted = "\(exe.deletingPathExtension().lastPathComponent)-\(index + 1).bin"
                let folder = exe.deletingLastPathComponent()
                let siblings = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                guard let name = siblings.first(where: { $0.lowercased() == wanted.lowercased() }) else {
                    throw ArchiveExtractor.ExtractError.missingPart(exe.lastPathComponent, wanted)
                }
                url = folder.appendingPathComponent(name)
            }
            let handle = try FileHandle(forReadingFrom: url)
            let open = (handle, try handle.seekToEnd())
            handles[index] = open
            return open
        }

        func chunk(_ index: Int, offset: UInt64, size: UInt64, compressed: Bool) throws -> ChunkReader {
            var slice = index
            var position = dataOffset + offset
            /// The next bytes, moving on to the next slice (after its
            /// 12-byte header) when one ends.
            func read(_ count: Int) throws -> Data {
                var result = Data()
                while result.count < count {
                    let (handle, end) = try self.slice(slice)
                    if position >= end {
                        guard dataOffset == 0 else { break }
                        slice += 1
                        position = 12
                        continue
                    }
                    try handle.seek(toOffset: position)
                    guard let data = try handle.read(upToCount: count - result.count), !data.isEmpty else { break }
                    result.append(data)
                    position += UInt64(data.count)
                }
                return result
            }
            guard try read(4) == Data([0x7A, 0x6C, 0x62, 0x1A]) else { throw InnoSetup.unsupported(exe) }
            var left = size
            var peeked = try read(Int(min(left, 5)))
            left -= UInt64(peeked.count)
            let kind: ChunkReader.Kind
            if !compressed {
                kind = .stored
            } else if peeked.starts(with: Data("BZh".utf8)) {
                kind = .bzip2
            } else if peeked.count == 5, peeked[0] == 0x5D {
                kind = .lzma
            } else {
                throw InnoSetup.unsupported(exe)
            }
            return try ChunkReader(kind: kind) { _, count in
                if !peeked.isEmpty {
                    let head = Data(peeked.prefix(count))
                    peeked = Data(peeked.dropFirst(head.count))
                    return head
                }
                guard left > 0 else { return Data() }
                let data = try read(Int(min(UInt64(count), left)))
                left -= UInt64(data.count)
                return data
            }
        }
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return ~crc
    }

    private static let crcTable: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in
            value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1
        }
    }
}

/// A stream of compressed bytes with no archive around it, read through
/// libarchive's "raw" format.
private final class ChunkReader {
    enum Kind { case stored, lzma, bzip2 }

    /// `read(offset, count)`: the next bytes of the stream, empty at its end.
    private let read: (Int, Int) throws -> Data
    private let kind: Kind
    private var offset = 0
    private var header = 0
    private var current = NSData()
    private var archive: OpaquePointer?
    private var failure: Error?

    init(kind: Kind, read: @escaping (Int, Int) throws -> Data) throws {
        self.kind = kind
        self.read = read
        guard kind != .stored else { return }
        guard let archive = archive_read_new() else {
            throw ArchiveExtractor.ExtractError.cannotOpen(String(localized: "memória"))
        }
        self.archive = archive
        archive_read_support_format_raw(archive)
        if kind == .lzma { archive_read_support_filter_lzma(archive) } else { archive_read_support_filter_bzip2(archive) }
        archive_read_set_read_callback(archive) { _, client, out in
            let reader = Unmanaged<ChunkReader>.fromOpaque(client!).takeUnretainedValue()
            do {
                reader.current = try reader.input() as NSData
            } catch {
                reader.failure = error
                return -1
            }
            out?.pointee = reader.current.bytes
            return la_ssize_t(reader.current.length)
        }
        archive_read_set_callback_data(archive, Unmanaged.passUnretained(self).toOpaque())
        var entry: OpaquePointer?
        guard archive_read_open1(archive) == ARCHIVE_OK,
              archive_read_next_header(archive, &entry) >= ARCHIVE_WARN else { throw error }
    }

    deinit { if let archive { archive_read_free(archive) } }

    /// Inno keeps the 5 LZMA properties and leaves out the size; a
    /// .lzma file has 8 bytes for it (all ones: unknown).
    private func input() throws -> Data {
        if kind == .lzma, header == 0 {
            var properties = Data()
            while properties.count < 5 {
                let more = try read(offset, 5 - properties.count)
                guard !more.isEmpty else { return Data() }
                offset += more.count
                properties.append(more)
            }
            header = 1
            // With the first bytes behind it: the format check wants
            // more than the header alone.
            let start = try read(offset, 1 << 16)
            offset += start.count
            return properties + Data(repeating: 0xFF, count: 8) + start
        }
        let data = try read(offset, 1 << 18)
        offset += data.count
        return data
    }

    /// The next unpacked bytes, nil at the end.
    func next() throws -> Data? {
        guard let archive else {
            let data = try read(offset, 1 << 18)
            offset += data.count
            return data.isEmpty ? nil : data
        }
        var buffer: UnsafeRawPointer?
        var size = 0
        var position: la_int64_t = 0
        let status = archive_read_data_block(archive, &buffer, &size, &position)
        if status == ARCHIVE_EOF { return nil }
        guard status >= ARCHIVE_WARN else { throw error }
        guard let buffer, size > 0 else { return nil }
        return Data(bytes: buffer, count: size)
    }

    private var error: Error {
        failure ?? ArchiveExtractor.ExtractError.failed(
            archive.flatMap { archive_error_string($0) }.map { String(cString: $0) } ?? String(localized: "erro desconhecido"))
    }
}

private extension Data {
    func u32(_ offset: Int) -> UInt32 {
        let i = startIndex + offset
        return UInt32(self[i]) | UInt32(self[i + 1]) << 8 | UInt32(self[i + 2]) << 16 | UInt32(self[i + 3]) << 24
    }

    func u64(_ offset: Int) -> UInt64 { UInt64(u32(offset)) | UInt64(u32(offset + 4)) << 32 }
}
