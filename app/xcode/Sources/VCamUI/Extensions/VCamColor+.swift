//
//  VCamColor+.swift
//  
//
//  Created by Tatsuya Tanaka on 2022/06/14.
//

import AppKit
import SwiftUI
import VCamData
import VCamEntity

public extension VCamColor {
    var nsColor: NSColor {
        .init(red: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }

    var color: Color {
        .init(nsColor)
    }

    /// The color panel also returns gray, CMYK and system colors, whose RGB components NSColor throws an exception for
    /// unless they are converted first
    init(color: Color) {
        let components = DisplayParameter.Color(from: color)
        self.init(red: components.r, green: components.g, blue: components.b, alpha: components.a)
    }
}

public extension Binding where Value == VCamColor {
    @MainActor
    var color: Binding<Color> {
        map(get: \.color, set: VCamColor.init(color:))
    }
}
