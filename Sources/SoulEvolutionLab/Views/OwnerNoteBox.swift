import SoulLabKit
import SwiftUI

/// Where the owner («sếp») writes an order or an adjustment in his own words before a step: adjusting the plan,
/// approving it, commanding the code. The text is saved per ticket, goes to the model as «Sếp dặn thêm» and stays in the history.
struct OwnerNoteBox: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    let placeholder: String
    @Binding var text: String
    var height: CGFloat = 70

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "text.bubble").font(.system(size: 11)).foregroundColor(LiquidPalette.accentBlue)
                Text(title).font(.system(size: 10.5, weight: .semibold)).tracking(0.8).foregroundColor(LiquidPalette.textMuted(scheme))
                Spacer()
                if !text.isEmpty {
                    Button("Xoá") { text = "" }.buttonStyle(.plain)
                        .font(.system(size: 11)).foregroundColor(LiquidPalette.textMuted(scheme)).pointerCursor()
                }
            }
            TextEditor(text: $text)
                .font(.system(size: 12.5))
                .frame(height: height)
                .scrollContentBackground(.hidden)
                .padding(7)
                .liquidGlassCard(cornerRadius: 10)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(placeholder)
                            .font(.system(size: 12.5)).foregroundColor(LiquidPalette.textMuted(scheme))
                            // Same origin as the caret: the card's 7 pt padding plus the editor's 5 pt line-fragment inset.
                            .padding(.leading, 12).padding(.top, 8).padding(.trailing, 12)
                            .allowsHitTesting(false)
                    }
                }
        }
        .editable("ownerNote", "Ô sếp dặn")
    }
}
