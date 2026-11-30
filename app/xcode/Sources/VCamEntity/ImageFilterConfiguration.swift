//
//  ImageFilterConfiguration.swift
//  
//
//  Created by Tatsuya Tanaka on 2022/06/17.
//

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

public struct ImageFilterConfiguration: Codable, Sendable {
    public init(filters: [ImageFilterConfiguration.Filter]) {
        filterItems = SetupArray(filters)
    }

    /// A filter of a kind a newer version added is skipped and written back in its place, so the image still shows
    private var filterItems: SetupArray<Filter>

    public var filters: [Filter] {
        get { filterItems.elements }
        set { filterItems.elements = newValue }
    }

    private enum CodingKeys: String, CodingKey {
        case filterItems = "filters"
    }

    public struct Filter: Codable, Identifiable, Hashable, Equatable, Sendable {
        public init(id: UUID = UUID(), type: FilterType) {
            self.id = id
            self.type = type
        }

        public var id = UUID()
        public var type: FilterType
    }

    public enum FilterType: Codable, CaseIterable, Hashable, Equatable, Sendable {
        case chromaKey(ChromaKey)
        case blur(Blur)

        public static var allCases: [FilterType] {
            [
                .chromaKey(.init()),
                .blur(.init()),
            ]
        }

        public struct ChromaKey: Codable, Hashable, Sendable {
            public var color: VCamColor = .green
            public var threshold: Float = 0.25
        }

        public struct Blur: Codable, Hashable, Sendable {
            public var radius: Float = 10
        }
    }
}
