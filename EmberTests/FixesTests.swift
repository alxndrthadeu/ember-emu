import CryptoKit
import XCTest
@testable import Ember

/// Fixes from the 1.3 review: keys held by two buttons, merging a
/// backup's settings, game files kept out of save imports.
@MainActor
final class ControlMapperTests: XCTestCase {
    private var events: [(Int32, Bool)] = []

    private func mapper(_ profile: ControlProfile) -> ControlMapper {
        let mapper = ControlMapper()
        mapper.profile = profile
        mapper.inject = { [unowned self] scancode, down in events.append((scancode, down)) }
        return mapper
    }

    private var shift: KeyboardKey { KeyboardKey(scancode: 225) }

    func testKeyHeldByTwoButtonsWaitsForBoth() {
        var profile = ControlProfile.standard
        profile.put(shift, on: .x)
        profile.put(shift, on: .start)
        let mapper = mapper(profile)

        mapper.press(.x)
        mapper.press(.start)
        mapper.release(.start)
        XCTAssertEqual(events.map(\.1), [true], "Shift goes down once and stays down while X holds it")
        mapper.release(.x)
        XCTAssertEqual(events.map(\.1), [true, false])
        XCTAssertTrue(events.allSatisfy { $0.0 == 225 })
    }

    func testDirectionAndButtonOnTheSameKey() {
        var profile = ControlProfile.standard
        profile.switchToKeyboard()
        let w = KeyboardKey(scancode: 26)
        profile.put(w, on: .up)
        profile.put(w, on: .r)
        let mapper = mapper(profile)

        mapper.press(.up)
        mapper.press(.r)
        mapper.release(.r)
        XCTAssertEqual(events.count, 1)
        mapper.release(.up)
        XCTAssertEqual(events.map(\.1), [true, false])
    }

    func testReleaseAllLetsGoOfEveryKey() {
        var profile = ControlProfile.standard
        profile.put(shift, on: .x)
        profile.put(shift, on: .start)
        let mapper = mapper(profile)
        mapper.press(.x)
        mapper.press(.start)
        mapper.press(.down)
        mapper.releaseAll()
        XCTAssertEqual(events.filter { $0.1 }.count, events.filter { !$0.1 }.count)
        mapper.release(.x)
        XCTAssertEqual(events.filter { !$0.1 }.count, 2, "nothing left to let go of")
    }
}

final class BackupMergeTests: XCTestCase {
    func testDictionariesKeepThisDevicesKeys() {
        let merged = EmberBackup.merged(["a": "local", "b": "local"], with: ["b": "backup", "c": "backup"])
        XCTAssertEqual(merged as? [String: String], ["a": "local", "b": "backup", "c": "backup"])
    }

    func testJSONMappingsMergeByGame() throws {
        let local = try JSONSerialization.data(withJSONObject: ["Game A": ["name": "A"], "Game B": ["name": "B"]])
        let backup = try JSONSerialization.data(withJSONObject: ["Game B": ["name": "B2"]])
        let merged = try XCTUnwrap(EmberBackup.merged(local, with: backup) as? Data)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: merged) as? [String: [String: String]])
        XCTAssertEqual(object["Game A"]?["name"], "A")
        XCTAssertEqual(object["Game B"]?["name"], "B2")
    }

    func testJSONListsMergeByID() throws {
        let local = try JSONSerialization.data(withJSONObject: [["id": "1", "v": "local"], ["id": "2", "v": "local"]])
        let backup = try JSONSerialization.data(withJSONObject: [["id": "2", "v": "backup"], ["id": "3", "v": "backup"]])
        let merged = try XCTUnwrap(EmberBackup.merged(local, with: backup) as? Data)
        let list = try XCTUnwrap(JSONSerialization.jsonObject(with: merged) as? [[String: String]])
        XCTAssertEqual(Set(list.compactMap { $0["id"] }), ["1", "2", "3"])
        XCTAssertEqual(list.first { $0["id"] == "2" }?["v"], "backup")
    }

    func testPlainValuesTakeTheBackup() {
        XCTAssertEqual(EmberBackup.merged("local", with: "backup") as? String, "backup")
        XCTAssertEqual(EmberBackup.merged(nil, with: 3) as? Int, 3)
    }
}

