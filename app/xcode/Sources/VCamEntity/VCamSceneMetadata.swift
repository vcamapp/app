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

    /// Raised for a change that an older version would misread, or lose by writing the list in its own form
    public static let currentVersion = 1
    public var version = Self.currentVersion
    public var sceneIds: [Int32] = []

    /// A list a newer version wrote is shown but never written
    public var isWrittenByNewerVersion: Bool {
        version > Self.currentVersion
    }

    private enum CodingKeys: String, CodingKey {
        case version, sceneIds
    }

    public func encode(to encoder: any Encoder) throws {
        try SetupGenerator.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(sceneIds, forKey: .sceneIds)
    }
}
