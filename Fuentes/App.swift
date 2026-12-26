import AppKit
import SwiftUI
import UserNotifications

@main
enum Entrada {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--dormir") { dormir(terco: args.contains("--terco"), hijo: args.contains("--hijo")) }
        if args.contains("--autoprueba") { exit(autoprueba() ? 0 : 1) }
        if let i = args.firstIndex(of: "--consumo") { consumo(args.count > i + 1 ? Double(args[i + 1]) ?? 60 : 60, args.contains("--sin-rendimiento") ? nil : args.contains("--seccion") ? .seccion : .oculta); exit(0) }
        if args.contains("--refresco") { exit(soloRefresco() ? 0 : 1) }
        if let i = args.firstIndex(of: "--seguir"), args.count > i + 2 { exit(seguirDesdeOrden(args[i + 1], args[i + 2]) ? 0 : 1) }
        if let i = args.firstIndex(of: "--inventario"), args.count > i + 1 { exit(importarDesdeOrden(args[i + 1]) ? 0 : 1) }
        if let i = args.firstIndex(of: "--reconocer") { informeInventario(Array(args[(i + 1)...])); exit(0) }
        if args.contains("--proteccion") { informeProteccion(); exit(0) }
        if let i = args.firstIndex(of: "--logo"), args.count > i + 1 { exit(Logo.iconos(en: URL(fileURLWithPath: args[i + 1])) ? 0 : 1) }
        if let i = args.firstIndex(of: "--muestra-logo"), args.count > i + 1 { exit(muestraDeLogo(URL(fileURLWithPath: args[i + 1])) ? 0 : 1) }
        if args.contains("--comparar") { exit(comparar() ? 0 : 1) }
        if let i = args.firstIndex(of: "--recorrido"), args.count > i + 2 { recorrerTodo(datos: args[i + 1], segundos: Double(args[i + 2]) ?? 300); exit(0) }
        if args.contains("--temperatura") { informeTemperatura(); exit(0) }
        if let i = args.firstIndex(of: "--rendimiento") { informeRendimiento(args.count > i + 1 ? Int(args[i + 1]) ?? 5 : 5); exit(0) }
        if let i = args.firstIndex(of: "--barra"), args.count > i + 3 { MainActor.assumeIsolated { consumoConBarra(datos: args[i + 1], segundos: Double(args[i + 2]) ?? 120, cada: Int(args[i + 3]) ?? 5, args: args) }; exit(0) }
        if args.contains("--informe") { informe(); exit(0) }
        if let i = args.firstIndex(of: "--captura") {
            guard args.count > i + 1 else { print("Uso: monitor --captura <carpeta>"); exit(1) }
            exit(capturar(en: URL(fileURLWithPath: args[i + 1])) ? 0 : 1)
        }
        if let i = args.firstIndex(of: "--prueba-segundo-plano"), args.count > i + 1 {
            Motor.carpeta = URL(fileURLWithPath: args[i + 1]); Modelo.sinNotificaciones = true
            setbuf(stdout, nil)
            MainActor.assumeIsolated { if args.contains("--al-iniciar"), !args.contains("--inicio-real") { SegundoPlano.real.arrancaSinVentana = true }; DispatchQueue.main.async { MainActor.assumeIsolated { guionSegundoPlano(args) } } }
            MonitorApp.main()
        }
        // Una opción mal escrita no debe abrir otra copia de la app.
        if let x = args.dropFirst().first(where: { $0.hasPrefix("--") }) { print("No conozco la opción \(x)."); exit(1) }
        MonitorApp.main()
    }
}

