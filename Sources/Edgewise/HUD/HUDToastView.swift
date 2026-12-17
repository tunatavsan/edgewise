import EdgewiseCore
import SwiftUI

/// A brief confirmation on the island: a glyph and a word ("Muted"). One that could not be done shows the word dimmed
/// and the reason in amber under it.
struct ToastView: View {
    let frame: ToastFrame

    var body: some View {
        let toast = frame.toast
        HStack(spacing: HUDMetrics.toastGap) {
            Image(systemName: toast.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(frame.caution ? HUDColor.caution : .white)
                .frame(width: HUDMetrics.toastGlyph, height: HUDMetrics.toastGlyph)
            VStack(alignment: .leading, spacing: 1) {
                Text(toast.title).hud(.toast).opacity(toast.failure == nil ? 1 : 0.55)
                if let failure = toast.failure { Text(failure).hud(.detail).foregroundStyle(HUDColor.caution) }
            }
            .lineLimit(1)
            .truncationMode(.tail)
        }
        .padding(.leading, HUDMetrics.toastLeading)
        .padding(.trailing, HUDMetrics.toastTrailing)
        .frame(width: frame.size.width, height: frame.size.height, alignment: .leading)
        .foregroundStyle(.white)
    }
}

extension ToastFrame {
    /// The island's size for `toast`: its words' width, one line or two.
    static func size(of toast: ActionToast) -> CGSize {
        let text = max(HUDType.toast.width(toast.title), toast.failure.map { HUDType.detail.width($0) } ?? 0)
        let width =
            HUDMetrics.toastLeading + HUDMetrics.toastGlyph + HUDMetrics.toastGap + text + HUDMetrics.toastTrailing
        return CGSize(
            width: min(max(width.rounded(.up), HUDMetrics.toastMinWidth), HUDMetrics.toastMaxWidth),
            height: toast.failure == nil ? HUDMetrics.toastHeight : HUDMetrics.toastDetailHeight)
    }
}
