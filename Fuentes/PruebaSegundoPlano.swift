import AppKit
import SwiftUI

@MainActor func probarSegundoPlano(_ ver: (String, Bool) -> Void) {
    ver("segundo plano: fuera del Dock solo si está activado y sin ventanas", SegundoPlano.politica(activado: true, ventanas: 0) == .accessory && SegundoPlano.politica(activado: true, ventanas: 1) == .regular
        && SegundoPlano.politica(activado: false, ventanas: 0) == .regular && SegundoPlano.politica(activado: false, ventanas: 2) == .regular)
    ver("inicio de sesión: solo se reapunta si estaba elegido y la app cambió de sitio", Modelo.hayQueReapuntar(elegido: true, rutaDeAntes: nil, ruta: "/a") && Modelo.hayQueReapuntar(elegido: true, rutaDeAntes: "/b", ruta: "/a")
        && !Modelo.hayQueReapuntar(elegido: true, rutaDeAntes: "/a", ruta: "/a") && !Modelo.hayQueReapuntar(elegido: false, rutaDeAntes: "/b", ruta: "/a"))
    // Esa herramienta hace salir el aviso de administrador. El nombre va partido para no encontrarse a sí misma.
    let yo = (try? Data(contentsOf: URL(fileURLWithPath: Bundle.main.executablePath ?? ""), options: .mappedIfSafe)) ?? Data()
    ver("sin avisos de administrador por sorpresa al mirar el inicio de sesión", yo.count > 100_000 && yo.range(of: Data(["sfl", "tool"].joined().utf8)) == nil && yo.range(of: Data("/usr/sbin/netstat".utf8)) != nil)
    ver("segundo plano: viene activado y las pruebas no guardan nada", SegundoPlano(demo: true).activado)
}