final class SaveImportTests: XCTestCase {
    func testGameFilesAreNotSaves() {
        for path in ["Data/Scripts.rxdata", "Game.ini", "Game.exe", "Game.rgss3a", "Graphics/Titles/t.png",
                     "Scripts.rvdata2", "RGSS104E.dll"] {
            XCTAssertTrue(SaveManager.isGameFile(path), path)
        }
        for path in ["Save01.rvdata2", "Save1.rxdata", "Game.rxdata", "Game_1.rxdata", "Save Data/File A.rxdata"] {
            XCTAssertFalse(SaveManager.isGameFile(path), path)
        }
    }
}

final class GameKeyScannerBlockTests: XCTestCase {
    func testCommentBlocksAndDebugBlocksDoNotCount() {
        let code = """
        =begin
        Input.triggerex?(:F6)
        =end
        if $DEBUG
          if Input.triggerex?(:F7)
            puts 1
          end
        else
          Input.triggerex?(:F8)
        end
        x = 1 # Input.triggerex?(:F9)
        s = "#{Input::F5}" if Input.triggerex?(:Q)
        """
        let names = GameKeyScanner.keys(inCode: code).map(\.name)
        XCTAssertEqual(Set(names), ["F8", "F5", "Q"])
    }

    func testTypingScriptsDoNotListTheAlphabet() {
        let code = (0x41...0x5A).map { "Input.triggerex?(0x\(String($0, radix: 16)))" }.joined(separator: "\n")
            + "\nInput.triggerex?(:F5)"
        XCTAssertEqual(GameKeyScanner.keys(inCode: code).map(\.name), ["F5"])
    }
}

final class GameUpdaterTests: XCTestCase {
    private func makeGame(at folder: URL, title: String, scripts: String, save: String?) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder.appendingPathComponent("Data"), withIntermediateDirectories: true)
        try "[Game]\nTitle=\(title)\nLibrary=System\\RGSS301.dll\n".write(
            to: folder.appendingPathComponent("Game.ini"), atomically: true, encoding: .utf8)
        try scripts.write(to: folder.appendingPathComponent("Data/Scripts.rvdata2"), atomically: true, encoding: .utf8)
        if let save {
            try save.write(to: folder.appendingPathComponent("Save01.rvdata2"), atomically: true, encoding: .utf8)
        }
    }

    func testNewVersionTakesTheOldPlaceAndKeepsSaves() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("UpdaterTest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let old = root.appendingPathComponent("Updater Test Game")
        let new = root.appendingPathComponent("Updater Test Game 2")
        try makeGame(at: old, title: "Updater Test Game", scripts: "v1", save: "progress")
        try makeGame(at: new, title: "Updater Test Game", scripts: "v2", save: nil)
        let existing = try XCTUnwrap(GameEntry(folder: old))
        let incoming = try XCTUnwrap(GameEntry(folder: new))
        XCTAssertEqual(GameUpdater.existingVersion(of: incoming, in: [existing, incoming])?.id, existing.id)

        let carried = try GameUpdater.update(GameUpdater.Offer(incoming: incoming, existing: existing))
        XCTAssertEqual(carried, 1)
        XCTAssertFalse(fm.fileExists(atPath: new.path))
        XCTAssertEqual(try String(contentsOf: old.appendingPathComponent("Data/Scripts.rvdata2"), encoding: .utf8), "v2")
        XCTAssertEqual(try String(contentsOf: old.appendingPathComponent("Save01.rvdata2"), encoding: .utf8), "progress")
        try? fm.removeItem(at: SaveManager.backupsFolder(for: existing))
    }
}

