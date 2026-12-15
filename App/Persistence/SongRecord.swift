import Foundation
import FWordCore
import SwiftData

/// A saved song in My Library. The full composition is stored as JSON (the same single source
/// of truth used everywhere), plus a few columns for listing and searching. Stored on device,
/// available offline.
@Model
final class SongRecord {
    @Attribute(.unique) var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var genre: String
    var keyName: String
    var tempo: Int
    var bars: Int
    var sourceLabel: String
    var isCloudAI: Bool
    @Attribute(.externalStorage) var compositionData: Data

    init(composition: Composition) throws {
        id = UUID()
        title = composition.title
        createdAt = Date()
        updatedAt = Date()
        genre = composition.genre.displayName
        keyName = "\(composition.key.displayName) · \(composition.scale.displayName)"
        tempo = composition.tempo
        bars = composition.barCount
        sourceLabel = composition.source.label
        isCloudAI = composition.source.isCloudAI
        compositionData = try composition.jsonData()
    }

    func composition() throws -> Composition {
        var c = try Composition.fromJSON(compositionData)
        c.title = title
        return c
    }

    func update(from composition: Composition) throws {
        title = composition.title
        genre = composition.genre.displayName
        keyName = "\(composition.key.displayName) · \(composition.scale.displayName)"
        tempo = composition.tempo
        bars = composition.barCount
        sourceLabel = composition.source.label
        isCloudAI = composition.source.isCloudAI
        compositionData = try composition.jsonData()
        updatedAt = Date()
    }
}
