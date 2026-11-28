import SwiftUI

public enum VCamSettingTrackingFeatureView {
    @MainActor public static var makeFace: () -> AnyView = { AnyView(EmptyView()) }
    @MainActor public static var makeHand: () -> AnyView = { AnyView(EmptyView()) }
    @MainActor public static var makeEyes: () -> AnyView = { AnyView(EmptyView()) }
    @MainActor public static var makeAll: () -> AnyView = { AnyView(EmptyView()) }
    /// A section for the posture of the body, such as standing or seated
    @MainActor public static var makePosture: () -> AnyView = { AnyView(EmptyView()) }
    /// Changes when rows of `makePosture` appear or disappear, so the form animates them
    @MainActor public static var postureRowsIdentity: () -> AnyHashable = { AnyHashable(0) }
    /// Whether a motion option from `makeAll` replaces the tracking smoothing, which hides its slider
    @MainActor public static var replacesTrackingSmoothing: () -> Bool = { false }
}
