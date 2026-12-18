// SPDX-License-Identifier: GPL-2.0-or-later
import Foundation

/// MelonLoader support for Unity games running inside Husk's translation layer.
///
/// Mirrors the structure of GeodeSupport (Geode.swift):
///   - Stores MelonLoader artifacts and mod folders under `<appID>/melonloader/` inside TranslationLayer.root
///   - Prepares `Mods/`, `Plugins/`, and `UserData/` directories alongside the game's Unity data folder
///   - Provides status tracking so Settings/Launcher UI can enable, prepare, or diagnose MelonLoader per game
@MainActor
final class MelonLoaderSupport: ObservableObject {
    static let shared = MelonLoaderSupport()

    enum Status: Equatable {
        case idle
        case working(String)
        case ready(String)   // installed MelonLoader version string
        case failed(String)
    }

    @Published private(set) var status: [String: Status] = [:]

    nonisolated static func folder(_ appID: String) -> URL {
        TranslationLayer.root
            .appendingPathComponent(appID, isDirectory: true)
            .appendingPathComponent("melonloader", isDirectory: true)
    }

    nonisolated static func modsFolder(_ appID: String) -> URL {
        folder(appID).appendingPathComponent("Mods", isDirectory: true)
    }

    nonisolated static func pluginsFolder(_ appID: String) -> URL {
        folder(appID).appendingPathComponent("Plugins", isDirectory: true)
    }

    nonisolated static func userDataFolder(_ appID: String) -> URL {
        folder(appID).appendingPathComponent("UserData", isDirectory: true)
    }

    nonisolated static func versionFile(_ appID: String) -> URL {
        folder(appID).appendingPathComponent("version.txt")
    }

    nonisolated static func isPrepared(_ appID: String) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: modsFolder(appID).path)
            && fm.fileExists(atPath: pluginsFolder(appID).path)
            && fm.fileExists(atPath: userDataFolder(appID).path)
    }

    /// Ensures the MelonLoader directory layout exists for a given Unity appID.
    func prepare(appID: String, version: String = "0.6.x") {
        status[appID] = .working("Preparing MelonLoader folders...")
        let fm = FileManager.default
        do {
            for dir in [
                Self.folder(appID),
                Self.modsFolder(appID),
                Self.pluginsFolder(appID),
                Self.userDataFolder(appID)
            ] {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            try version.write(to: Self.versionFile(appID), atomically: true, encoding: .utf8)
            status[appID] = .ready(version)
        } catch {
            status[appID] = .failed(error.localizedDescription)
        }
    }

    /// Removes MelonLoader staged files for an appID without touching the game's core save data.
    func remove(appID: String) {
        let fm = FileManager.default
        let dir = Self.folder(appID)
        if fm.fileExists(atPath: dir.path) {
            try? fm.removeItem(at: dir)
        }
        status[appID] = .idle
    }
}
