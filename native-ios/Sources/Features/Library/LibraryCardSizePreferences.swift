import Combine
import Foundation

@MainActor
final class LibraryCardSizePreferences: ObservableObject {
    static let shared = LibraryCardSizePreferences()
    private static let legacyKey = "native.library.card-size.v1"
    private static let keyPrefix = "native.library.card-size.v2"

    let objectWillChange = ObservableObjectPublisher()
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func size(for kind: LibraryContentKind, in scope: LibraryScope, quantityType: String = "") -> LibraryCardSize {
        let key = Self.key(for: kind, in: scope, quantityType: quantityType)
        if let raw = defaults.string(forKey: key), let size = LibraryCardSize(rawValue: raw) {
            return size
        }
        return defaults.string(forKey: Self.legacyKey).flatMap(LibraryCardSize.init(rawValue:)) ?? .medium
    }

    func set(_ size: LibraryCardSize, for kind: LibraryContentKind, in scope: LibraryScope, quantityType: String = "") {
        let key = Self.key(for: kind, in: scope, quantityType: quantityType)
        guard defaults.string(forKey: key) != size.rawValue else { return }
        objectWillChange.send()
        defaults.set(size.rawValue, forKey: key)
    }

    private static func key(for kind: LibraryContentKind, in scope: LibraryScope, quantityType: String) -> String {
        guard kind == .errors || kind == .notes else { return "\(keyPrefix).other" }
        let module = scope.module ?? (scope.subject == "数量关系" ? quantityType : "")
        let subjectKey = Data((scope.subject ?? "").utf8).base64EncodedString()
        let moduleKey = Data(module.utf8).base64EncodedString()
        return "\(keyPrefix).\(kind.collection).\(subjectKey).\(moduleKey)"
    }
}