final class SaveSyncTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!
    private var game: SaveSync.GameFolders!

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("SyncTest-\(UUID().uuidString)")
        let id = "Sync Test \(UUID().uuidString.prefix(8))"
        game = SaveSync.GameFolders(id: id, title: "Sync Test", folder: root.appendingPathComponent("game"),
                                    userData: root.appendingPathComponent("userdata"),
                                    states: root.appendingPathComponent("states"))
        for folder in [game.folder, game.userData, game.states] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    override func tearDown() {
        try? fm.removeItem(at: root)
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? fm.removeItem(at: documents.appendingPathComponent("Backups/\(game.id)"))
    }

    private var cloud: URL { root.appendingPathComponent("cloud") }

    private func write(_ text: String, _ url: URL, age: TimeInterval = 0) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
    }

    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    /// Many syncs of one game at once (the library, a save going up, the
    /// saves screen): one at a time, so each file goes up once and the
    /// next run finds nothing left to do.
    func testSyncsOfOneGameWaitForEachOther() throws {
        for slot in 1...20 {
            try write("save \(slot)", game.folder.appendingPathComponent(String(format: "Save%02d.rvdata2", slot)), age: 100)
        }
        let game = self.game!
        let cloud = self.cloud
        let uploads = Atomic(0)
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            let report = SaveSync.sync([game], root: cloud)
            uploads.add(report.uploaded)
            XCTAssertTrue(report.conflicts.isEmpty)
        }
        XCTAssertEqual(uploads.value, 20)
        let again = SaveSync.sync([game], root: cloud)
        XCTAssertEqual(again.uploaded + again.downloaded, 0)
    }

    func testUpThenDownThenConflict() throws {
        let local = game.folder.appendingPathComponent("Save01.rvdata2")
        let remote = cloud.appendingPathComponent("\(game.id)/folder/Save01.rvdata2")
        try write("one", local, age: 100)
        try write("essentials", game.userData.appendingPathComponent("Game.rxdata"), age: 100)
        var report = SaveSync.sync([game], root: cloud)
        XCTAssertEqual(report.uploaded, 2)
        XCTAssertEqual(read(remote), "one")

        // Nothing changed: nothing moves.
        report = SaveSync.sync([game], root: cloud)
        XCTAssertEqual(report.uploaded + report.downloaded, 0)

        // Another device saved: it comes down.
        try write("two", remote, age: 50)
        report = SaveSync.sync([game], root: cloud)
        XCTAssertEqual(report.downloaded, 1)
        XCTAssertEqual(read(local), "two")

        // Both sides saved: the newer one wins, nothing is lost.
        try write("three-here", local, age: 10)
        try write("three-there", remote, age: 20)
        report = SaveSync.sync([game], root: cloud)
        XCTAssertEqual(report.conflicts, ["Sync Test"])
        XCTAssertEqual(read(local), "three-here")
        XCTAssertEqual(read(remote), "three-here")
    }

    func testIncomingSaveAndWhoSavedLast() throws {
        SaveSync.deviceName = "Mac de Teste"
        let local = game.folder.appendingPathComponent("Save01.rvdata2")
        let remote = cloud.appendingPathComponent("\(game.id)/folder/Save01.rvdata2")
        try write("one", local, age: 100)
        let report = SaveSync.sync([game], root: cloud)
        XCTAssertEqual(report.games[game.id]?.uploaded, 1)
        XCTAssertEqual(report.games[game.id]?.lastDevice, "Mac de Teste")
        XCTAssertFalse(SaveSync.hasIncoming(game, root: cloud))

        // Another device saved: something is coming until the next sync.
        try write("two", remote, age: 10)
        XCTAssertTrue(SaveSync.hasIncoming(game, root: cloud))
        _ = SaveSync.sync([game], root: cloud)
        XCTAssertFalse(SaveSync.hasIncoming(game, root: cloud))
        XCTAssertEqual(read(local), "two")
    }

    /// While a game plays: what it saved goes up, nothing comes down
    /// under it, and the next full sync still brings what waited.
    func testUploadOnlyNeverTouchesTheRunningGame() throws {
        let mine = game.folder.appendingPathComponent("Save01.rvdata2")
        let theirs = game.folder.appendingPathComponent("Save02.rvdata2")
        try write("one", mine, age: 100)
        try write("old", theirs, age: 100)
        _ = SaveSync.sync([game], root: cloud)

        // The game saves slot 1; another device saved slot 2 meanwhile.
        try write("one-new", mine, age: 5)
        try write("two-from-mac", cloud.appendingPathComponent("\(game.id)/folder/Save02.rvdata2"), age: 10)
        var report = SaveSync.sync([game], root: cloud, uploadOnly: true)
        XCTAssertEqual(report.uploaded, 1)
        XCTAssertEqual(report.downloaded, 0)
        XCTAssertEqual(read(cloud.appendingPathComponent("\(game.id)/folder/Save01.rvdata2")), "one-new")
        XCTAssertEqual(read(theirs), "old")

        // After the game: the other device's save comes down.
        report = SaveSync.sync([game], root: cloud)
        XCTAssertEqual(report.downloaded, 1)
        XCTAssertEqual(read(theirs), "two-from-mac")
    }

    /// By hand: sending replaces iCloud's copy even when iCloud's is
    /// newer, bringing replaces this device's, and the next automatic
    /// sync sees both sides in step.
    func testSendAndBringByHand() throws {
        let local = game.folder.appendingPathComponent("Save01.rvdata2")
        let remote = cloud.appendingPathComponent("\(game.id)/folder/Save01.rvdata2")
        try write("mine-old", local, age: 100)
        try write("theirs-new", remote, age: 10)

        XCTAssertEqual(try SaveSync.sendAll(game, root: cloud).sent, 1)
        XCTAssertEqual(read(remote), "mine-old")
        XCTAssertEqual(SaveSync.cloudSide(game, root: cloud).files, 1)
        var report = SaveSync.sync([game], root: cloud)
        XCTAssertEqual(report.uploaded + report.downloaded, 0)

        try write("theirs-again", remote, age: 5)
        let result = try SaveSync.bringAll(game, root: cloud)
        XCTAssertEqual(result.brought, 1)
        XCTAssertEqual(read(local), "theirs-again")
        report = SaveSync.sync([game], root: cloud)
        XCTAssertEqual(report.uploaded + report.downloaded, 0)

        XCTAssertThrowsError(try SaveSync.bringAll(SaveSync.GameFolders(
            id: "Empty \(UUID())", title: "Empty", folder: root, userData: root, states: root), root: cloud))
    }

    /// By hand, the two sides end up the same: files only the other side
    /// had are taken out (kept in Backups), and a file iCloud has not
    /// brought down yet stops the send until it is here.
    func testByHandBothSidesEndUpTheSame() throws {
        let one = game.folder.appendingPathComponent("Save01.rvdata2")
        let cloudGame = cloud.appendingPathComponent("\(game.id)/folder")
        try write("one", one, age: 50)
        try write("two-only-in-icloud", cloudGame.appendingPathComponent("Save02.rvdata2"), age: 40)

        // A placeholder in iCloud: nothing changes yet.
        let placeholder = cloudGame.appendingPathComponent(".Save03.rvdata2.icloud")
        try write("", placeholder, age: 30)
        XCTAssertEqual(try SaveSync.sendAll(game, root: cloud).waiting, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cloudGame.appendingPathComponent("Save02.rvdata2").path))
        try FileManager.default.removeItem(at: placeholder)

        XCTAssertEqual(try SaveSync.sendAll(game, root: cloud).waiting, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cloudGame.appendingPathComponent("Save02.rvdata2").path))
        XCTAssertEqual(read(cloudGame.appendingPathComponent("Save01.rvdata2")), "one")

        // Now a save only on this device: bringing takes it out.
        let four = game.folder.appendingPathComponent("Save04.rvdata2")
        try write("four-only-here", four, age: 20)
        _ = try SaveSync.bringAll(game, root: cloud)
        XCTAssertFalse(FileManager.default.fileExists(atPath: four.path))
        XCTAssertEqual(read(one), "one")
    }

    func testAGameCanSyncOnlyByHand() {
        XCTAssertTrue(SaveSync.syncsAutomatically(game.id))
        SaveSync.setSyncsAutomatically(false, for: game.id)
        XCTAssertFalse(SaveSync.syncsAutomatically(game.id))
        SaveSync.setSyncsAutomatically(true, for: game.id)
        XCTAssertTrue(SaveSync.syncsAutomatically(game.id))
    }
}

