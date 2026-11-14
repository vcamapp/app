import Foundation
import VCamControl

/// The pose editing methods of the public API
@MainActor
struct PoseAPIHandler {
    private static let defaultName = "Pose"
    private static let defaultDuration: Double = 2

    /// Whether the editor is open enough to serve a request is the editor's own call,
    /// so every method goes through here.
    private func withEditor<T>(_ body: (any PoseEditing) async throws -> T) async throws -> T {
        guard let editor = PoseControl.provider else {
            throw VCamError.unsupportedOperation(data: .errorCode("unsupported_operation"))
        }
        do {
            return try await body(editor)
        } catch let error as PoseControlError {
            throw Self.apiError(error)
        }
    }

    private static func apiError(_ error: PoseControlError) -> any Error {
        switch error {
        case .editorNotOpen:
            VCamError.poseEditorNotOpen(data: .errorCode("pose_editor_not_open"))
        case .boneNotFound:
            VCamError.boneNotFound(data: .errorCode("bone_not_found"))
        case .boneNotMovable:
            VCamError.boneNotMovable(data: .errorCode("bone_not_movable"))
        case .expressionNotFound:
            VCamError.expressionNotFound(data: .errorCode("expression_not_found"))
        case .avatarUnavailable:
            VCamError.notReady(data: .errorCode("not_ready"))
        }
    }

    func open() async throws -> PoseOpenResult {
        try await withEditor { editor in
            let rig = try await editor.open()
            return PoseOpenResult(bones: rig.bones, expressions: rig.expressions, movableBones: rig.movableBones)
        }
    }

    func close() {
        PoseControl.provider?.close()
    }

    // MARK: - Bones

    func currentPose() async throws -> [JointPose] {
        try await withEditor { editor in
            try editor.currentPose().map(Self.jointPose)
        }
    }

    func move(joints: [JointTarget], plantFeet: Bool?) async throws -> [JointPose] {
        let targets = try joints.map { joint in
            PoseControl.JointTarget(bone: joint.name, position: try Self.vector(joint.position, of: "position"))
        }
        return try await withEditor { editor in
            try editor.movePose(targets, plantsFeet: plantFeet ?? true).map(Self.jointPose)
        }
    }

    func setPose(joints: [JointPose]) async throws {
        let pose = try joints.map { joint in
            PoseControl.JointPose(bone: joint.name,
                                  rotation: try Self.vector(joint.rotation, of: "rotation"),
                                  position: try joint.position.map { try Self.vector($0, of: "position") })
        }
        try await withEditor { try $0.setPose(pose) }
    }

    func resetPose(bones: [String]?) async throws {
        try await withEditor { try $0.resetPose(bones: bones) }
    }

    private static func jointPose(_ joint: PoseControl.JointPose) -> JointPose {
        JointPose(effector: joint.effector.map(components),
                  name: joint.bone,
                  position: joint.position.map(components),
                  rotation: components(joint.rotation))
    }

    private static func components(_ vector: SIMD3<Float>) -> [Double] {
        [Double(vector.x), Double(vector.y), Double(vector.z)]
    }

    /// JSON-RPC reports a wrong shape as invalid params rather than as an application error.
    private static func vector(_ values: [Double], of name: String) throws -> SIMD3<Float> {
        guard values.count == 3, values.allSatisfy(\.isFinite) else {
            throw JSONRPCErrorObject(code: -32602, message: "Invalid parameter \"\(name)\": expected 3 numbers")
        }
        return SIMD3(Float(values[0]), Float(values[1]), Float(values[2]))
    }

    // MARK: - Expressions

    func currentExpressions() async throws -> [ExpressionWeight] {
        try await withEditor { editor in
            try editor.currentExpressions().map { ExpressionWeight(name: $0.name, weight: Double($0.weight)) }
        }
    }

    func setExpressions(_ expressions: [ExpressionWeight]) async throws {
        let weights = try expressions.map { expression in
            PoseControl.ExpressionWeight(name: expression.name,
                                         weight: try Self.unitWeight(expression.weight, of: "weight"))
        }
        try await withEditor { try $0.setExpressions(weights) }
    }

    func resetExpressions(names: [String]?) async throws {
        try await withEditor { try $0.resetExpressions(names: names) }
    }

    private static func unitWeight(_ value: Double, of name: String) throws -> Float {
        guard value.isFinite, (0...1).contains(value) else {
            throw JSONRPCErrorObject(code: -32602, message: "Invalid parameter \"\(name)\": expected a number from 0 to 1")
        }
        return Float(value)
    }

    // MARK: - Output

    func applyToAvatar() async throws {
        try await withEditor { try await $0.applyToAvatar() }
    }

    func export(name: String?, duration: Double?) async throws -> PoseExportResult {
        try await withEditor { editor in
            let data = try editor.exportAnimation(name: name ?? Self.defaultName,
                                                  duration: Float(duration ?? Self.defaultDuration))
            return PoseExportResult(vrma: data.base64EncodedString())
        }
    }

    func saveAsMotion(name: String, duration: Double?, loop: Bool?) async throws -> PoseSaveAsMotionResult {
        try await withEditor { editor in
            do {
                return PoseSaveAsMotionResult(motionId: try await editor.addToMotions(
                    name: name,
                    duration: Float(duration ?? Self.defaultDuration),
                    isLoop: loop ?? false
                ))
            } catch let error as PoseControlError {
                throw error
            } catch {
                throw VCamError.importFailed(data: .errorCode("import_failed"))
            }
        }
    }
}
