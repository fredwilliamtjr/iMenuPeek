// MenuBarLook.swift — aparência da barra de menus do macOS (estilo e formato), no espírito do Thaw.
//
// Implementação própria do iMenuPeek (o Thaw é GPL-3.0; nada foi copiado dele). Técnica: uma janela
// transparente do tamanho da barra em cada tela, logo ATRÁS dos itens da barra (nível da janela de
// status − 1), que ignora o mouse e aparece em todos os Spaces. O desfoque da própria barra mistura o
// desenho e os itens continuam nítidos.

import AppKit
import ApplicationServices
import Combine
import MenuMateCore

// MARK: - Configuração

struct MenuBarLook: Codable, Equatable {
    enum Style: String, Codable, CaseIterable { case none, solid, gradient, glass, adaptive }
    enum Shape: String, Codable, CaseIterable { case none, full, split, notch }

    struct RGBA: Codable, Equatable {
        var r: Double, g: Double, b: Double, a: Double = 1
        var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
        init(r: Double, g: Double, b: Double, a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
        init(_ color: NSColor) {
            let c = color.usingColorSpace(.sRGB) ?? .black
            r = c.redComponent; g = c.greenComponent; b = c.blueComponent; a = c.alphaComponent
        }
    }

    var style: Style = .none
    var shape: Shape = .none
    var color1 = RGBA(r: 0.20, g: 0.42, b: 0.95)
    var color2 = RGBA(r: 0.78, g: 0.32, b: 0.72)
    /// Intensidade do desenho (0,1…1).
    var opacity: Double = 0.55
    var shadow = false
    var border = false

    /// Com estilo "Nenhum" e formato "Nenhum" não há nada a desenhar.
    var isVisible: Bool { style != .none || shape != .none }

    private static let key = "menuBarLook"

