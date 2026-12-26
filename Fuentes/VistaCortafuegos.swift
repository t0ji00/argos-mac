import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class CentroFw: ObservableObject {
    @Published var foto: FotoFw?
    @Published var leyendo = false
    @Published var activas: ReglasActivas?
    @Published var guardado = GuardadoFw()
    @Published var siguen = true
    @Published var borrador: Borrador?
    let fw: Cortafuegos
    init(_ f: Cortafuegos) { fw = f; tomar() }
    func tomar() { guardado = fw.guardado; siguen = fw.siguenPuestas; activas = fw.activas }
    func leer() {
        guard !leyendo else { return }
        leyendo = true
        DispatchQueue.global(qos: .userInitiated).async { let f = leerFw(); DispatchQueue.main.async { self.foto = f; self.leyendo = false; self.tomar() } }
    }
}
struct Borrador: Identifiable { let id = UUID(); var regla = ReglaPf(), original: ReglaPf? }

struct VistaCortafuegos: View {
    @EnvironmentObject var m: Modelo
    @ObservedObject var c: CentroFw
    let q: String
    private let nose = "No se pudo comprobar"
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Hay dos: el de apps, que decide quién puede recibir conexiones, y el de direcciones y puertos (pf), que vale para todos los programas a la vez. Ver no cambia nada. Cada cambio pide tu contraseña en el aviso de macOS; esta app no la ve.")
                    .foregroundStyle(.secondary).padding(16).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
                if let f = c.foto { estado(f); mias(f); apps(f); activas(f) } else { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Leyendo el cortafuegos…") }.padding(16) }
            }
            .padding(18)
        }
        .onAppear { c.leer() }
    }

    private func estado(_ f: FotoFw) -> some View {
        Bloque("Cortafuegos de macOS") {
            Button("Actualizar") { c.leer() }.disabled(c.leyendo)
            Button("Abrir Ajustes") { m.hacer(.ajustes(PanelMac.cortafuegos)) }
        } contenido: {
            FilaEstado(titulo: "Estado", valor: si(f.activo), bien: f.activo)
            FilaEstado(titulo: "Bloquear todas las entradas", valor: si(f.bloqueaTodo), nota: f.bloqueaTodo == true ? "Ya no entra nada, salvo lo esencial. Las reglas que permiten una app no tienen efecto mientras esté activado." : "")
            FilaEstado(titulo: "Modo sigiloso", valor: si(f.sigiloso), nota: "Tu Mac no responde a quien explora la red.")
            FilaEstado(titulo: "Apps firmadas reciben conexiones sin preguntar", valor: si(f.firmadas))
        }
    }

    private func mias(_ f: FotoFw) -> some View {
        let g = c.guardado
        return Bloque("Direcciones y puertos: reglas de esta app") {
            Button("Agregar regla…") { c.borrador = Borrador() }.disabled(f.grupoCargado != true || m.enCurso != nil)
        } contenido: {
            if f.grupoCargado == nil { Text("No se pudo leer /etc/pf.conf, así que no se sabe si estas reglas funcionarían. Agregar está desactivado.").foregroundStyle(.orange) }
            if f.grupoCargado == false { Text("La configuración de este Mac no carga el grupo que usa esta app. No la voy a editar, así que aquí no se pueden agregar reglas.").foregroundStyle(.orange) }
            if !c.siguen {
                HStack { Label("El Mac se reinició y estas reglas ya no están activas.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange); Spacer(); Button("Volver a ponerlas…") { m.pedirFw(.reponer) } }
            }
            if g.reglas.isEmpty { Text("No has agregado ninguna.").foregroundStyle(.secondary) }
            ForEach(g.reglas.filter { coincide(q, $0.direccion, $0.puerto) }) { r in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: r.activa && c.siguen ? "nosign" : "pause.circle").foregroundStyle(r.activa && c.siguen ? Color.red : .secondary).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: enPalabras(r)).fixedSize(horizontal: false, vertical: true)
                        Text(r.activa ? c.siguen ? "Activa" : "Sin efecto desde el reinicio" : "Desactivada").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Editar…") { c.borrador = Borrador(regla: r, original: r) }
                    Button(r.activa ? "Desactivar…" : "Activar…") { var n = r; n.activa.toggle(); m.pedirFw(.cambiar(r, por: n)) }
                    Button("Quitar…") { m.pedirFw(.quitar([r])) }
                }
                .disabled(m.enCurso != nil)
            }
            if !g.reglas.isEmpty {
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Mantener tras reiniciar").fontWeight(.medium)
                        Text(g.mantener ? "Activado. macOS las vuelve a poner al arrancar." : "Desactivado: duran hasta que reinicies el Mac.").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(g.mantener ? "Desactivar…" : "Activar…") { m.pedirFw(.mantener(!g.mantener)) }.disabled(m.enCurso != nil)
                }
            }
            if !g.reglas.isEmpty || !g.apps.isEmpty { Button("Quitar todas las reglas de esta app…") { m.pedirFw(.quitarTodo) }.disabled(m.enCurso != nil) }
            Text("Solo bloquean. Una misma dirección puede servir a varias páginas, así que bloquearla puede afectar a más de una. Un servicio puede cambiar de dirección y dejar sin efecto la regla.").font(.caption).foregroundStyle(.secondary)
        }
        .sheet(item: $c.borrador) { b in FormularioRegla(b: b) { c.borrador = nil; if let x = $0 { m.pedirFw(x) } } }
    }

    private func apps(_ f: FotoFw) -> some View {
        Bloque("Apps: conexiones entrantes") {
            Button("Agregar app…") { m.elegirAppFw() }.disabled(f.apps == nil || m.enCurso != nil)
        } contenido: {
            Text("Decide si otros equipos pueden conectarse a una app. No controla lo que la app envía hacia fuera.").foregroundStyle(.secondary)
            if let l = f.apps {
                let mias = Set(c.guardado.apps.map(\.ruta))
                Text("Con regla: \(l.count). Permitidas: \(l.filter { !$0.bloquea }.count). Bloqueadas: \(l.filter(\.bloquea).count).")
                ForEach(l.filter { coincide(q, $0.ruta) }) { a in
                    HStack(spacing: 10) {
                        Image(systemName: a.bloquea ? "nosign" : "checkmark.circle").foregroundStyle(a.bloquea ? Color.red : .green).accessibilityHidden(true)
                        Celda(texto: a.nombre, sub: a.ruta)
                        Spacer()
                        if mias.contains(a.ruta) {
                            Text("La pusiste aquí").font(.caption).foregroundStyle(.secondary)
                            Button("Dejar como estaba…") { m.pedirFw(.app(a.ruta, c.guardado.apps.first { $0.ruta == a.ruta }?.antes ?? .nada)) }.disabled(m.enCurso != nil)
                        }
                        Text(a.bloquea ? "Bloqueada" : "Permitida").foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
                    }
                }
            } else { Text("\(nose): macOS no devolvió la lista.").foregroundStyle(.orange) }
        }
    }

    private func activas(_ f: FotoFw) -> some View {
        Bloque("Reglas activas de direcciones y puertos") {
            Button("Ver reglas activas…") { m.pedirFw(.verActivas) }.disabled(m.enCurso != nil)
        } contenido: {
            if let a = c.activas {
                Text("Leídas el \(fechaCorta(a.fecha)) El filtro está \(a.encendido.map { $0 ? "encendido" : "apagado" } ?? "en un estado que no se pudo comprobar").").foregroundStyle(.secondary)
                grupo("De esta app", a.mias); grupo("De macOS", a.macOS); grupo("De otros programas o tuyas", a.otras)
            } else { Text("No se sabe: macOS pide tu contraseña para leerlas. Eso no significa que no haya ninguna.").foregroundStyle(.secondary) }
            if !f.otrosArchivos.isEmpty { Text(verbatim: "Hay archivos de reglas de otros programas en /etc/pf.anchors: \(f.otrosArchivos.joined(separator: ", ")).").font(.caption).foregroundStyle(.secondary) }
            if let t = f.configuracion {
                DisclosureGroup("Configuración de macOS (/etc/pf.conf)") {
                    Text(verbatim: t.split(separator: "\n").filter { !$0.hasPrefix("#") }.joined(separator: "\n")).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else { Text("\(nose) la configuración: macOS no dejó leer /etc/pf.conf.").foregroundStyle(.orange) }
        }
    }
    private func grupo(_ t: String, _ l: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(t) (\(l.count))").fontWeight(.medium)
            ForEach(Array(l.enumerated()), id: \.offset) { Text(verbatim: $0.element).font(.caption.monospaced()).textSelection(.enabled) }
        }
    }
    private func si(_ b: Bool?) -> String { b.map { $0 ? "Activado" : "Desactivado" } ?? nose }
}

