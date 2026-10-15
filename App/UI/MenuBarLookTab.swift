import SwiftUI
import AppKit

/// Aba "Barra de menus": estilo (cor, gradiente, vidro, adaptativo) e formato da barra do macOS.
/// Cada mudança vale na hora (MenuBarLookController).
struct MenuBarLookTab: View {
    @State private var look = MenuBarLookController.shared.look

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(String(localized: "barLook.title"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(String(localized: "barLook.subtitle"))
                        .font(.system(size: 12))
                        .foregroundStyle(MMColor.label2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                MMGroup(header: String(localized: "barLook.shapeHeader")) {
                    MMRow {
                        Picker("", selection: $look.shape) {
                            Text(String(localized: "barLook.shape.none")).tag(MenuBarLook.Shape.none)
                            Text(String(localized: "barLook.shape.full")).tag(MenuBarLook.Shape.full)
                            Text(String(localized: "barLook.shape.split")).tag(MenuBarLook.Shape.split)
                            Text(String(localized: "barLook.shape.notch")).tag(MenuBarLook.Shape.notch)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                    }
                }

                MMGroup(header: String(localized: "barLook.styleHeader")) {
                    MMRow {
                        Text(String(localized: "barLook.style"))
                            .font(.system(size: 13))
                        Spacer(minLength: 0)
                        Picker("", selection: $look.style) {
                            Text(String(localized: "barLook.style.none")).tag(MenuBarLook.Style.none)
                            Text(String(localized: "barLook.style.solid")).tag(MenuBarLook.Style.solid)
                            Text(String(localized: "barLook.style.gradient")).tag(MenuBarLook.Style.gradient)
                            Text(String(localized: "barLook.style.glass")).tag(MenuBarLook.Style.glass)
                            Text(String(localized: "barLook.style.adaptive")).tag(MenuBarLook.Style.adaptive)
                        }
                        .labelsHidden()
                        .frame(width: 200)
                    }
                    if look.style == .solid || look.style == .gradient {
                        MMRow {
                            Text(String(localized: look.style == .gradient ? "barLook.colors" : "barLook.color"))
                                .font(.system(size: 13))
                            Spacer(minLength: 0)
                            ColorPicker("", selection: colorBinding(\.color1), supportsOpacity: false)
                                .labelsHidden()
                            if look.style == .gradient {
                                ColorPicker("", selection: colorBinding(\.color2), supportsOpacity: false)
                                    .labelsHidden()
                            }
                        }
                    }
                    if look.style != .none {
                        MMRow {
                            Text(String(localized: "barLook.intensity"))
                                .font(.system(size: 13))
                            Spacer(minLength: 0)
                            Slider(value: $look.opacity, in: 0.1...1)
                                .frame(width: 200)
                            Text("\(Int((look.opacity * 100).rounded()))%")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(MMColor.label2)
                                .frame(width: 40, alignment: .trailing)
                        }
                    }
                    if look.style == .adaptive {
                        MMRow {
                            Text(String(localized: "barLook.adaptiveHint"))
                                .font(.system(size: 11))
                                .foregroundStyle(MMColor.label3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                MMGroup(header: String(localized: "barLook.detailsHeader")) {
                    MMRow {
                        Text(String(localized: "barLook.shadow")).font(.system(size: 13))
                        Spacer(minLength: 0)
                        MMSwitch($look.shadow, scale: 0.78)
                    }
                    MMRow {
                        Text(String(localized: "barLook.border")).font(.system(size: 13))
                        Spacer(minLength: 0)
                        MMSwitch($look.border, scale: 0.78)
                    }
                }

                Text(String(localized: "barLook.conflictHint"))
                    .font(.system(size: 11))
                    .foregroundStyle(MMColor.label3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: look) { MenuBarLookController.shared.apply($0) }
    }

    private func colorBinding(_ keyPath: WritableKeyPath<MenuBarLook, MenuBarLook.RGBA>) -> Binding<Color> {
        Binding(
            get: { Color(nsColor: look[keyPath: keyPath].nsColor) },
            set: { look[keyPath: keyPath] = MenuBarLook.RGBA(NSColor($0)) }
        )
    }
}
