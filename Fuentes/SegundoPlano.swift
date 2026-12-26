import AppKit
import SwiftUI
import UserNotifications

/// Sin ventanas, el Monitor sale del Dock y de Cmd+Tab y queda solo el escudo. La vigilancia no cambia: es el mismo proceso.
@MainActor
final class SegundoPlano: ObservableObject {
    static let real = SegundoPlano()
    @Published var activado: Bool { didSet { if guarda { UserDefaults.standard.set(activado, forKey: "segundoPlano") }; revisar() } }
    private let guarda: Bool
    private var testigos: [NSObjectProtocol] = []
    /// Solo si se abrió al iniciar sesión: la primera ventana, que SwiftUI abre siempre, se cierra antes de verse.
    var arrancaSinVentana = false
    var alPasarPrimeraVez: () -> Void = {}
    private var avisado: Bool

    init(demo: Bool = false) {
        guarda = !demo
        activado = demo ? true : UserDefaults.standard.object(forKey: "segundoPlano") as? Bool ?? true
        avisado = demo ? false : UserDefaults.standard.bool(forKey: "segundoPlanoAvisado")
    }
    func vigilar() {
        guard testigos.isEmpty else { return }
        for n in [NSWindow.willCloseNotification, NSWindow.didBecomeKeyNotification, NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification] {
            testigos.append(NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                // En la siguiente vuelta: al avisar de que se cierra, la ventana todavía cuenta como abierta.
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.revisar() } }
            })
        }
    }
    /// Ventanas de verdad, también minimizadas. El panel del escudo, los menús y los avisos no cuentan.
    static func esVentana(_ w: NSWindow) -> Bool { w.styleMask.contains(.titled) && !(w is NSPanel) && (w.isVisible || w.isMiniaturized) }
    var abiertas: [NSWindow] { NSApp.windows.filter(Self.esVentana) }
    static func politica(activado: Bool, ventanas: Int) -> NSApplication.ActivationPolicy { activado && ventanas == 0 ? .accessory : .regular }

    func revisar() {
        guard !testigos.isEmpty else { return }
        let p = Self.politica(activado: activado, ventanas: abiertas.count)
        guard p != NSApp.activationPolicy() else { return }
        NSApp.setActivationPolicy(p)
        if p == .accessory, !avisado, !arrancaSinVentana {
            avisado = true
            if guarda { UserDefaults.standard.set(true, forKey: "segundoPlanoAvisado") }
            alPasarPrimeraVez()
        }
    }
    func trasArrancar() {
        if !arrancaSinVentana, abiertas.isEmpty { return abrir() }
        revisar()
        arrancaSinVentana = false
    }
    /// Cierra todas las ventanas, también Ajustes y las minimizadas. Una pregunta sin contestar se queda.
    func pasar() {
        activado = true
        for w in abiertas where w.attachedSheet == nil { w.performClose(nil); if Self.esVentana(w), !w.styleMask.contains(.fullScreen) { w.close() } }
    }
    /// Primero vuelve al Dock: si no, la ventana puede quedar detrás de las demás.
    func abrir() {
        arrancaSinVentana = false
        NSApp.setActivationPolicy(.regular)
        if let w = abiertas.first(where: { $0.identifier?.rawValue.hasPrefix("principal") ?? false }) {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
        } else if let f = BarraMenus.abrirVentana { f() } else { NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration()) }
        DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
    }
}

struct AjustesSegundoPlano: View {
    @ObservedObject var s: SegundoPlano
    var body: some View {
        Section {
            Toggle("Usar en segundo plano", isOn: $s.activado)
            Button("Pasar a segundo plano ahora") { s.pasar() }
        } header: { Text("Segundo plano") } footer: {
            Text("Al cerrar la última ventana, Argos sale del Dock y de ⌘Tab y sigue vigilando desde el escudo de la barra de menús. Para volver, pulsa el escudo o abre otra vez la app; eso funciona aunque el escudo no quepa. Si tienes la app fija en el Dock, el icono se queda, pero sin el punto.\n\nPara cerrarla del todo y dejar de vigilar, usa «Salir y dejar de vigilar» (⌘Q).").foregroundStyle(.secondary)
        }
    }
}

struct AvisoSegundoPlano: View {
    let cerrar: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Argos sigue vigilando aquí", systemImage: "checkmark.shield").font(.headline)
            Text("Ya no sale en el Dock. Pulsa el escudo para abrirlo, o abre otra vez la app. Se cambia en Ajustes > Apariencia > Segundo plano.").fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("Entendido", action: cerrar).keyboardShortcut(.defaultAction) }
        }.padding(14).frame(width: 300)
    }
}
