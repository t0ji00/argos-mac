import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class CentroFirmar: ObservableObject {
    @Published var identidad: Identidad?
    @Published var ficha: FichaFirma?
    @Published var script: Sello?
    @Published var elegido = ""
    @Published var motivo = ""
    @Published var leyendo = ""
    @Published var firmadas: [RegistroFirma] = []
    @Published var sellos: [Sello] = []
    @Published var estados: [UUID: EstadoSello] = [:]
    var quieto = false  // capturas: solo se ve lo inventado
    let f: Firmador
    init(_ f: Firmador) { self.f = f }
    func tomar() {
        if quieto { return }
        let f = f
        DispatchQueue.global(qos: .userInitiated).async {
            let i = f.identidad, a = f.firmadas, s = f.sellos, e = Dictionary(s.map { ($0.id, f.comprobar($0, aunqueProtegida: false)) }, uniquingKeysWith: { a, _ in a })
            DispatchQueue.main.async { self.identidad = i; self.firmadas = a; self.sellos = s; self.estados = e.merging(self.estados) { n, v in n == .sinComprobar ? v : n } }
        }
    }
    /// En segundo plano: si macOS pregunta por la carpeta, la ventana sigue respondiendo.
    func leer(_ r: String, script esScript: Bool) {
        elegido = r; ficha = nil; script = nil; motivo = ""; leyendo = r
        let f = f
        DispatchQueue.global(qos: .userInitiated).async {
            let x: (FichaFirma?, Sello?, String)
            if esScript { switch prepararSello(r) { case .success(let s): x = (nil, s, ""); case .failure(let e): x = (nil, nil, e.mensaje) } }
            else { switch f.revisar(r) { case .success(let a): x = (a, nil, ""); case .failure(let e): x = (nil, nil, e.mensaje) } }
            DispatchQueue.main.async { guard self.leyendo == r else { return }; self.leyendo = ""; self.ficha = x.0; self.script = x.1; self.motivo = x.2 }
        }
    }
    func comprobarTodo() {
        leyendo = "sellos"
        let f = f, s = sellos
        DispatchQueue.global(qos: .userInitiated).async {
            let e = Dictionary(s.map { ($0.id, f.comprobar($0, aunqueProtegida: true)) }, uniquingKeysWith: { a, _ in a })
            DispatchQueue.main.async { self.estados = e; if self.leyendo == "sellos" { self.leyendo = "" } }
        }
    }
}

