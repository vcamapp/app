//
//  LipSyncType.swift
//  
//
//  Created by Tatsuya Tanaka on 2022/07/30.
//

import FoundationCompat

public enum LipSyncType: Identifiable, CaseIterable, Hashable, Sendable {
    case mic
    case faceTracking

    public var id: Self { self }
}