@MainActor
final class RubySuggestionTests: XCTestCase {
    func testVersionErrorsSuggestTheOtherRuby() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("RubyTest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: folder) }
        try fm.createDirectory(at: folder.appendingPathComponent("Data"), withIntermediateDirectories: true)
        try "[Game]\nTitle=Ruby Test\nLibrary=RGSS102E.dll\n".write(
            to: folder.appendingPathComponent("Game.ini"), atomically: true, encoding: .utf8)
        try "x".write(to: folder.appendingPathComponent("Data/Scripts.rxdata"), atomically: true, encoding: .utf8)
        let game = try XCTUnwrap(GameEntry(folder: folder))
        let suggestion = EngineSession.rubySuggestion(for: "Script 'Main' line 3: SyntaxError occurred.", game: game)
        XCTAssertNotNil(suggestion)
        XCTAssertNotEqual(suggestion?.version, game.rubyVersion)
        XCTAssertNil(EngineSession.rubySuggestion(for: "Unable to find file Graphics/Titles/x", game: game))
    }
}

/// A counter shared by threads in a test.
private final class Atomic: @unchecked Sendable {
    private let lock = NSLock()
    private var count: Int
    init(_ value: Int) { count = value }
    var value: Int { lock.withLock { count } }
    func add(_ n: Int) { lock.withLock { count += n } }
}