struct FormularioRegla: View {
    @EstadoLocal private var r: ReglaPf
    @EstadoLocal private var error = ""
    let original: ReglaPf?, cerrar: (CambioFw?) -> Void
    init(b: Borrador, cerrar: @escaping (CambioFw?) -> Void) { _r = EstadoLocal(wrappedValue: b.regla); original = b.original; self.cerrar = cerrar }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(original == nil ? "Agregar regla de bloqueo" : "Editar regla").font(.title3.weight(.semibold))
            Form {
                TextField("Dirección o rango", text: $r.direccion, prompt: Text("203.0.113.5 o 203.0.113.0/24"))
                TextField("Puerto", text: $r.puerto, prompt: Text("443 o 8000:8010"))
                Picker("Sentido", selection: $r.sentido) { ForEach(ReglaPf.Sentido.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Protocolo", selection: $r.proto) { ForEach(ReglaPf.Proto.allCases) { Text($0.rawValue).tag($0) } }
            }
            Text("Deja vacía la dirección o el puerto para que valga cualquiera. En las entradas, el puerto es el de este Mac; en las salidas, el del otro equipo. Afecta a todos los programas.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !error.isEmpty { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancelar") { cerrar(nil) }.keyboardShortcut(.cancelAction)
                Button("Revisar…") {
                    switch revisarRegla(r, EntornoRed()) {
                    case .failure(let f): error = f.mensaje
                    case .success(let v): cerrar(original.map { .cambiar($0, por: v.regla) } ?? .agregar(v.regla))
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 480)
    }
}

// MARK: - Pedir y confirmar

/// Lo que se enseña antes de pedir la contraseña: en palabras y tal como la recibirá macOS.
func peticionFw(_ c: CambioFw, _ e: EntornoRed, _ g: GuardadoFw) -> Result<Peticion, Fallo> {
    let dura = g.mantener ? "Se mantendrá aunque reinicies el Mac." : "Dura hasta que reinicies el Mac.", clave = "macOS te pedirá la contraseña."
    func p(_ t: String, _ nombre: String, _ pasara: [String], _ boton: String, exacta: [String] = [], peligro: Bool = false, avisos: [String] = []) -> Peticion {
        var x = Peticion(titulo: t, nombre: nombre, ruta: "", pasara: pasara + [clave], boton: boton, peligro: peligro, accion: "Cortafuegos", orden: .cortafuegos(c))
        x.etiqueta = "Regla"; x.exacta = exacta
        if !avisos.isEmpty {
            // Lo peligroso se confirma dos veces.
            var primera = x; primera.orden = nil; primera.siguiente = [x]; primera.titulo = "Esta regla puede dejarte sin red"; primera.pasara = avisos + ["Si algo falla, quítala en Protección > Cortafuegos" + (g.mantener ? "." : " o reinicia el Mac.")]; primera.boton = "Continuar"; primera.peligro = true
            return primera
        }
        return x
    }
    func deRegla(_ r: ReglaPf, _ t: String, _ boton: String) -> Result<Peticion, Fallo> {
        revisarRegla(r, e).map { v in
            p(t, enPalabras(v.regla), ["Afecta a todos los programas de este Mac."] + (v.regla.direccion.isEmpty ? [] : ["Otras páginas o servicios que usen esa misma dirección también dejarán de funcionar.", "Las conexiones ya abiertas con esa dirección se cortan."]) + [dura],
              boton, exacta: textoPf(v.regla), peligro: true, avisos: v.avisos)
        }
    }
    switch c {
    case .agregar(let r): return deRegla(r, "¿Agregar esta regla?", "Agregar regla")
    case .cambiar(let v, let n):
        if !n.activa { return .success(p(v.activa ? "¿Desactivar esta regla?" : "¿Cambiar esta regla desactivada?", enPalabras(n), ["Deja de bloquear. Sigue en la lista y puedes volver a activarla."], v.activa ? "Desactivar" : "Cambiar")) }
        return deRegla(n, v.activa ? "¿Cambiar esta regla?" : "¿Activar esta regla?", v.activa ? "Cambiar" : "Activar")
    case .quitar(let r): return .success(p(r.count == 1 ? "¿Quitar esta regla?" : "¿Quitar \(r.count) reglas?", r.map(enPalabras).joined(separator: "\n"), ["Deja de bloquear. Las reglas de macOS y de otros programas no cambian."], "Quitar"))
    case .poner(let r):
        let avisos = r.filter(\.activa).flatMap { x -> [String] in if case .success(let v) = revisarRegla(x, e) { return v.avisos }; return [] }
        return .success(p("¿Volver a poner \(r.count == 1 ? "esta regla" : "estas \(r.count) reglas")?", r.map(enPalabras).joined(separator: "\n"), [dura], "Volver a poner", exacta: r.filter(\.activa).flatMap(textoPf), peligro: true, avisos: Array(Set(avisos)).sorted()))
    case .reponer: return .success(p("¿Volver a poner tus reglas?", g.reglas.filter(\.activa).map(enPalabras).joined(separator: "\n"), [dura], "Volver a poner", exacta: g.reglas.filter(\.activa).flatMap(textoPf), peligro: true))
    case .mantener(let si):
        return .success(p(si ? "¿Mantener tus reglas tras reiniciar?" : "¿Dejar de mantenerlas tras reiniciar?", "", si ? ["Se crea un servicio del sistema que vuelve a poner solo estas reglas al arrancar y termina.", "Si una regla te dejara sin red, reiniciar ya no la quitaría: tendrías que quitarla aquí.", "Archivos: \(archivoPf) y \(plistPf)"]
                                 : ["Se borra el servicio del sistema. Las reglas siguen activas hasta que reinicies."], si ? "Mantener" : "Dejar de mantener", peligro: si))
    case .quitarTodo: return .success(p("¿Quitar todas las reglas de esta app?", "\(g.reglas.count) de direcciones y puertos, y \(g.apps.count) de apps", ["Las de apps vuelven a como estaban antes de cambiarlas aquí.", "Las reglas de macOS y de otros programas no cambian."], "Quitar todas"))
    case .verActivas: return .success(p("¿Leer las reglas activas?", "", ["Solo lee. No cambia nada."], "Leer"))
    case .app(let ruta, let a):
        let n = (ruta as NSString).lastPathComponent
        var x = p(a == .nada ? "¿Quitar la regla de \(n)?" : a == .bloquear ? "¿Bloquear las conexiones que llegan a \(n)?" : "¿Permitir las conexiones que llegan a \(n)?", n,
                  [a == .nada ? "macOS decidirá por su cuenta si recibe conexiones." : a == .bloquear ? "Otros equipos no podrán conectarse a esta app. Lo que la app envía hacia fuera sigue igual." : "Otros equipos podrán conectarse a esta app si está abierta."], a == .nada ? "Quitar regla" : a == .bloquear ? "Bloquear" : "Permitir", peligro: a == .permitir)
        x.ruta = ruta; x.etiqueta = "Programa"
        return .success(x)
    }
}

extension Modelo {
    func pedirFw(_ c: CambioFw) {
        guard enCurso == nil else { return }
        let g = motor.cortafuegos.guardado
        DispatchQueue.global(qos: .userInitiated).async {
            let r = peticionFw(c, leerEntorno(), g), carga = FileManager.default.contents(atPath: "/etc/pf.conf").map { cargaGrupo(String(decoding: $0, as: UTF8.self)) } ?? false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {  // deja que se cierre antes la hoja del formulario
                if case .agregar = c, !carga { self.ultimo = Resultado(ok: false, texto: "La configuración de este Mac no carga el grupo de reglas de esta app, así que no se puede agregar."); return }
                switch r { case .success(let p): self.peticion = p; case .failure(let f): self.ultimo = Resultado(ok: false, texto: f.mensaje) }
            }
        }
    }
    func elegirAppFw() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications"); p.allowedContentTypes = [.application, .unixExecutable]; p.message = "Elige la app"; p.prompt = "Elegir"
        guard p.runModal() == .OK, let u = p.url else { return }
        switch rutaParaFw(u.path) {
        case .failure(let f): ultimo = Resultado(ok: false, texto: f.mensaje)
        case .success(let ruta):
            let a = NSAlert(), hay = centroFw.foto?.apps?.first { $0.ruta == ruta }
            a.messageText = "¿Qué quieres hacer con \((ruta as NSString).lastPathComponent)?"
            a.informativeText = (hay.map { "Ahora está \($0.bloquea ? "bloqueada" : "permitida"). " } ?? "Ahora no tiene regla. ") + "Solo afecta a las conexiones que llegan a la app. Antes de cambiar nada podrás confirmarlo."
            for t in ["Cancelar", "Bloquear entradas…", "Permitir entradas…"] { a.addButton(withTitle: t) }
            switch a.runModal() {
            case .alertSecondButtonReturn: pedirFw(.app(ruta, .bloquear))
            case .alertThirdButtonReturn: pedirFw(.app(ruta, .permitir))
            default: break
            }
        }
    }
}
