import SwiftUI
import VRoidSDK

/// Displays a model's conditions of use with the exact labels, values, and
/// order required by the official guideline:
/// https://developer.vroid.com/guidelines/conditions_of_use.html
public struct VRoidHubUsageConditionsView: View {
    let conditions: VRoidUsageConditions?

    public init(conditions: VRoidUsageConditions?) {
        self.conditions = conditions
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(.usageConditions)
                .font(.headline)

            if let conditions {
                VStack(spacing: 0) {
                    ForEach(Array(conditions.guidelineRows.enumerated()), id: \.element.condition) { index, row in
                        if index > 0 {
                            Divider()
                                .padding(.leading, 12)
                        }
                        HStack(spacing: 12) {
                            Text(label(row.condition))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            text(row.value)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .accessibilityElement(children: .combine)
                    }
                }
                .font(.callout)
                .background(.fill.quaternary, in: .rect(cornerRadius: 12))
            } else {
                // Never present unknown conditions as permission
                Text(.usageConditionsUnavailable)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func label(_ condition: VRoidUsageConditions.GuidelineCondition) -> LocalizedStringResource {
        switch condition {
        case .useAsAvatar: .conditionUseAsAvatar
        case .violentExpressions: .conditionViolentExpressions
        case .sexualExpressions: .conditionSexualExpressions
        case .politicalOrReligiousUse: .conditionPoliticalReligiousUse
        case .antisocialOrHateUse: .conditionAntisocialHateUse
        case .corporateCommercialUse: .conditionCorporateCommercialUse
        case .personalCommercialUse: .conditionPersonalCommercialUse
        case .redistribution: .conditionRedistribution
        case .modification: .conditionModification
        case .modifiedRedistribution: .conditionModifiedRedistribution
        case .credit: .conditionCredit
        }
    }

    private func text(_ value: VRoidUsageConditions.GuidelineValue) -> Text {
        switch value {
        case .allowed: Text(.permissionAllowed)
        case .disallowed: Text(.permissionDisallowed)
        case .nonprofitOnly: Text(.personalCommercialNonprofit)
        case .required: Text(.creditRequired)
        case .unnecessary: Text(.creditUnnecessary)
        case .unspecified: Text(.permissionUnspecified)
        case .unknown(let raw): Text(verbatim: raw)
        }
    }
}
