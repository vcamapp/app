//
//  VCamSceneMetadata.swift
//  
//
//  Created by Tatsuya Tanaka on 2022/05/08.
//

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

public struct VCamSceneMetadata: Codable {
    public init(version: Int = Self.currentVersion, sceneIds: [Int32] = []) {
        self.version = version
        self.sceneIds = sceneIds
    }

    /// Raised only for a change that skipping the unknown parts would misread
    public static let currentVersion = 1
    public var version = Self.currentVersion
    public var sceneIds: [Int32] = []
    /// A newer version wrote the list in a form this one would misread if it wrote it, so the order is shown as far as
    /// it can be read and never written (``SetupFileHeader``)
    public private(set) var isWrittenByNewerVersion = false
    /// Items a newer version added, written back as they were
    private var extras: [String: SetupJSON] = [:]

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case version, sceneIds
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        sceneIds = try container.decode([Int32].self, forKey: .sceneIds)
        isWrittenByNewerVersion = try SetupFileHeader(from: decoder).error(currentVersion: Self.currentVersion) != nil
        extras = try SetupExtras.decode(from: decoder, known: CodingKeys.allCases.map(\.stringValue), checksRequirements: false, isFile: true)
    }

    public func encode(to encoder: any Encoder) throws {
        try SetupExtras.encode(extras, to: encoder)
        try SetupGenerator.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(sceneIds, forKey: .sceneIds)
    }
}