final class Delegado: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var alSalir: () -> Void = {}
    @MainActor static let modelo = Modelo(), apariencia = Apariencia()
    private var barra: BarraMenus?
    func applicationWillFinishLaunching(_ n: Notification) { MainActor.assumeIsolated {
        mirarInicio("antes")
        if !Modelo.sinNotificaciones { UNUserNotificationCenter.current().delegate = self }
    } }
    /// macOS dice en el evento de apertura si la abrió el inicio de sesión.
    @MainActor private func mirarInicio(_ t: String) {
        let e = NSAppleEventManager.shared().currentAppleEvent
        if CommandLine.arguments.contains("--inicio-real") { anotarPrueba("\(t) \(e?.description ?? "nada")") }
        if e?.eventID == AEEventID(kAEOpenApplication), e?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) { SegundoPlano.real.arrancaSinVentana = true }
    }
    /// Abrir la app otra vez, desde donde sea, siempre devuelve la ventana.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows si: Bool) -> Bool { MainActor.assumeIsolated { SegundoPlano.real.abrir() }; return false }
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler fin: @escaping () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { let u = r.notification.request.content.userInfo; Self.modelo.abrirAviso(u["ir"] as? String ?? "", u["busca"] as? String ?? ""); SegundoPlano.real.abrir() }; fin() }
    }
    func applicationDidFinishLaunching(_ n: Notification) { MainActor.assumeIsolated {
        mirarInicio("despues")
        barra = BarraMenus(Self.modelo, Self.apariencia)
        SegundoPlano.real.alPasarPrimeraVez = { [weak barra] in barra?.avisarSegundoPlano() }
        SegundoPlano.real.vigilar()
        // Con todo ya en marcha. macOS recuerda si la última vez quedó cerrada y entonces no abre la ventana: si la abrió la persona, hay que abrirla.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { SegundoPlano.real.trasArrancar() } }
        // Aquí y no en la ventana: desde la barra se puede usar y cerrar sin haberla abierto nunca.
        alSalir = { [motor = Self.modelo.motor, rend = Self.modelo.rend.motor] in motor.guardarYa(); rend.guardarYa() }
    } }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { alSalir() }
}

struct MonitorApp: App {
    @NSApplicationDelegateAdaptor(Delegado.self) private var delegado
    @StateObject private var modelo = Delegado.modelo
    @StateObject private var apariencia = Delegado.apariencia

    var body: some Scene {
        Window("Argos", id: "principal") {
            Principal().environmentObject(modelo).environmentObject(apariencia).frame(minWidth: 900, minHeight: 520)
                .background { VigiaVentana { modelo.visible = $0 } }
                .onAppear { apariencia.aplicar() }
        }
        .defaultSize(width: 1180, height: 720)
        .commands { Ordenes(m: modelo) }
        Settings { VistaAjustes().environmentObject(modelo).environmentObject(apariencia) }
    }
}

/// El menú «Ir». También guarda cómo abrir la ventana, que SwiftUI solo da dentro de sus propias escenas.
struct Ordenes: Commands {
    @ObservedObject var m: Modelo
    @Environment(\.openWindow) private var abrir
    var body: some Commands {
        let _ = (BarraMenus.abrirVentana = { abrir(id: "principal") })
        CommandGroup(replacing: .appTermination) {
            Button("Pasar a segundo plano") { SegundoPlano.real.pasar() }
            Divider()
            Button("Salir y dejar de vigilar") { NSApp.terminate(nil) }.keyboardShortcut("q")
        }
        CommandMenu("Ir") {
            Button("Atrás") { m.recorrido.volver() }.keyboardShortcut("[").disabled(!m.recorrido.puedeVolver)
            Button("Inicio") { m.recorrido.ir(.resumen) }.keyboardShortcut("h", modifiers: [.command, .shift]).disabled(m.recorrido.enInicio)
        }
    }
}

/// Dice si la ventana se está viendo: cerrada, minimizada o tapada del todo no hace falta redibujarla.
struct VigiaVentana: NSViewRepresentable {
    let alCambiar: (Bool) -> Void
    final class Vista: NSView {
        var alCambiar: (Bool) -> Void = { _ in }
        private var testigo: NSObjectProtocol?
        override func viewDidMoveToWindow() {
            if let testigo { NotificationCenter.default.removeObserver(testigo) }
            guard let w = window else { testigo = nil; alCambiar(false); return }
            if MainActor.assumeIsolated({ SegundoPlano.real.arrancaSinVentana }) {
                w.alphaValue = 0
                DispatchQueue.main.async { w.close(); w.alphaValue = 1; SegundoPlano.real.revisar() }
            }
            testigo = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self, weak w] _ in
                self?.alCambiar(w?.occlusionState.contains(.visible) ?? false)
            }
            DispatchQueue.main.async { [weak self, weak w] in self?.alCambiar(w?.occlusionState.contains(.visible) ?? false) }
        }
        deinit { if let testigo { NotificationCenter.default.removeObserver(testigo) } }
    }
    func makeNSView(context: Context) -> Vista { let v = Vista(); v.alCambiar = alCambiar; return v }
    func updateNSView(_ v: Vista, context: Context) { v.alCambiar = alCambiar }
}