/// With a game controller connected the game takes the whole screen.
final class PictureOnlyTests: XCTestCase {
    private func layout(_ device: ControllerContext.Device, portrait: Bool, aspect: CGFloat, screen: CGFloat) -> SkinLayout {
        ControllerLayouts.pictureOnly(in: ControllerContext(device: device, portrait: portrait, type: .classic2,
                                                            gameAspect: aspect, screenAspect: screen))
    }

    func testPictureIsBiggerThanWithButtonsAndInsideTheScreen() throws {
        let duo = ControllerContext.Device.duo(viewAspect: 1.46, partiallyOpen: false)
        let screens: [(ControllerContext.Device, CGFloat)] = [(.phone, 2.17), (duo, 1.46)]
        let aspects: [CGFloat] = [4 / 3, 1.46, 16 / 9]
        for (device, screen) in screens {
            for portrait in [true, false] {
                for aspect in aspects {
                    let alone = layout(device, portrait: portrait, aspect: aspect, screen: screen)
                    let picture = try XCTUnwrap(alone.screen)
                    XCTAssertTrue(alone.items.isEmpty)
                    XCTAssertTrue(CGRect(origin: .zero, size: alone.mappingSize).insetBy(dx: -0.5, dy: -0.5).contains(picture))
                    XCTAssertEqual(picture.width / picture.height, aspect, accuracy: 0.01)

                    let context = ControllerContext(device: device, portrait: portrait, type: .classic2,
                                                    gameAspect: aspect, screenAspect: screen)
                    let buttons = ControllerLayouts.layout(for: BuiltInSkins.ember, in: context)
                    let small = try XCTUnwrap(buttons.screen)
                    XCTAssertGreaterThan(picture.width / alone.mappingSize.width, small.width / buttons.mappingSize.width)
                }
            }
        }
    }
}

