import Foundation
import XCTest

/// Le catalogue est la seule source des textes d'interface : une clé sans traduction anglaise
/// sortirait en français dans une app réglée en anglais (ou en allemand, qui retombe sur l'anglais).
final class LocalizationTests: XCTestCase {
    private struct Catalog: Decodable {
        let sourceLanguage: String
        let strings: [String: Entry]
    }

    private struct Entry: Decodable {
        let shouldTranslate: Bool?
        let extractionState: String?
        let localizations: [String: Localization]?
    }

    private struct Localization: Decodable {
        let stringUnit: StringUnit?
        let variations: Variations?
    }

    private struct Variations: Decodable {
        let plural: [String: Localization]?
    }

    private struct StringUnit: Decodable {
        let state: String
        let value: String
    }

    private func load() throws -> Catalog {
        let url = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../Resources/Localizable.xcstrings").standardizedFileURL
        return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
    }

    /// Une localisation est complète si son texte est traduit, ou si chaque branche plurielle l'est.
    private func translated(_ l: Localization) -> Bool {
        if let unit = l.stringUnit { return unit.state == "translated" && !unit.value.isEmpty }
        guard let plural = l.variations?.plural, !plural.isEmpty else { return false }
        return plural.values.allSatisfy(translated)
    }

    func testCatalogSourceIsFrench() throws {
        XCTAssertEqual(try load().sourceLanguage, "fr")
    }

    func testEveryKeyHasEnglishTranslation() throws {
        let catalog = try load()
        XCTAssertFalse(catalog.strings.isEmpty, "catalogue vide")
        let missing = catalog.strings
            .filter { $0.value.shouldTranslate != false }
            .filter { entry in entry.value.localizations?["en"].map(translated) != true }
            .map(\.key).sorted()
        XCTAssertEqual(missing, [], "clés sans traduction en à l'état translated")
    }

    func testNoStaleKeys() throws {
        let stale = try load().strings.filter { $0.value.extractionState == "stale" }.map(\.key).sorted()
        XCTAssertEqual(stale, [], "clés qui ne sont plus dans le code")
    }
}