    static func load() -> MenuBarLook {
        guard let data = UserDefaults.standard.data(forKey: key),
              let look = try? JSONDecoder().decode(MenuBarLook.self, from: data) else { return MenuBarLook() }
        return look
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

// MARK: - Controlador (uma janela por tela)

@MainActor
final class MenuBarLookController {
    static let shared = MenuBarLookController()

    private(set) var look = MenuBarLook.load()
    private var panels: [CGDirectDisplayID: MenuBarLookPanel] = [:]
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var adaptiveCache: [URL: NSColor] = [:]
    /// Início dos ícones de status por tela (relativo à tela), lido por Acessibilidade fora da main.
    private var statusStartByScreen: [CGDirectDisplayID: CGFloat] = [:]
    private var scanningStatusItems = false

    func start() {
        let nc = NotificationCenter.default
        let wnc = NSWorkspace.shared.notificationCenter
        observers = [
            nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in MenuBarLookController.shared.rebuildPanels() }
            },
            wnc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in MenuBarLookController.shared.refreshAll() }
            },
            wnc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in
                Task { @MainActor in MenuBarLookController.shared.refreshAll() }
            },
        ]
        rebuildPanels()
    }

    func apply(_ newLook: MenuBarLook) {
        guard newLook != look else { return }
        look = newLook
        look.save()
        rebuildPanels()
    }

    /// Recria as janelas conforme as telas atuais.
    private func rebuildPanels() {
        let screens = NSScreen.screens
        let ids = Set(screens.compactMap(\.displayID))
        for (id, panel) in panels where !ids.contains(id) || !look.isVisible {
            panel.orderOut(nil)
            panels[id] = nil
        }
        // Ajustes de formato e ícones mudam ao longo do tempo (app em primeiro plano, itens de status,
        // papel de parede): revisão leve a cada 2 s só enquanto há algo desenhado.
        timer?.invalidate()
        timer = nil
        guard look.isVisible else { return }
        for screen in screens {
            guard let id = screen.displayID else { continue }
            let panel = panels[id] ?? MenuBarLookPanel()
            panels[id] = panel
            update(panel, on: screen)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            Task { @MainActor in MenuBarLookController.shared.refreshAll() }
        }
    }

    private func refreshAll() {
        guard look.isVisible else { return }
        if look.shape == .split { scanStatusItems() }
        for screen in NSScreen.screens {
            guard let id = screen.displayID, let panel = panels[id] else { continue }
            update(panel, on: screen)
        }
    }

    private func update(_ panel: MenuBarLookPanel, on screen: NSScreen) {
        let barHeight = Self.menuBarHeight(on: screen)
        // Barra oculta automaticamente ("Ocultar e mostrar a barra de menus automaticamente"): não desenha.
        guard barHeight > 0, !UserDefaults.standard.bool(forKey: "_HIHideMenuBar") else {
            panel.orderOut(nil)
            return
        }
        let frame = NSRect(x: screen.frame.minX, y: screen.frame.maxY - barHeight,
                           width: screen.frame.width, height: barHeight)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        let rects = shapeRects(for: screen, size: frame.size)
        let adaptive = look.style == .adaptive ? adaptiveColor(for: screen) : nil
        panel.lookView.render(look: look, rects: rects, adaptiveColor: adaptive)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    // MARK: Geometria

    /// Altura da barra nessa tela (0 quando a tela não mostra a barra).
    static func menuBarHeight(on screen: NSScreen) -> CGFloat {
        if #available(macOS 12.0, *), screen.safeAreaInsets.top > 0 { return screen.safeAreaInsets.top }
        let fromVisible = screen.frame.maxY - screen.visibleFrame.maxY
        return fromVisible > 0 ? fromVisible : NSStatusBar.system.thickness
    }

    /// Retângulos (em coordenadas da janela, origem embaixo à esquerda) e se têm pontas arredondadas.
    private func shapeRects(for screen: NSScreen, size: NSSize) -> [(rect: NSRect, rounded: Bool)] {
        let full = NSRect(origin: .zero, size: size)
        let inset: CGFloat = 3, margin: CGFloat = 6, gap: CGFloat = 8
        let pill = NSRect(x: margin, y: inset, width: size.width - 2 * margin, height: size.height - 2 * inset)
        switch look.shape {
        case .none:
            return [(full, false)]
        case .full:
            return [(pill, true)]
        case .notch:
            guard #available(macOS 12.0, *), let left = screen.auxiliaryTopLeftArea,
                  let right = screen.auxiliaryTopRightArea else { return [(pill, true)] }
            let leftEnd = left.maxX - screen.frame.minX - gap
            let rightStart = right.minX - screen.frame.minX + gap
            return [(NSRect(x: margin, y: inset, width: max(0, leftEnd - margin), height: pill.height), true),
                    (NSRect(x: rightStart, y: inset, width: max(0, size.width - margin - rightStart), height: pill.height), true)]
        case .split:
            // Esquerda: até o fim dos menus do app em primeiro plano. Direita: do primeiro ícone de status
            // até a borda. Sem esses dados (ex.: sem Acessibilidade), cai para metade/metade.
            let appMenusEnd = Self.appMenusEnd(on: screen).map { $0 + gap } ?? size.width / 2 - gap
            let statusStart = screen.displayID.flatMap { statusStartByScreen[$0] }.map { $0 - gap } ?? size.width / 2 + gap
            guard statusStart > appMenusEnd else { return [(pill, true)] }
            return [(NSRect(x: margin, y: inset, width: max(0, appMenusEnd - margin), height: pill.height), true),
                    (NSRect(x: statusStart, y: inset, width: max(0, size.width - margin - statusStart), height: pill.height), true)]
        }
    }

    /// X (relativo à tela) do fim dos menus do app em primeiro plano, lido por Acessibilidade.
    private static func appMenusEnd(on screen: NSScreen) -> CGFloat? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var menuBarRef: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXMenuBarAttribute as CFString, &menuBarRef) == .success,
              let menuBarRef, CFGetTypeID(menuBarRef) == AXUIElementGetTypeID() else { return nil }
        var childrenRef: AnyObject?
        guard AXUIElementCopyAttributeValue(menuBarRef as! AXUIElement, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else { return nil }
        var maxX: CGFloat = 0
        var originX: CGFloat?
        for child in children {
            guard let position = axPoint(child, kAXPositionAttribute), let size = axSize(child, kAXSizeAttribute) else { continue }
            if originX == nil { originX = position.x }
            maxX = max(maxX, position.x + size.width)
        }
        // A posição vem da tela onde a barra está ativa; a largura dos menus é a mesma em todas.
        guard let originX, maxX > originX else { return nil }
        let activeScreenMinX = NSScreen.screens.first(where: { $0.frame.minX <= originX && originX < $0.frame.maxX })?.frame.minX ?? 0
        return maxX - activeScreenMinX
    }

    /// Lê, fora da main, onde começam os ícones de status em cada tela. Neste macOS os ícones não aparecem
    /// como janelas próprias na lista de janelas (conferido em 14/10/2026: só a barra inteira, camada 24);
    /// cada app expõe os seus por Acessibilidade em AXExtrasMenuBar, com posição.
    private func scanStatusItems() {
        guard !scanningStatusItems, AXIsProcessTrusted() else { return }
        scanningStatusItems = true
        let pids = NSWorkspace.shared.runningApplications.map(\.processIdentifier)
        let screens = NSScreen.screens.compactMap { screen in screen.displayID.map { ($0, screen.frame) } }
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        DispatchQueue.global(qos: .utility).async {
            var result: [CGDirectDisplayID: CGFloat] = [:]
            for pid in pids {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.1)   // app travado não segura a varredura
                var extrasRef: AnyObject?
                guard AXUIElementCopyAttributeValue(app, "AXExtrasMenuBar" as CFString, &extrasRef) == .success,
                      let extrasRef, CFGetTypeID(extrasRef) == AXUIElementGetTypeID() else { continue }
                var childrenRef: AnyObject?
                guard AXUIElementCopyAttributeValue(extrasRef as! AXUIElement, kAXChildrenAttribute as CFString, &childrenRef) == .success,
                      let children = childrenRef as? [AXUIElement] else { continue }
                for child in children {
                    guard let position = Self.axPoint(child, kAXPositionAttribute),
                          let size = Self.axSize(child, kAXSizeAttribute), size.width > 0 else { continue }
                    // AX: origem no topo da tela principal → converte para o sistema do AppKit.
                    let center = NSPoint(x: position.x + size.width / 2, y: primaryHeight - position.y - size.height / 2)
                    guard let (id, frame) = screens.first(where: { $0.1.contains(center) }) else { continue }
                    let x = position.x - frame.minX
                    result[id] = min(result[id] ?? .greatestFiniteMagnitude, x)
                }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let controller = MenuBarLookController.shared
                    controller.scanningStatusItems = false
                    if controller.statusStartByScreen != result {
                        controller.statusStartByScreen = result
                        controller.refreshAll()
                    }
                }
            }
        }
    }

    nonisolated private static func axPoint(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        var ref: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success, let ref,
              CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(ref as! AXValue, .cgPoint, &point) ? point : nil
    }

    nonisolated private static func axSize(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        var ref: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success, let ref,
              CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(ref as! AXValue, .cgSize, &size) ? size : nil
    }

    // MARK: Adaptativo

    /// Cor média da faixa de cima do papel de parede dessa tela (lida do arquivo; sem Gravação de Tela).
    private func adaptiveColor(for screen: NSScreen) -> NSColor {
        let fallback = NSColor(white: 0.5, alpha: 1)
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return fallback }
        if let cached = adaptiveCache[url] { return cached }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 96,
              ] as CFDictionary) else { return fallback }
        // Só a faixa de cima (onde fica a barra): 12% da altura.
        let stripHeight = max(1, Int(Double(image.height) * 0.12))
        guard let strip = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: stripHeight)) else { return fallback }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return fallback }
        context.interpolationQuality = .medium
        context.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let color = NSColor(srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
                            blue: CGFloat(pixel[2]) / 255, alpha: 1)
        adaptiveCache[url] = color
        return color
    }
}

private extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}

// MARK: - Janela e desenho

final class MenuBarLookPanel: NSPanel {
    let lookView = MenuBarLookView()

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Logo atrás dos itens da barra: por cima, cobriria os menus e ícones.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) - 1)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        canHide = false
        isMovable = false
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        contentView = lookView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class MenuBarLookView: NSView {
    private var lastSignature = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) não usado") }

    /// Recria as peças só quando algo mudou (a revisão de 2 s costuma não mudar nada).
    func render(look: MenuBarLook, rects: [(rect: NSRect, rounded: Bool)], adaptiveColor: NSColor?) {
        let signature = "\(look)|\(rects.map { "\($0.rect)\($0.rounded)" })|\(adaptiveColor?.description ?? "")|\(bounds.size)"
        guard signature != lastSignature else { return }
        lastSignature = signature
        subviews.forEach { $0.removeFromSuperview() }
        // Formato sem estilo: desenha o formato com o vidro do sistema, para o formato aparecer.
        let style = look.style == .none ? .glass : look.style
        for (rect, rounded) in rects where rect.width > 1 && rect.height > 1 {
            let radius = rounded ? rect.height / 2 : 0
            let piece = makePiece(style: style, look: look, size: rect.size, radius: radius, adaptiveColor: adaptiveColor)
            let holder = NSView(frame: rect)
            holder.wantsLayer = true
            if look.shadow {
                holder.layer?.shadowColor = NSColor.black.cgColor
                holder.layer?.shadowOpacity = 0.35
                holder.layer?.shadowRadius = 3
                holder.layer?.shadowOffset = CGSize(width: 0, height: -1)
            }
            piece.frame = holder.bounds
            piece.autoresizingMask = [.width, .height]
            holder.addSubview(piece)
            if look.border {
                let border = NSView(frame: holder.bounds)
                border.wantsLayer = true
                border.layer?.cornerRadius = radius
                border.layer?.borderWidth = 1
                border.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
                border.autoresizingMask = [.width, .height]
                holder.addSubview(border)
            }
            addSubview(holder)
        }
    }

    private func makePiece(style: MenuBarLook.Style, look: MenuBarLook, size: NSSize,
                           radius: CGFloat, adaptiveColor: NSColor?) -> NSView {
        let alpha = CGFloat(max(0.05, min(1, look.opacity)))
        switch style {
        case .glass:
            if #available(macOS 26.0, *) {
                let glass = NSGlassEffectView()
                glass.cornerRadius = radius
                glass.alphaValue = alpha
                return glass
            }
            let blur = NSVisualEffectView()
            blur.material = .hudWindow
            blur.blendingMode = .behindWindow
            blur.state = .active
            blur.wantsLayer = true
            blur.layer?.cornerRadius = radius
            blur.layer?.masksToBounds = true
            blur.alphaValue = alpha
            return blur
        case .gradient:
            let view = NSView()
            view.wantsLayer = true
            let gradient = CAGradientLayer()
            gradient.colors = [look.color1.nsColor.withAlphaComponent(alpha).cgColor,
                               look.color2.nsColor.withAlphaComponent(alpha).cgColor]
            gradient.startPoint = CGPoint(x: 0, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 0.5)
            gradient.cornerRadius = radius
            gradient.frame = CGRect(origin: .zero, size: size)
            gradient.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            view.layer?.addSublayer(gradient)
            return view
        case .solid, .adaptive, .none:
            let color = style == .adaptive ? (adaptiveColor ?? .gray) : look.color1.nsColor
            let view = NSView()
            view.wantsLayer = true
            view.layer?.backgroundColor = color.withAlphaComponent(alpha).cgColor
            view.layer?.cornerRadius = radius
            return view
        }
    }
}