/// A Windows installer made with Inno Setup, like the official RTPs:
/// a tiny one put together here, with nothing compressed.
final class InnoSetupTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Inno-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func u32(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) } }
    private func u64(_ value: Int) -> Data { withUnsafeBytes(of: UInt64(value).littleEndian) { Data($0) } }
    private func text(_ value: String) -> Data {
        let data = value.data(using: .utf16LittleEndian)!
        return u32(data.count) + data
    }

    private func crc(_ data: Data) -> Data {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 == 1 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1 }
        }
        return u32(Int(~crc))
    }

    private func block(_ content: Data) -> Data {
        var pieces = Data()
        for start in stride(from: 0, to: content.count, by: 4096) {
            let piece = content.subdata(in: start..<min(start + 4096, content.count))
            pieces += crc(piece) + piece
        }
        let head = u32(pieces.count) + Data([0])
        return crc(head) + head + pieces
    }

    /// Setup.exe and Setup-1.bin holding `files`.
    private func makeInstaller(_ files: [(String, Data)], brokenHash: Bool = false) throws {
        var names = Data(repeating: 0, count: 200), places = Data(), chunk = Data()
        for (index, (path, content)) in files.enumerated() {
            names += text("") + text(path) + Data(repeating: 0, count: 32 + 20) + u32(index) + u32(0) + u64(0)
                + Data([0xFF, 0xFF, 0, 0, 0, 0, 0])
            var hash = Data(Insecure.SHA1.hash(data: content))
            if brokenHash { hash[0] ^= 1 }
            places += u32(0) + u32(0) + u32(12) + u64(chunk.count) + u64(content.count) + u64(0) + hash
                + Data(repeating: 0, count: 16 + 2)
            chunk += content
        }
        // The chunk's size goes in every record that points at it.
        for index in files.indices {
            places.replaceSubrange(index * 74 + 28..<index * 74 + 36, with: u64(chunk.count))
        }
        let signature = Data("Inno Setup Setup Data (5.4.2) (u)".utf8)
        let table = Data([0x72, 0x44, 0x6C, 0x50, 0x74, 0x53, 0xCD, 0xE6, 0xD7, 0x7B, 0x0B, 0x2A])
            + u32(1) + u32(0) + u32(0) + u32(0) + u32(0) + u32(256) + u32(0) + u32(0)
        let exe = Data("MZ".utf8) + Data(repeating: 0, count: 98) + table
        try (exe + Data(repeating: 0, count: 256 - exe.count) + signature
            + Data(repeating: 0, count: 64 - signature.count) + block(names) + block(places))
            .write(to: folder.appendingPathComponent("Setup.exe"))
        try (Data("idska32\u{1A}".utf8) + u32(0) + Data([0x7A, 0x6C, 0x62, 0x1A]) + chunk)
            .write(to: folder.appendingPathComponent("Setup-1.bin"))
    }

    private let rtp: [(String, Data)] = [
        ("{app}\\Graphics\\Battlebacks1\\Grassland.png", Data(repeating: 7, count: 70_000)),
        ("{app}\\Audio\\BGM\\Battle1.ogg", Data("ogg".utf8)),
    ]

    func testUnpacksAndIsRecognizedAsTheRTP() throws {
        try makeInstaller(rtp)
        let out = folder.appendingPathComponent("out")
        try ArchiveExtractor.extract(folder.appendingPathComponent("Setup.exe"), to: out)
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("Graphics/Battlebacks1/Grassland.png")), rtp[0].1)
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("Audio/BGM/Battle1.ogg")), rtp[1].1)
        XCTAssertEqual(RTPStore.findRoot(in: out)?.1, .vxace)
    }

    func testDamagedFileIsReported() throws {
        try makeInstaller(rtp, brokenHash: true)
        XCTAssertThrowsError(try ArchiveExtractor.extract(folder.appendingPathComponent("Setup.exe"),
                                                          to: folder.appendingPathComponent("out")))
    }

    func testMissingBinIsNamed() throws {
        try makeInstaller(rtp)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("Setup-1.bin"))
        XCTAssertThrowsError(try ArchiveExtractor.extract(folder.appendingPathComponent("Setup.exe"),
                                                          to: folder.appendingPathComponent("out"))) { error in
            guard case ArchiveExtractor.ExtractError.missingPart(_, "Setup-1.bin") = error else { return XCTFail("\(error)") }
        }
    }

    func testPathsOutOfTheFolderAreSkipped() throws {
        try makeInstaller(rtp + [("{app}\\..\\evil.txt", Data("x".utf8))])
        try ArchiveExtractor.extract(folder.appendingPathComponent("Setup.exe"), to: folder.appendingPathComponent("out"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("evil.txt").path))
    }
}

/// The menu's Sound tile and silent mode.
@MainActor
final class SoundInSilentModeTests: XCTestCase {
    func testTileFollowsSilentModeAndOneTapTurnsSoundOn() {
        let audio = GameAudio.shared
        let before = (audio.soundOn, audio.ignoresSilentMode)
        defer {
            audio.silentModeChanged(to: false)
            (audio.soundOn, audio.ignoresSilentMode) = before
        }
        audio.soundOn = true
        audio.ignoresSilentMode = false
        audio.silentModeChanged(to: false)
        XCTAssertTrue(audio.audible)

        audio.silentModeChanged(to: true)
        XCTAssertFalse(audio.audible)
        audio.toggleAudible()
        XCTAssertTrue(audio.audible)
        XCTAssertFalse(audio.ignoresSilentMode, "only for now, not the setting")

        audio.toggleAudible()
        XCTAssertFalse(audio.audible)
        audio.silentModeChanged(to: false)
        XCTAssertFalse(audio.audible, "off stays off")

        audio.toggleAudible()
        audio.silentModeChanged(to: true)
        XCTAssertFalse(audio.audible, "back in silent mode, silent again")
    }
}
