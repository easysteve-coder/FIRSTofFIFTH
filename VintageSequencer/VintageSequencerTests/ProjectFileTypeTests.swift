import Foundation
import Testing
import UniformTypeIdentifiers
@testable import VintageSequencer

/// Projektdateien heißen `.fof` (v1.20.20): eigener, in der App angemeldeter Typ.
struct ProjectFileTypeTests {
    @Test func projectTypeIsDeclaredWithFofExtension() {
        #expect(UTType.fofProject.identifier == "com.firstoffifth.project")
        #expect(UTType.fofProject.preferredFilenameExtension == "fof")
        #expect(UTType(filenameExtension: "fof") == .fofProject, "Endung im Bundle angemeldet")
        #expect(UTType.fofProject.conforms(to: .data))
    }

    @Test func bundleDeclaresDocumentType() throws {
        let info = try #require(Bundle.main.infoDictionary)
        let docs = try #require(info["CFBundleDocumentTypes"] as? [[String: Any]])
        #expect(docs.contains { ($0["LSItemContentTypes"] as? [String])?.contains("com.firstoffifth.project") == true })
    }

    @Test func defaultNameUsesFof() {
        #expect(Str("en").defaultPreset.hasSuffix(".fof"))
    }
}
