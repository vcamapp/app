import VCamEntity

/// Converts between the public lighting and the persisted one
enum SceneLightingMapping {
    static func lighting(_ lighting: SceneLighting) throws -> VCamScene.Lighting {
        for value in [lighting.azimuth, lighting.elevation, lighting.shadow] where !value.isInAPIRange {
            throw TextStyleMapping.invalidParameter("lighting", "expected numbers \(Double.apiRangeExpectation)")
        }
        guard (0...1).contains(lighting.shadow) else {
            throw TextStyleMapping.invalidParameter("shadow", "expected a number from 0 to 1")
        }
        return VCamScene.Lighting(
            azimuth: Float(lighting.azimuth),
            elevation: Float(lighting.elevation),
            shadow: Float(lighting.shadow),
            shadowColor: try TextStyleMapping.color(lighting.shadowColor),
            rim: try lighting.rim.map { rim in
                .init(color: try TextStyleMapping.color(rim.color), intensity: try intensity(rim.intensity))
            },
            color: try lighting.color.map(TextStyleMapping.color) ?? .white,
            intensity: try lighting.intensity.map(intensity) ?? 1,
            castsShadows: lighting.castsShadows ?? false,
            showsGroundShadow: lighting.showsGroundShadow ?? false
        )
    }

    static func apiLighting(_ lighting: VCamScene.Lighting) -> SceneLighting {
        SceneLighting(
            azimuth: Double(lighting.azimuth),
            castsShadows: lighting.castsShadows,
            color: TextStyleMapping.hex(lighting.color),
            elevation: Double(lighting.elevation),
            intensity: Double(lighting.intensity),
            rim: lighting.rim.map { SceneLightingRim(color: TextStyleMapping.hex($0.color), intensity: Double($0.intensity)) },
            shadow: Double(lighting.shadow),
            shadowColor: TextStyleMapping.hex(lighting.shadowColor),
            showsGroundShadow: lighting.showsGroundShadow
        )
    }

    private static func intensity(_ value: Double) throws -> Float {
        guard value.isInAPIRange, value >= 0 else {
            throw TextStyleMapping.invalidParameter("intensity", "expected a non-negative number")
        }
        return Float(value)
    }
}
