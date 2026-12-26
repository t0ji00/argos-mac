import AppKit
import SwiftUI

/// Arranca la app entera con una copia de los datos y pasa por todas las secciones y filtros, sin enseñar ninguna ventana.
/// Se ejecuta con Documentos, Escritorio y Descargas vetados: si algo intenta abrirlos, macOS corta el proceso y no llega a «Completo».
func recorrerTodo(datos: String, segundos: Double) {
    Motor.carpeta = URL(fileURLWithPath: datos)
    MainActor.assumeIsolated {
        Modelo.sinNotificaciones = true
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let m = Modelo(), ap = Apariencia()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: Principal().environmentObject(m).environmentObject(ap).frame(width: 1180, height: 900))
        let ajustes = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        ajustes.isReleasedWhenClosed = false
        ajustes.contentView = NSHostingView(rootView: VistaAjustes().environmentObject(m).environmentObject(ap))
        m.visible = true
        // La barra de menús con todos los datos, y su panel, sin ponerlos en la barra de verdad.
        var deBarra = 0
        m.rend.motor.alBarra = { _ in DispatchQueue.main.async { deBarra += 1 } }
        m.rend.motor.barra(Set(DatoBarra.allCases), cada: 2)
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 370, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: PanelBarra(c: m.rend, s: SegundoPlano(demo: true)) { _, _ in }.environmentObject(m).environmentObject(ap))
        let filtros: [Seccion: [String?]] = [.proteccion: [nil, "Cortafuegos", "Antivirus de macOS"], .historial: [nil, "Acciones"], .conexiones: [nil, "Local"], .rendimiento: [nil] + Recurso.allCases.map(\.rawValue)]
        let fin = Date().addingTimeInterval(segundos)
        var vueltas = 0
        // La línea del propio Monitor, frente a lo que dice el sistema de este proceso.
        func gastado() -> Double { var r = rusage(); getrusage(RUSAGE_SELF, &r); return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6 + (Fuentes().hijos() ?? 0) }
        let empieza = Date()
        var desde: (Date, Double)?, propios: [Consumo] = []
        while Date() < fin {
            for s in Seccion.allCases { for f in filtros[s] ?? [nil] {
                m.recorrido.ir(s, filtro: f); m.motor.revisarAhora()
                RunLoop.main.run(until: Date().addingTimeInterval(4))
                w.contentView?.layoutSubtreeIfNeeded(); w.displayIfNeeded(); panel.contentView?.layoutSubtreeIfNeeded(); panel.displayIfNeeded()
                if desde == nil, Date().timeIntervalSince(empieza) > 60 { desde = (Date(), gastado()) }
                if desde != nil, let x = m.rend.foto.muestra { propios.append(propio(m.estado, x)) }
                if Date() >= fin { break }
                // Los menús de cada elemento, sin pulsar nada.
                if s == .procesos { for p in m.estado.procesos { _ = p.acciones(m.estado) } }
                if s == .inicio { for i in m.estado.inicio { _ = i.acciones(m.estado) } }
                if s == .agentes { for a in m.estado.agentes { _ = entradas(a, m.estado) } }
            } }
            vueltas += 1
        }
        if let d = desde, let u = propios.last {
            print(String(format: "Argos en «Por proyecto»: media %.1f %%, sistema %.1f %%; memoria %.0f MB, huella %.0f MB; %d procesos, sin dato en %d de %d", propios.map(\.cpu).reduce(0, +) / Double(propios.count),
                         (gastado() - d.1) / Date().timeIntervalSince(d.0) * 100, u.mb, huellaDePid(Int(getpid())) ?? 0, u.procesos, propios.filter(\.sinCPU).count, propios.count))
        }
        print("Lecturas de la barra: \(deBarra)")
        print("Completo: \(vueltas) vueltas por \(Seccion.allCases.count) secciones, \(m.estado.procesos.count) procesos, \(m.estado.conexiones.count) conexiones, \(m.estado.agentes.count) agentes, \(m.eventos.count) eventos, \(m.rend.foto.historial.recientes.count) lecturas de rendimiento, errores: \(m.estado.errores.count)")
    }
}