/// La app entera con una copia de los datos, abriendo y cerrando ventanas de verdad. Uso: monitor --prueba-segundo-plano <datos> [--al-iniciar] [--esperar <s>]
/// Pregunta a macOS desde fuera (lsappinfo) si la app cuenta como abierta en el Dock.
@MainActor func guionSegundoPlano(_ args: [String]) {
    let s = SegundoPlano.real
    func tipo() -> String { ejecutar("/usr/bin/lsappinfo", ["info", "-only", "ApplicationType", String(getpid())]).salida }
    var fallos = 0, avisos = 0
    func ver(_ t: String, _ si: Bool) { print((si ? "ok     " : "FALLO  ") + t); if !si { fallos += 1; print("       ventanas \(s.abiertas.count), política \(NSApp.activationPolicy().rawValue), \(tipo())") } }
    func espera(_ x: Double) async { try? await Task.sleep(nanoseconds: UInt64(x * 1e9)) }
    func fuera() -> Bool { NSApp.activationPolicy() == .accessory && tipo().contains("UIElement") }
    func dentro() -> Bool { NSApp.activationPolicy() == .regular && tipo().contains("Foreground") && !s.abiertas.isEmpty }
    func hasta(_ f: () -> Bool) async -> Bool { for _ in 0..<40 { if f() { return true }; await espera(0.2) }; return f() }
    func principal() -> NSWindow? { s.abiertas.first { $0.identifier?.rawValue.hasPrefix("principal") ?? false } }
    func menu(_ t: String) -> Bool {
        for m in NSApp.mainMenu?.items ?? [] { if let i = m.submenu?.items.firstIndex(where: { $0.title == t || (t == "," && $0.keyEquivalent == ",") }) { m.submenu?.performActionForItem(at: i); return true } }
        return false
    }
    func cerrar() { principal()?.performClose(nil) }
    // Con --medir: lo que gasta la app sin haber abierto la ventana, abierta, cerrada en el Dock y en segundo plano.
    func medir(_ t: String, _ x: Double) async {
        func u() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 }
        let a = u(), h = Fuentes().hijos() ?? 0, d = Date(); await espera(x); let s = Date().timeIntervalSince(d)
        let c = (u() - a) / s * 100, k = ((Fuentes().hijos() ?? 0) - h) / s * 100
        print(String(format: "%@: app %.2f %% + herramientas %.2f %% de un núcleo = %.3f %% del Mac; %.0f MB", t, c, k, (c + k) / Double(nucleosDelMac), huellaDePid(Int(getpid())) ?? 0))
    }
    if args.contains("--memoria") {
        Task { @MainActor in
            func mb(_ t: String) { print(t, Int(huellaDePid(Int(getpid())) ?? 0), "MB") }
            await espera(30); mb("sin abrir"); s.abrir(); await espera(30); mb("abierta"); cerrar(); await espera(2); mb("cerrada, antes"); await espera(8); mb("cerrada, después"); await espera(30); mb("30 s más"); exit(0)
        }
        return
    }
    if args.contains("--medir") {
        Task { @MainActor in
            await espera(210); await medir("sin abrir la ventana", 120)
            s.abrir(); await espera(4); await medir("ventana abierta", 50)
            s.activado = false; cerrar(); await espera(10); await medir("cerrada, en el Dock", 150)
            s.activado = true; await espera(5); await medir("segundo plano", 150)
            exit(0)
        }
        return
    }
    if args.contains("--inicio-real") {  // lanzada desde fuera con el evento de apertura: dice cómo quedó
        var vistas = 0
        let reloj = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { _ in MainActor.assumeIsolated { vistas += NSApp.windows.contains { SegundoPlano.esVentana($0) && $0.alphaValue > 0 } ? 1 : 0 } }
        Task { @MainActor in await espera(4); reloj.invalidate(); anotarPrueba("fuera \(fuera()) ventanas \(s.abiertas.count) instantes con ventana \(vistas)"); exit(0) }
        return
    }
    Task { @MainActor in
        await espera(3)
        let antes = s.alPasarPrimeraVez
        s.alPasarPrimeraVez = { avisos += 1; antes() }
        if args.contains("--al-iniciar") {
            ver("al iniciar sesión: sin ventana y fuera del Dock", await hasta(fuera))
            s.abrir(); ver("al iniciar sesión: se abre desde el escudo", await hasta(dentro))
        } else {
            ver("abierta: ventana y Dock", await hasta(dentro))
            cerrar(); ver("cerrar la ventana: sale del Dock", await hasta(fuera)); await espera(1)
            ver("la primera vez avisa", avisos == 1)
            _ = NSApp.delegate?.applicationShouldHandleReopen?(NSApp, hasVisibleWindows: false)
            ver("abrir otra vez la app: vuelve", await hasta(dentro))
            principal()?.miniaturize(nil); await espera(1.5)
            ver("minimizada: sigue en el Dock", NSApp.activationPolicy() == .regular && principal()?.isMiniaturized == true)
            s.pasar(); ver("minimizada y a segundo plano: sale del Dock", await hasta(fuera))
            s.abrir(); ver("vuelve desde el escudo", await hasta(dentro))
            ver("se abre Ajustes", menu(",")); await espera(1.5)
            let dos = s.abiertas.count == 2
            cerrar(); await espera(1)
            ver("con Ajustes abierta sigue en el Dock", dos && NSApp.activationPolicy() == .regular && s.abiertas.count == 1)
            s.abiertas.first?.performClose(nil); ver("al cerrar también Ajustes, sale del Dock", await hasta(fuera))
            s.abrir(); _ = await hasta(dentro); _ = menu(","); await espera(1.5)
            s.pasar(); ver("el botón cierra las dos ventanas", await hasta(fuera))
            s.abrir(); _ = await hasta(dentro)
            principal()?.toggleFullScreen(nil); await espera(3)
            let completa = principal()?.styleMask.contains(.fullScreen) ?? false
            cerrar(); ver("a pantalla completa y cerrar: sale del Dock", await hasta(fuera)); ver("estaba a pantalla completa", completa)
            s.abrir(); ver("vuelve después de pantalla completa", await hasta(dentro))
            if principal()?.styleMask.contains(.fullScreen) == true { principal()?.toggleFullScreen(nil); await espera(2) }
            s.activado = false; cerrar(); await espera(1.5)
            ver("desactivado: se queda en el Dock sin ventana", NSApp.activationPolicy() == .regular && s.abiertas.isEmpty)
            s.activado = true; ver("activarlo sin ventanas: sale del Dock", await hasta(fuera))
            ver("el aviso sale una sola vez", avisos == 1)
            ver("menú: la salida dice que deja de vigilar", NSApp.mainMenu?.items.contains { $0.submenu?.items.contains { $0.title == "Salir y dejar de vigilar" && $0.keyEquivalent == "q" } ?? false } ?? false)
        }
        ver("la vigilancia sigue", Delegado.modelo.motor.vecesRevisado > 1)
        print(fallos == 0 ? "Segundo plano correcto" : "Con fallos: \(fallos)"); exit(fallos == 0 ? 0 : 1)
    }
}
/// Lanzada con el evento de apertura no hay terminal: el resultado se deja junto a los datos de prueba.
func anotarPrueba(_ t: String) {
    let u = Motor.carpeta.appendingPathComponent("prueba-inicio.txt"), d = (try? Data(contentsOf: u)) ?? Data()
    try? (d + Data((t + "\n").utf8)).write(to: u)
}
