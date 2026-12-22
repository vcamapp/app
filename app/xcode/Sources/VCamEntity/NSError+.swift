#if canImport(Darwin)
//
//  NSError+.swift
//  
//
//  Created by Tatsuya Tanaka on 2022/04/23.
//

import Foundation

public extension NSError {
    static func vcam(message: String) -> NSError {
        NSError(domain: "com.github.vcamapp.error", code: 0, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
#endif
