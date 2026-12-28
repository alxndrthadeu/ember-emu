import Observation
import Foundation
import ZIPFoundation

/// The skins Ember knows: its own and the ones the player imported,
/// and which one is in use.
@MainActor
@Observable
final class SkinStore {
    static let shared = SkinStore()

    private(set) var imported: [Skin] = []
    var selectedID: String {
        didSet { UserDefaults.standard.set(selectedID, forKey: Self.selectedKey) }
    }

    private static let selectedKey = "skins.selected"

    var all: [Skin] { BuiltInSkins.all + imported }

    /// The skin chosen for each controller type. Clássico 2 botões keeps
    /// the old single choice (`selectedID`); the others have their own.
    private var typeChoices: [String: String] =
        UserDefaults.standard.dictionary(forKey: "skins.selectedByType") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(typeChoices, forKey: "skins.selectedByType") }
    }

    func skinID(for type: ControllerType) -> String {
        type == .classic2 ? selectedID : (typeChoices[type.rawValue] ?? BuiltInSkins.ember.id)
    }

    func skin(for type: ControllerType) -> Skin {
        all.first { $0.id == skinID(for: type) } ?? BuiltInSkins.ember
    }

    func select(_ skin: Skin, for type: ControllerType) {
        if type == .classic2 { selectedID = skin.id } else { typeChoices[type.rawValue] = skin.id }
    }

    /// The skin chosen for the game being played (Clássico 2 botões
    /// outside a game).
    var current: Skin { skin(for: controllerType) }

    /// The layout for an orientation. A skin without that orientation
    /// falls back to Ember Laranja's. `keyboard`: the game needs the
    /// keyboard button (built-in skins draw it next to the gear).
    /// The controller type of the game being played (Clássico 2 botões
    /// outside a game).
    var controllerType: ControllerType {
        EngineSession.shared.currentGame.map(ControllerTypeStore.type(for:)) ?? .classic2
    }

    /// The skin on screen (ControllerLayouts.effectiveSkin).
    var effectiveSkin: Skin {
        ControllerLayouts.effectiveSkin(current, type: controllerType)
    }

    /// A game controller is connected and the on-screen buttons step
    /// away for it (Ajustes › Esconder botões com controle).
    var hidesControls: Bool {
        ControllerMonitor.shared.connected && AppSettings.hideControlsWithController
    }

    /// The layout of the game screen now (ControllerLayouts has the rules).
    func layout(portrait: Bool, keyboard: Bool = false) -> SkinLayout {
        let context = ControllerContext.current(portrait: portrait, keyboard: keyboard, type: controllerType)
        if hidesControls { return ControllerLayouts.pictureOnly(in: context) }
        return ControllerLayouts.layout(for: effectiveSkin, in: context)
    }

    /// Built-in skins in portrait: the game across the full width, no
    /// frame (the default: the biggest picture), or in a thin frame.
    var portraitFullWidth = (UserDefaults.standard.object(forKey: "settings.portraitFullWidth") as? Bool ?? true) {
        didSet { UserDefaults.standard.set(portraitFullWidth, forKey: "settings.portraitFullWidth") }
    }

    /// iPhone Duo unfolded: game and controller on separate halves
    /// (true) or one big picture with the controller around it.
    var duoSplit = (UserDefaults.standard.object(forKey: "settings.duoSplit") as? Bool ?? true) {
        didSet { UserDefaults.standard.set(duoSplit, forKey: "settings.duoSplit") }
    }

    /// iPhone Duo DS layout: the game on the bottom window instead of
    /// the top screen.
    var duoGameBelow = UserDefaults.standard.bool(forKey: "settings.duoGameBelow") {
        didSet { UserDefaults.standard.set(duoGameBelow, forKey: "settings.duoGameBelow") }
    }

    private init() {
        selectedID = UserDefaults.standard.string(forKey: Self.selectedKey) ?? BuiltInSkins.ember.id
        reload()
        #if DEBUG
        // Development aid: EMBER_SKIN=<id> picks a skin at launch.
        if let id = ProcessInfo.processInfo.environment["EMBER_SKIN"] { selectedID = id }
        #endif
    }

    static var folder: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Skins", isDirectory: true)
    }

    func reload() {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: Self.folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        imported = folders
            .compactMap { try? SkinParser.parse(folder: $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        // Skins imported before the converter (or by an older format) get
        // their .ember package now, off the main thread, not at the first
        // game.
        let skins = imported
        Task.detached(priority: .utility) {
            for skin in skins { _ = EmberSkinConverter.package(for: skin) }
        }
    }

    /// Imports a .deltaskin / .manicskin (zip) or an unpacked skin
    /// folder, and selects it. A skin with the same identifier is
    /// replaced.
    @discardableResult
    func importSkin(from url: URL) throws -> Skin {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("Skin-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        let unpacked = work.appendingPathComponent("skin")
        if isFolder {
            try fm.copyItem(at: url, to: unpacked)
        } else {
            try fm.unzipItem(at: url, to: unpacked)
        }
        GameImporter.removeMacMetadata(in: unpacked)

        // Some archives wrap the skin in one more folder.
        let root = findInfo(in: unpacked) ?? unpacked
        let parsed = try SkinParser.parse(folder: root)

        try fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let safe = parsed.id.components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "-")
        let target = Self.folder.appendingPathComponent(safe, isDirectory: true)
        try? fm.removeItem(at: target)
        try fm.moveItem(at: root, to: target)

        reload()
        let skin = try SkinParser.parse(folder: target)
        // Converted right away (Converted.ember), so the first game with it
        // starts without the wait.
        EmberSkinConverter.forget(skin)
        _ = EmberSkinConverter.package(for: skin)
        // In use for the most capable type it fits: a SNES skin for
        // Clássico 4 botões, an N64 or PlayStation one for Moderno.
        let covers = skin.covers
        let type: ControllerType = covers.contains(.modern) ? .modern : covers.contains(.classic4) ? .classic4 : .classic2
        select(skin, for: type)
        return skin
    }

    func delete(_ skin: Skin) {
        guard case .imported(let folder) = skin.source else { return }
        try? FileManager.default.removeItem(at: folder)
        if selectedID == skin.id { selectedID = BuiltInSkins.ember.id }
        for (type, id) in typeChoices where id == skin.id { typeChoices[type] = nil }
        EmberSkinConverter.forget(skin)
        reload()
    }

    private func findInfo(in folder: URL, depth: Int = 2) -> URL? {
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.appendingPathComponent("info.json").path) { return folder }
        guard depth > 0 else { return nil }
        let children = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for child in children where (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            if let found = findInfo(in: child, depth: depth - 1) { return found }
        }
        return nil
    }

    /// File extensions that are skins.
    static let skinExtensions: Set<String> = ["deltaskin", "manicskin"]
}