struct VistaFirmar: View {
    @EnvironmentObject var m: Modelo
    @ObservedObject var c: CentroFirmar
    let q: String
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Pon tu firma a los programas que has hecho tú, para reconocerlos y saber si cambian. Vale en este Mac: no es una firma de Apple, no está notarizada y otros Mac seguirán avisando.")
                    .foregroundStyle(.secondary).padding(16).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
                firmar; firmadas; sellos; certificado
            }
            .padding(18)
        }
        .onAppear { c.tomar() }
    }

    private var firmar: some View {
        Bloque("Firmar una app o un programa") {
            Button("Elegir…") { m.elegirArchivoFirma(script: false) }.disabled(m.enCurso != nil)
        } contenido: {
            if !c.leyendo.isEmpty, c.leyendo != "sellos" {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(enCarpetaProtegida(c.leyendo) ? "Leyendo. Si macOS pide permiso para la carpeta, respóndelo cuanto antes: mientras espera, otros programas que la usen pueden pararse." : "Leyendo…") }
            }
            if !c.motivo.isEmpty {
                Label { VStack(alignment: .leading, spacing: 2) { Text(verbatim: "\((c.elegido as NSString).lastPathComponent): no se puede").fontWeight(.medium); Text(verbatim: c.motivo).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } } icon: { Image(systemName: "lock").foregroundStyle(.orange) }
            }
            if let f = c.ficha {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 6) {
                    fila("Programa", f.nombre); fila("Ruta", f.ruta); fila("Firma actual", f.firma.autor == firmadoPorTi ? firmadoPorTi : f.firma.tipo.rawValue); fila("Identificador", f.id)
                    fila("Permisos especiales", f.permisos.isEmpty ? "Ninguno" : f.permisos.joined(separator: "\n"))
                    fila("Se firma", (f.componentes.count == 1 ? "Solo el programa" : "El programa y \(f.componentes.count - 1) \(f.componentes.count == 2 ? "componente suyo" : "componentes suyos")") + (f.conserva == 0 ? "" : ". Lo que lleva de otros desarrolladores conserva su firma"))
                }
                ForEach(f.avisos, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                if !f.abierto.isEmpty { Label("Está abierto: \(f.abierto.prefix(3).joined(separator: ", "))\(f.abierto.count > 3 ? "…" : ""). Ciérralo tú y pulsa «Volver a mirar». La firma cuenta desde la próxima vez que lo abras.", systemImage: "pause.circle").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Button("Firmar…") { m.pedirFirma(.firmar(f)) }.disabled(!f.abierto.isEmpty || m.enCurso != nil)
                    Button("Volver a mirar") { c.leer(f.ruta, script: false) }.disabled(m.enCurso != nil)
                }
            } else if c.leyendo.isEmpty, c.motivo.isEmpty { Text("Elige una app o un programa tuyo. También puedes usar «Firmar…» en el menú de un proceso.").foregroundStyle(.secondary) }
        }
    }
    private func fila(_ t: String, _ v: String) -> some View { GridRow { Text(t).foregroundStyle(.secondary); Text(verbatim: v).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) } }

    private var firmadas: some View {
        Bloque("Firmados por ti") { EmptyView() } contenido: {
            if c.firmadas.isEmpty { Text("Todavía no has firmado ninguno.").foregroundStyle(.secondary) }
            ForEach(c.firmadas.filter { coincide(q, $0.ruta) }) { r in
                HStack(spacing: 10) {
                    Image(systemName: "signature").foregroundStyle(.secondary).accessibilityHidden(true)
                    Celda(texto: r.nombre, sub: r.ruta); Spacer()
                    Text(fechaCorta(r.fecha)).foregroundStyle(.secondary)
                    Button("Deshacer…") { m.pedirFirma(.deshacer(r)) }.disabled(m.enCurso != nil)
                }
            }
        }
    }

    private var sellos: some View {
        Bloque("Scripts sellados") {
            if c.leyendo == "sellos" { ProgressView().controlSize(.small) }
            Button("Comprobar") { m.comprobarSellos() }.disabled(c.sellos.isEmpty || !c.leyendo.isEmpty)
            Button("Sellar un script…") { m.elegirArchivoFirma(script: true) }.disabled(m.enCurso != nil)
        } contenido: {
            Text("Un sello no es una firma: guarda la huella de un script (.py, .sh…) y avisa si cambia. Los que están en Documentos, Escritorio o Descargas solo se leen cuando pulsas Comprobar.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let s = c.script {
                HStack(spacing: 10) { Image(systemName: "doc.text").foregroundStyle(.secondary).accessibilityHidden(true); Celda(texto: s.nombre, sub: s.ruta); Spacer(); Button("Sellar…") { m.pedirFirma(.sellar(s, en: nil)) }.disabled(m.enCurso != nil) }
                Divider()
            }
            ForEach(c.sellos.filter { coincide(q, $0.ruta) }) { s in
                let e = c.estados[s.id] ?? .sinComprobar
                HStack(spacing: 10) {
                    Image(systemName: e == .intacto ? "checkmark.seal" : e == .sinComprobar ? "seal" : "exclamationmark.triangle").foregroundStyle(e == .intacto ? Color.green : e == .cambiado ? .red : e == .sinComprobar ? .secondary : .orange).accessibilityHidden(true)
                    Celda(texto: s.nombre, sub: s.ruta); Spacer()
                    Text(texto(e)).foregroundStyle(e == .cambiado ? Color.red : .secondary)
                    if e == .cambiado { Button("Volver a sellar…") { m.resellar(s) } }
                    Button("Quitar…") { m.pedirFirma(.quitarSello(s)) }
                }
                .disabled(m.enCurso != nil)
            }
        }
    }
    private func texto(_ e: EstadoSello) -> String { switch e { case .intacto: return "Sin cambios"; case .cambiado: return "Ha cambiado"; case .falta: return "No está"; case .ilegible: return "No se pudo leer"; case .sinComprobar: return "Sin comprobar" } }

    private var certificado: some View {
        Bloque("Tu certificado") {
            if c.identidad == nil { Button("Crear…") { m.pedirFirma(.crear(nil)) }.disabled(m.enCurso != nil) } else { Button("Borrar…") { m.pedirFirma(.borrar) }.disabled(m.enCurso != nil) }
        } contenido: {
            if let i = c.identidad { FilaEstado(titulo: nombreCertPropio, valor: i.caduca.map { "Vale hasta el \($0.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: enEspanol)))" } ?? "Creado", nota: "Huella: \(i.huella)") }
            else { Text("No tienes. Se crea la primera vez que firmes algo.").foregroundStyle(.secondary) }
            Text("Su clave solo la puede leer el sistema, y cada firma pide la contraseña de un administrador. Así, un programa sin permisos no puede firmar como si fueras tú. No protege si alguien conoce esa contraseña o ya controla el Mac, y no impide que otros programas usen otras firmas.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Pedir y confirmar

func peticionFirma(_ o: OrdenFirma, hayCertificado: Bool) -> Peticion {
    let clave = "macOS te pedirá la contraseña de un administrador. Esta app no la ve."
    func p(_ t: String, _ nombre: String, _ ruta: String, _ pasara: [String], _ boton: String, _ accion: String, peligro: Bool = false) -> Peticion { Peticion(titulo: t, nombre: nombre, ruta: ruta, pasara: pasara, boton: boton, peligro: peligro, accion: accion, orden: .firma(o)) }
    switch o {
    case .leer(let r, let script):
        return p("¿Leer \((r as NSString).lastPathComponent)?", (r as NSString).lastPathComponent, r, ["Está en una carpeta que macOS protege. Puede salir un aviso pidiendo permiso para que esta app la lea.", "Respóndelo enseguida: mientras esté abierto, otros programas que usen esa carpeta pueden quedarse parados.", script ? "Solo se lee para calcular su huella." : "Se lee para ver su firma y su contenido."], "Leer", "Leer")
    case .crear: return p("¿Crear tu certificado «\(nombreCertPropio)»?", nombreCertPropio, "", ["Sirve para firmar tus programas en este Mac. Es distinto del que usa Argos.", "Su clave se guarda donde solo el sistema puede leerla, y no se puede exportar.", "No cambia en qué confía tu Mac.", clave], "Crear", "Crear certificado")
    case .borrar: return p("¿Borrar tu certificado?", nombreCertPropio, "", ["No se puede recuperar. Uno nuevo será distinto, aunque se llame igual.", "Lo que ya firmaste sigue funcionando, pero dejará de salir como «\(firmadoPorTi)».", clave], "Borrar", "Borrar certificado", peligro: true)
    case .firmar(let f):
        var x = p("¿Firmar \(f.nombre) con tu certificado?", f.nombre, f.ruta, ["Se firma una copia y, si todo va bien, sustituye al original. Guardo la versión de antes para poder deshacerlo.", "Conserva su identificador y sus permisos especiales.",
            "macOS puede volver a pedirte una vez los permisos que ya le habías dado, como el micrófono o una carpeta.", "Cuenta desde la próxima vez que lo abras."] + f.avisos + [clave], "Firmar", "Firmar", peligro: !f.avisos.isEmpty)
        x.firma = f.firma; x.tituloExacta = "Identificador y permisos especiales"; x.exacta = [f.id] + f.permisos
        return x
    case .deshacer(let r): return p("¿Deshacer la firma de \(r.nombre)?", r.nombre, r.ruta, ["Vuelve la versión de antes de firmarlo.", "Si lo has cambiado después, no se toca.", clave], "Deshacer", "Deshacer firma")
    case .sellar(let s, let viejo):
        return p(viejo == nil ? "¿Sellar \(s.nombre)?" : "¿Dar por bueno el cambio de \(s.nombre)?", s.nombre, s.ruta, [viejo == nil ? "Se guarda su huella. El archivo no cambia." : "La huella de ahora sustituye a la anterior. Hazlo solo si el cambio es tuyo.", enCarpetaProtegida(s.ruta) ? "Está en una carpeta protegida: solo se comprueba cuando tú pulsas Comprobar." : "Se comprueba solo y te aviso si cambia.", clave], viejo == nil ? "Sellar" : "Volver a sellar", viejo == nil ? "Sellar" : "Volver a sellar", peligro: viejo != nil)
    case .quitarSello(let s): return p("¿Quitar el sello de \(s.nombre)?", s.nombre, s.ruta, ["Ya no te avisaré si cambia. El archivo no se toca.", clave], "Quitar", "Quitar sello", peligro: true)
    }
}

extension Modelo {
    func pedirFirma(_ o: OrdenFirma) {
        guard enCurso == nil else { return }
        // Sin certificado, primero se crea, con su propio permiso.
        if case .firmar(let f) = o, centroFirmar.identidad == nil { peticion = peticionFirma(.crear(f), hayCertificado: false); return }
        peticion = peticionFirma(o, hayCertificado: true)
    }
    func elegirFirma(_ r: String, script: Bool) {
        motor.firmador.fijar(contextoDeFirma())
        if enCarpetaProtegida(r) { peticion = peticionFirma(.leer(r, script: script), hayCertificado: true) } else { centroFirmar.leer(r, script: script) }
    }
    func elegirArchivoFirma(script: Bool) {
        let p = NSOpenPanel()
        p.message = script ? "Elige el script que quieres sellar" : "Elige la app o el programa que quieres firmar"; p.prompt = "Elegir"
        if !script { p.allowedContentTypes = [.application, .unixExecutable, .executable] }
        guard p.runModal() == .OK, let u = p.url else { return }
        elegirFirma(u.path, script: script)
    }
    func comprobarSellos() {
        guard let s = centroFirmar.sellos.first(where: { enCarpetaProtegida($0.ruta) }) else { centroFirmar.comprobarTodo(); return }
        var p = peticionFirma(.leer(s.ruta, script: true), hayCertificado: true)
        p.titulo = "¿Comprobar los scripts sellados?"; p.nombre = ""; p.ruta = ""; p.pasara[0] = "Alguno está en una carpeta que macOS protege. Puede salir un aviso pidiendo permiso para que esta app la lea."
        p.orden = .firma(.leer("", script: true)); p.boton = "Comprobar"
        peticion = p
    }
    func resellar(_ viejo: Sello) {
        DispatchQueue.global(qos: .userInitiated).async {
            let r = prepararSello(viejo.ruta)
            DispatchQueue.main.async { switch r { case .success(let n): self.pedirFirma(.sellar(n, en: viejo.id)); case .failure(let e): self.ultimo = Resultado(ok: false, texto: e.mensaje) } }
        }
    }
    func hacerFirma(_ p: Peticion, _ o: OrdenFirma) {
        if case .leer(let r, let script) = o { if r.isEmpty { centroFirmar.comprobarTodo() } else { centroFirmar.leer(r, script: script) }; return }
        enCurso = "\(p.accion): esperando la contraseña de un administrador en el aviso de macOS…"
        ultimo = nil
        let f = motor.firmador
        f.fijar(contextoDeFirma())
        Self.colaAcciones.async {
            var r: Resultado, id: UUID?
            switch o {
            case .leer: return
            case .crear: r = f.crear()
            case .borrar: r = f.borrar()
            case .firmar(let x): (r, id) = f.firmar(x)
            case .deshacer(let x): r = f.deshacer(x)
            case .sellar(let s, let viejo): r = f.sellar(s, en: viejo)
            case .quitarSello(let s): r = f.quitarSello(s)
            }
            let hay = f.identidad, firmadas = f.firmadas
            DispatchQueue.main.async { [r, id] in
                self.enCurso = nil; self.ultimo = r
                var reg = RegistroAccion(accion: p.accion, objeto: p.nombre, ruta: p.ruta, resultado: r.texto, ok: r.ok); reg.firma = id
                self.motor.registrar(reg)
                let c = self.centroFirmar
                c.identidad = hay; c.firmadas = firmadas
                if case .crear(let siguiente?) = o, hay != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if self.peticion == nil { self.peticion = peticionFirma(.firmar(siguiente), hayCertificado: true) } } }
                if case .firmar(let x) = o { c.leer(x.ruta, script: false) }
                if case .sellar(let s, _) = o, r.ok { c.script = nil; c.estados[s.id] = c.f.sellos.contains { $0.id == s.id } ? .intacto : nil }
                c.tomar()
            }
        }
    }
    func contextoDeFirma() -> ContextoFirma {
        let e = estado
        return ContextoFirma(rojo: { r in
            if let c = e.guardia.coincidencias.first(where: { dentroDe($0.ruta, r) }) { return "coincide con malware conocido (\(c.motivos.first ?? ""))." }
            return e.procesos.first { dentroDe($0.ruta, r) && $0.v.clase == .sospechoso }?.v.motivo
        }, otras: { id in NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id).map(\.path) })
    }
}
