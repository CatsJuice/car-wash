import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// One car in the garage. Built-in cars ship with the app; imported ones live
/// only in Application Support on this device.
struct GarageCar: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    var isBuiltIn: Bool = false
    /// File name inside the garage's Cars directory (imported cars only).
    var fileName: String?
    var byteSize: Int64?
    var flipped: Bool = false
    var thumbnailName: String?
    var created: Date = .now

    var credit: String {
        isBuiltIn ? AppInfo.builtInCredit : AppInfo.importedCredit
    }

    var sourceLine: String {
        if isBuiltIn {
            return flipped ? String(localized: "内置") + String(localized: " · 已掉头") : String(localized: "内置")
        }
        let size = Format.megabytes(byteSize ?? 0)
        var line = String(localized: "导入 · \(size)")
        if flipped {
            line += String(localized: " · 已掉头")
        }
        return line
    }
}

enum GarageError: LocalizedError {
    case unsupportedFormat
    case tooLarge
    case saveFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat: String(localized: "只支持 .glb 或单文件 .gltf")
        case .tooLarge: String(localized: "文件太大（超过 300 MB）")
        case .saveFailed(let reason): String(localized: "保存失败：\(reason)")
        }
    }
}

/// The persisted garage: a JSON list in Application Support, the model files
/// beside it, and the current car's id. Survives relaunch.
@MainActor
@Observable
final class GarageStore {
    struct Stored: Codable {
        var cars: [GarageCar]
        var current: String
        var builtInFlipped: Bool?
    }

    static let maxImportBytes: Int64 = 300 * 1024 * 1024

    private let baseBuiltIn = GarageCar(id: "concept", name: "Car Concept", isBuiltIn: true, fileName: "carconcept.glb")
    private(set) var builtInFlipped = false

    var builtIn: GarageCar {
        var car = baseBuiltIn
        car.flipped = builtInFlipped
        return car
    }

    private(set) var imported: [GarageCar] = []
    private(set) var currentID: String = "concept"
    private(set) var thumbnails: [String: UIImage] = [:]

    private let root: URL
    private let carsDirectory: URL
    private let thumbsDirectory: URL
    private let metadataURL: URL

    init(root: URL? = nil) {
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CarWash", isDirectory: true)
        self.root = base
        self.carsDirectory = base.appendingPathComponent("Cars", isDirectory: true)
        self.thumbsDirectory = base.appendingPathComponent("Thumbnails", isDirectory: true)
        self.metadataURL = base.appendingPathComponent("garage.json")
        try? FileManager.default.createDirectory(at: carsDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: thumbsDirectory, withIntermediateDirectories: true)
        load()
    }

    var cars: [GarageCar] { [builtIn] + imported }

    var currentCar: GarageCar { car(id: currentID) ?? builtIn }

    func car(id: String) -> GarageCar? {
        cars.first { $0.id == id }
    }

    func url(for car: GarageCar) -> URL? {
        guard let fileName = car.fileName else { return nil }
        if car.isBuiltIn, let bundled = Bundle.main.url(forResource: (fileName as NSString).deletingPathExtension, withExtension: (fileName as NSString).pathExtension) {
            return bundled
        }
        let local = carsDirectory.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: local.path) ? local : nil
    }

    // MARK: Current car

    func setCurrent(_ id: String) {
        guard currentID != id else { return }
        currentID = id
        save()
    }

    // MARK: Thumbnails

    func thumbnail(for car: GarageCar) -> UIImage? {
        thumbnails[car.id]
    }

    func setThumbnail(_ data: Data, for id: String) {
        let name = "\(id).jpg"
        let url = thumbsDirectory.appendingPathComponent(name)
        try? data.write(to: url, options: .atomic)
        if let image = UIImage(data: data) {
            thumbnails[id] = image
        }
        if let index = imported.firstIndex(where: { $0.id == id }) {
            imported[index].thumbnailName = name
            save()
        }
    }

    // MARK: Import / rename / delete / flip

    func importCar(from source: URL) throws -> GarageCar {
        let ext = source.pathExtension.lowercased()
        guard ext == "glb" || ext == "gltf" else { throw GarageError.unsupportedFormat }

        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }

        let size = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        guard size <= Self.maxImportBytes else { throw GarageError.tooLarge }

        let id = "u" + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36) + Self.randomSuffix()
        let fileName = "\(id).\(ext)"
        let destination = carsDirectory.appendingPathComponent(fileName)
        do {
            try FileManager.default.copyItem(at: source, to: destination)
        } catch {
            throw GarageError.saveFailed(error.localizedDescription)
        }

        let baseName = source.deletingPathExtension().lastPathComponent
        let name = baseName.isEmpty ? String(localized: "自定义车辆") : String(baseName.prefix(40))
        let car = GarageCar(id: id, name: name, isBuiltIn: false, fileName: fileName, byteSize: size)
        imported.append(car)
        save()
        return car
    }

    func rename(_ car: GarageCar, to name: String) {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !trimmed.isEmpty, let index = imported.firstIndex(where: { $0.id == car.id }) else { return }
        imported[index].name = trimmed
        save()
    }

    func delete(_ car: GarageCar) {
        guard !car.isBuiltIn else { return }
        if let fileName = car.fileName {
            try? FileManager.default.removeItem(at: carsDirectory.appendingPathComponent(fileName))
        }
        try? FileManager.default.removeItem(at: thumbsDirectory.appendingPathComponent("\(car.id).jpg"))
        thumbnails[car.id] = nil
        imported.removeAll { $0.id == car.id }
        if currentID == car.id {
            currentID = builtIn.id
        }
        save()
    }

    func flip(_ car: GarageCar) {
        if car.isBuiltIn {
            builtInFlipped.toggle()
            save()
            return
        }
        guard let index = imported.firstIndex(where: { $0.id == car.id }) else { return }
        imported[index].flipped.toggle()
        save()
    }

    #if DEBUG
    /// Screenshot data: one imported car (no model file) next to the built-in one.
    func debugInsertSample() {
        guard imported.isEmpty else { return }
        imported.append(GarageCar(id: "udebug", name: "my-roadster", byteSize: 40_055_603, flipped: true))
    }
    #endif

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: metadataURL),
              let stored = try? JSONDecoder().decode(Stored.self, from: data) else {
            return
        }
        imported = stored.cars.filter { !$0.isBuiltIn }
        currentID = stored.current
        builtInFlipped = stored.builtInFlipped ?? false
        if !cars.contains(where: { $0.id == currentID }) {
            currentID = builtIn.id
        }
        for car in cars {
            let url = thumbsDirectory.appendingPathComponent("\(car.id).jpg")
            if let image = UIImage(contentsOfFile: url.path) {
                thumbnails[car.id] = image
            }
        }
    }

    private func save() {
        let stored = Stored(cars: imported, current: currentID, builtInFlipped: builtInFlipped)
        guard let data = try? JSONEncoder().encode(stored) else { return }
        try? data.write(to: metadataURL, options: .atomic)
    }

    private static func randomSuffix() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<4).compactMap { _ in alphabet.randomElement() })
    }

    // MARK: UTType

    static var modelTypes: [UTType] {
        var types: [UTType] = []
        if let glb = UTType(filenameExtension: "glb") { types.append(glb) }
        if let gltf = UTType(filenameExtension: "gltf") { types.append(gltf) }
        return types
    }
}
