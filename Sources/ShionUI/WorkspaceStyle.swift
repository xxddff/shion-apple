import SwiftUI
import ShionKit
import ShionProtocol

struct WorkspacePalette {
    let appearance: ColorScheme
    init(_ appearance: ColorScheme) { self.appearance = appearance }
    private func tone(_ light: Int, _ dark: Int) -> Color {
        let c = appearance == .dark ? dark : light
        return Color(red: Double((c >> 16) & 255) / 255, green: Double((c >> 8) & 255) / 255, blue: Double(c & 255) / 255)
    }
    var ink: Color { tone(0x6251ae, 0xc1b6ff) }
    var accent: Color { tone(0x6853bb, 0xa595ef) }
    var paper: Color { tone(0xffffff, 0x212127) }
    var sidebar: Color { tone(0xf4f3f8, 0x28272f) }
    var field: Color { tone(0xffffff, 0x303039) }
    var bubble: Color { tone(0xefeff4, 0x35353f) }
    var mist: Color { tone(0xeae6fa, 0x42395c) }
    var tint: Color { tone(0xf4f1fc, 0x332f46) }
    var rule: Color { tone(0xe7e6ed, 0x3e3d48) }
    var sheet: Color { tone(0xfcfbf7, 0x2e2c2b) }
    var desk: Color { tone(0xececf3, 0x1b1b20) }
    var marker: Color { tone(0xf8eab9, 0x5d4c2b) }
    var buttonText: Color { tone(0xffffff, 0x241e36) }
}

struct ShionMark: View {
    var size: CGFloat = 23
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let ink = WorkspacePalette(scheme).accent
        Canvas { context, bounds in
            context.translateBy(x: bounds.width / 2, y: bounds.height / 2)
            context.scaleBy(x: bounds.width / 42, y: bounds.height / 42)
            var petal = Path()
            petal.move(to: .zero)
            petal.addCurve(to: CGPoint(x: 0, y: -20), control1: CGPoint(x: -8, y: -2), control2: CGPoint(x: -9, y: -13))
            petal.addCurve(to: .zero, control1: CGPoint(x: 8, y: -14), control2: CGPoint(x: 7, y: -6))
            for _ in 0..<7 {
                context.fill(petal, with: .linearGradient(Gradient(colors: [ink, Color(red: 0.68, green: 0.60, blue: 1)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: -20)))
                context.rotate(by: .degrees(360 / 7))
            }
            context.fill(Path(ellipseIn: CGRect(x: -3.6, y: -3.6, width: 7.2, height: 7.2)), with: .color(Color(red: 1, green: 0.84, blue: 0.5)))
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct WorkspaceButtonStyle: ButtonStyle {
    var selected = false
    var inset: CGFloat = 6
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        StyledLabel(configuration: configuration, selected: selected, inset: inset, p: WorkspacePalette(scheme))
    }

    private struct StyledLabel: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        let inset: CGFloat
        let p: WorkspacePalette
        @State private var hovered = false
        var body: some View {
            configuration.label
                .padding(inset)
                #if os(iOS)
                .frame(minWidth: 40, minHeight: 40)
                #endif
                .contentShape(Rectangle())
                .background(selected ? p.mist : Color.primary.opacity(configuration.isPressed ? 0.10 : hovered ? 0.055 : 0),
                            in: RoundedRectangle(cornerRadius: 9))
                .onHover { hovered = $0 }
        }
    }
}

struct DeskIcon: View {
    let title: String
    let icon: String
    let action: () -> Void
    init(_ title: String, _ symbol: String, action: @escaping () -> Void) {
        self.title = title; icon = symbol; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium)).frame(width: 19, height: 19)
        }.buttonStyle(WorkspaceButtonStyle()).accessibilityLabel(title).help(title)
    }
}

extension View {
    @ViewBuilder func deskMenu() -> some View {
        #if os(macOS)
        self.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        #else
        self.buttonStyle(.plain)
        #endif
    }
}
