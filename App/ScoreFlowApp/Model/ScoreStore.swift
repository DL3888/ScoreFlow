import Foundation
import SwiftData
import ScoreFlow

/// Files on disk + parsed-score cache. Parsing is fast (milliseconds), but caching means opening
/// a score from the library never re-reads XML twice in a session.
@MainActor
enum ScoreStore {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Scores", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static var cache: [String: Score] = [:]

    static func score(for item: ScoreItem) throws -> Score {
        if let s = cache[item.fileName] { return s }
        let s = try MusicXMLParser.parse(url: directory.appendingPathComponent(item.fileName))
        cache[item.fileName] = s
        return s
    }

    /// Copy a MusicXML file into the library. Throws a readable error if it is not valid MusicXML.
    @discardableResult
    static func importFile(at url: URL, into context: ModelContext, tags: [String] = [], isDemo: Bool = false) throws -> ScoreItem {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let score = try MusicXMLParser.parse(data: data)          // validate before copying
        let name = UUID().uuidString + ".musicxml"
        try data.write(to: directory.appendingPathComponent(name))
        cache[name] = score
        let item = ScoreItem(title: score.title, composer: score.composer, tags: tags, fileName: name,
                             measureCount: score.measures.count, isDemo: isDemo)
        context.insert(item)
        try context.save()
        return item
    }

    /// First launch: put the bundled demo scores in the library.
    static func seedDemosIfNeeded(context: ModelContext) {
        let key = "ScoreFlow.seededDemos.v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        for (name, tags) in [(BundledScores.odeToJoy, ["Demo", "Beethoven"]), (BundledScores.scale, ["Demo", "Exercise"])] {
            if let url = BundledScores.url(name) {
                _ = try? importFile(at: url, into: context, tags: tags, isDemo: true)
            }
        }
        UserDefaults.standard.set(true, forKey: key)
    }

    static func delete(_ item: ScoreItem, context: ModelContext) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(item.fileName))
        cache[item.fileName] = nil
        context.delete(item)
        try? context.save()
    }
}
