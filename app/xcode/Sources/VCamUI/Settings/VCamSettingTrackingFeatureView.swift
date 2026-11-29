import SwiftUI

public enum VCamSettingTrackingFeatureView {
    @MainActor public static var makeFace: () -> AnyView = { AnyView(EmptyView()) }
    @MainActor public static var makeHand: () -> AnyView = { AnyView(EmptyView()) }
    @MainActor public static var makeEyes: () -> AnyView = { AnyView(EmptyView()) }
    @MainActor public static var makeAll: () -> AnyView = { AnyView(EmptyView()) }
    /// Whether a motion option from `makeAll` replaces the tracking smoothing, which hides its slider
    @MainActor public static var replacesTrackingSmoothing: () -> Bool = { false }
}
