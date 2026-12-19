import Foundation
import VCamDefaults
import VCamEntity

public extension UserDefaults.Key {
    typealias Key = UserDefaults.Key
    static var skipThisVersion: Key<Version> { .init("vc_skip_version", default: "0.0.0") }
    static var previousVersion: Key<String> { .init("vc_prev_version", default: "") }
    static var useHMirror: Key<Bool> { .init("vc_use_hmirror", default: false) }
    static var useAutoConvertVRM1: Key<Bool> { .init("vc_use_auto_convert_vrm1", default: true) }
    static var useVowelEstimation: Key<Bool> { .init("vc_use_vowel_estimation", default: false) }
    static var useMicVowelEstimation: Key<Bool> { .init("vc_use_mic_vowel_estimation", default: false) }
    static var useEyeTracking: Key<Bool> { .init("vc_use_eye_tracking", default: true) }
    static var mirrorTracking: Key<Bool> { .init("vc_tracking_mirror", default: true) }
    static var useEmotion: Key<Bool> { .init("vc_use_emotion", default: false) }
    static var cameraFps: Key<Int> { .init("vc_camera_fps", default: 24) }
    static var captureDeviceId: Key<String?> { .init("vc_capture_device_id", default: nil) }
    static var captureDeviceName: Key<String?> { .init("vc_capture_device_name", default: nil) }
    static var audioDeviceUid: Key<String?> { .init("vc_audio_device_uid", default: nil) }
    static var alwaysOnTopEnabled: Key<Bool> { .init("vc_alwaysontop_enabled", default: false) }
    static var trackingMethodFace: Key<TrackingMethod.Face> { .init("vc_tracking_method_face", default: .default) }
    static var blinkSource: Key<BlinkSource> { .init("vc_blink_source", default: .both) }
#if FEATURE_3
    static var trackingMethodHand: Key<TrackingMethod.Hand> { .init("vc_tracking_method_hand", default: .default) }
    static var trackingMethodFinger: Key<TrackingMethod.Finger> { .init("vc_tracking_method_finger", default: .default) }
#endif
    static var eyeTrackingOffsetY: Key<Double> { .init("vc_eye_tracking_offset_y", default: -0.2) }
    static var eyeTrackingIntensityX: Key<Double> { .init("vc_eye_tracking_intensity_x", default: 6) }
    static var eyeTrackingIntensityY: Key<Double> { .init("vc_eye_tracking_intensity_y", default: 3) }
    static var fingerTrackingOpenIntensity: Key<Double> { .init("vc_ftracking_open_intensity", default: 1) }
    static var fingerTrackingCloseIntensity: Key<Double> { .init("vc_ftracking_close_intensity", default: 1) }
    static var screenshotWaitTime: Key<Double> { .init("vc_screenshot_wait", default: 0) }
    static var screenshotDestination: Key<Data> { .init("vc_screenshot_dest", default: .init()) }
    static var recordingVideoFormat: Key<String> { .init("vc_rec_videoformat", default: "mp4") }
    static var recordMicSound: Key<Bool> { .init("vc_rec_micsound", default: true) }
    static var recordSystemSound: Key<Bool> { .init("vc_rec_systemsound", default: false) }
    static var recordMicSyncOffset: Key<Int> { .init("vc_rec_mic_sync_offset", default: -160) }
    static var integrationVCamMocap: Key<Bool> { .init("vc_intg_vcammocap", default: false) }
    static var integrationFacialMocapIp: Key<String> { .init("vc_intg_facialmocap_ip", default: "192.168.0.1") }
    static var integrationMocopi: Key<Bool> { .init("vc_intg_mocopi", default: false) }
    static var integrationVMCProtocol: Key<Bool> { .init("vc_intg_vmc", default: false) }
    static var integrationVMCProtocolPort: Key<Int> { .init("vc_intg_vmc_port", default: 39539) }
    static var integrationVMCProtocolExpressions: Key<Bool> { .init("vc_intg_vmc_expressions", default: true) }
    static var integrationExternalControl: Key<Bool> { .init("vc_intg_external_control", default: false) }
    static var integrationExternalControlPort: Key<Int> { .init("vc_intg_external_control_port", default: 34965) }
    static var integrationExternalControlFrameCapture: Key<Bool> { .init("vc_intg_external_control_frame_capture", default: false) }
    static var integrationExternalControlNetworkAccess: Key<Bool> { .init("vc_intg_external_control_network", default: false) }
    static var integrationExternalControlRequiresToken: Key<Bool> { .init("vc_intg_external_control_requires_token", default: true) }
    static var integrationExternalControlToken: Key<String> { .init("vc_intg_external_control_token", default: "") }
    static var mocapNetworkInterpolation: Key<Double> { .init("vc_mocap_network_interpolation", default: 1.0) }

    static var useAddToMacOSMenuBar: Key<Bool> { .init("vc_use_add_to_macos_menubar", default: true) }
    static var useTranslucentWindow: Key<Bool> { .init("vc_use_translucent_window", default: true) }

    static var renderingQuality: Key<Int> { .init("vc_rendering_quality", default: 5) }
    static var useURP: Key<Bool> { .init("vc_use_urp", default: false) }
    static var lipSyncType: Key<Int> { .init("vc_lipsync_type", default: 1) }
    static var vSyncCount: Key<Int> { .init("vc_vsync_count", default: 0) }
    static var lipSyncMicIntensity: Key<Double> { .init("vc_lipsync_mic_intensity", default: 1.0) }
    static var fps: Key<Double> { .init("vc_fps", default: 60.0) }
    static var subtitle: Key<String> { .init("vc_message", default: "") } // The stored key predates the rename
    static var backgroundColor: Key<String> { .init("vc_bg_color", default: "C6E7FFFF") }
    static var screenResolutionWidth: Key<Int> { .init("vc_screenresolution_width", default: 1920) }
    static var screenResolutionHeight: Key<Int> { .init("vc_screenresolution_height", default: 1080) }
    static var trackingSmoothing: Key<Double> { .init("vc_tracking_smoothing", default: 0.0) }
    static var trackingTraceOnLaunch: Key<Bool> { .init("vc_tracking_trace_on_launch", default: false) }
#if FEATURE_3
    static var displayParameterId: Key<String?> { .init("vc_display_parameter_id", default: nil) }
    static var usePostEffect: Key<Bool> { .init("vc_use_posteffect", default: false) }
    static var useCombineMesh: Key<Bool> { .init("vc_use_combine_mesh", default: true) }
    static var shoulderRotationWeight: Key<Double> { .init("vc_shoulder_rotation_weight", default: 1.0) }
    static var swivelOffset: Key<Double> { .init("vc_swivel_offset", default: 0.0) }
    static var bodyFollowWeight: Key<Double> { .init("vc_body_follow_weight", default: 1.0) }
#endif
}
