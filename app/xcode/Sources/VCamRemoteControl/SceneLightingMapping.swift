import VCamEntity

/// Converts between the public lighting and the persisted one
enum SceneLightingMapping {
    static func lighting(_ lighting: SceneLighting) throws -> VCamScene.Lighting {
        try APIParameter.requireFinite([lighting.azimuth, lighting.elevation, lighting.shadow], of: "lighting")
        return VCamScene.Lighting(
            azimuth: Float(lighting.azimuth),
            elevation: Float(lighting.elevation),
            shadow: Float(try APIParameter.fraction(lighting.shadow, of: "shadow")),
            shadowColor: try TextStyleMapping.color(lighting.shadowColor),
            rim: try lighting.rim.map { rim in
                .init(color: try TextStyleMapping.color(rim.color), intensity: try intensity(rim.intensity))
            },
            color: try lighting.color.map(TextStyleMapping.color) ?? .white,
            intensity: try lighting.intensity.map(intensity) ?? 1,
            castsShadows: lighting.castsShadows ?? false,
            showsGroundShadow: lighting.showsGroundShadow ?? false,
            floorReflection: Float(try lighting.floorReflection.map { try APIParameter.fraction($0, of: "floorReflection") } ?? 0)
        )
    }

    static func apiLighting(_ lighting: VCamScene.Lighting) -> SceneLighting {
        SceneLighting(
            azimuth: Double(lighting.azimuth),
            castsShadows: lighting.castsShadows,
            color: TextStyleMapping.hex(lighting.color),
            elevation: Double(lighting.elevation),
            floorReflection: Double(lighting.floorReflection),
            intensity: Double(lighting.intensity),
            rim: lighting.rim.map { SceneLightingRim(color: TextStyleMapping.hex($0.color), intensity: Double($0.intensity)) },
            shadow: Double(lighting.shadow),
            shadowColor: TextStyleMapping.hex(lighting.shadowColor),
            showsGroundShadow: lighting.showsGroundShadow
        )
    }

    private static func intensity(_ value: Double) throws -> Float {
        Float(try APIParameter.nonNegative(value, of: "intensity"))
    }
}
