import SwiftUI

/// Pantalla principal: estado, cifras, recomendaciones, protecciones y últimos cambios.
struct VistaPanel: View {
    @EnvironmentObject var m: Modelo
    @EstadoLocal private var todas = false
    @EstadoLocal private var verReconocidos = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                estado
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 12)], spacing: 12) {
                    let e = m.estado
                    Tarjeta("Conexiones entrantes", e.conexiones.filter(\.entrante).count, "arrow.down.left", .conexiones, "Entrantes")
                    Tarjeta("Conexiones salientes", e.conexiones.filter { !$0.entrante }.count, "arrow.up.right", .conexiones, "Salientes")
                    Tarjeta("Puertos abiertos a la red", e.puertos.filter(\.expuesto).count, "network", .puertos, "Abiertos a la red")
                    Tarjeta("Procesos en marcha", e.procesos.count, "cpu", .procesos, nil)
                    Tarjeta("Agentes de IA", e.agentes.count, Seccion.agentes.icono, .agentes, nil)
                    Tarjeta("Alertas de protección", e.guardia.coincidencias.count + e.guardia.malas.count + e.guardia.incidentes.filter { !$0.pedido }.count, Seccion.proteccion.icono, .proteccion, nil)
                    Tarjeta("Inicio automático", e.inicio.count, "power", .inicio, nil)
                    Tarjeta("Cookies de rastreo", e.cookies.filter(\.rastreo).count, "globe", .cookies, "De rastreo")
                    Tarjeta("Extensiones", e.extensiones.count, "puzzlepiece.extension", .extensiones, nil)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 14) { colores.frame(minWidth: 500); memoria.frame(minWidth: 300) }
                    VStack(spacing: 14) { colores; memoria }
                }
                ResumenRendimiento(c: m.rend)
                recomendaciones
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 14) { protecciones.frame(minWidth: 330); cambios.frame(minWidth: 330) }
                    VStack(spacing: 14) { protecciones; cambios }
                }
                if !m.reconocidas.isEmpty {
                    Bloque("Reconocidos por ti") {
                        Button(verReconocidos ? "Ocultar" : "Ver \(m.reconocidas.count)") { verReconocidos.toggle() }
                    } contenido: {
                        if verReconocidos { lista(m.reconocidas, reconocida: true) }
                    }
                }
                Bloque("Argos") { EmptyView() } contenido: {
                    ConmutadorArranque()
                    Text("Observa y avisa. No actúa por su cuenta: solo cierra, pausa o pone en cuarentena algo si se lo pides y lo confirmas. No sustituye a un antivirus. Con la ventana a la vista revisa cada 5 segundos, y cada 10 como mucho si está cerrada, así que una conexión más breve puede escaparse. Al cerrar la ventana sigue vigilando desde la barra de menús.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(18)
        }
    }

    private var estado: some View {
        let peor = m.pendientes.map(\.nivel).min()
        return HStack(alignment: .top, spacing: 14) {
            Image(nsImage: Logo.grande).resizable().interpolation(.high).frame(width: 58, height: 58).padding(-5).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Image(systemName: peor == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").font(.title2)
                        .foregroundStyle(peor == .alta ? Color.red : peor == .media ? .orange : .accentColor).accessibilityHidden(true)
                    Text(fraseEstado(m.pendientes, revisado: m.estado.actualizado != nil)).font(.title2.weight(.semibold))
                }
                if m.estado.redParcial { Text(notaRedParcial).foregroundStyle(.secondary) }
                if !m.estado.navegadoresSinLeer.isEmpty { Text(notaSinLeer(m.estado.navegadoresSinLeer)).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
    }

    private var colores: some View {
        let e = m.estado
        let filas: [(String, Seccion, [Clase: Int])] = [
            ("Procesos", .procesos, contar(e.procesos)), ("Puertos", .puertos, contar(e.puertos)), ("Conexiones", .conexiones, contar(e.conexiones)),
            ("Inicio automático", .inicio, contar(e.inicio)), ("Extensiones", .extensiones, contar(e.extensiones)), ("Cookies", .cookies, contar(e.cookies))]
        return Bloque("Recuento por color") { EmptyView() } contenido: {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                GridRow {
                    Text("")
                    ForEach(Clase.enOrden) { c in
                        HStack(spacing: 5) { Punto(clase: c); Text(c.texto).font(.caption).lineLimit(1).fixedSize() }.help(c.explicacion)
                    }
                }
                ForEach(filas, id: \.0) { f in
                    GridRow {
                        Text(f.0).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                        ForEach(Clase.enOrden) { c in
                            let n = f.2[c] ?? 0
                            Button("\(n)") { m.recorrido.ir(f.1, color: c) }.buttonStyle(.link).monospacedDigit().disabled(n == 0)
                                .accessibilityLabel("\(f.0), \(c.texto): \(n)")
                        }
                    }
                }
            }
            Text("Puedes cambiar el color de cada elemento en su sección. Marcar no bloquea ni cierra nada; para eso están las acciones del botón ⋯.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var memoria: some View {
        Bloque("Memoria") {
            Button("Ver procesos") { m.recorrido.ir(.procesos) }
        } contenido: {
            if let x = m.estado.memoria {
                ProgressView(value: min(x.usada, x.total), total: x.total).accessibilityLabel("Memoria usada")
                Text(x.frase)
            } else { Text("Comprobando…").foregroundStyle(.secondary) }
            ForEach(m.estado.procesos.sorted { $0.mb > $1.mb }.prefix(5)) { p in
                HStack(spacing: 6) {
                    Punto(clase: p.v.clase)
                    Text(verbatim: p.nombre).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(p.textoMemoria).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                }
                .help(p.v.clase.texto + ". " + p.v.motivo)
            }
        }
    }

    private var recomendaciones: some View {
        let r = m.recomendaciones
        return Bloque("Para revisar y recomendaciones") {
            if r.count > 5 { Button(todas ? "Ver menos" : "Ver todas (\(r.count))") { todas.toggle() } }
        } contenido: {
            if r.isEmpty {
                Text(m.estado.actualizado == nil ? "Haciendo la primera revisión…" : "No hay recomendaciones ahora mismo.").foregroundStyle(.secondary)
            }
            lista(todas ? r : Array(r.prefix(5)), reconocida: false)
        }
    }

    private func lista(_ r: [Recomendacion], reconocida: Bool) -> some View {
        ForEach(r) { x in
            FilaRecomendacion(r: x, reconocida: reconocida)
            if x.id != r.last?.id { Divider() }
        }
    }

    private var protecciones: some View {
        Bloque("Protecciones del Mac") { EmptyView() } contenido: {
            if m.estado.protecciones.isEmpty { Text("Comprobando…").foregroundStyle(.secondary) }
            ForEach(m.estado.protecciones) { p in
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: p.activo == true ? "checkmark.circle" : p.activo == false ? "xmark.circle" : "questionmark.circle")
                        .foregroundStyle(p.activo == true ? Color.green : p.activo == false ? .red : .secondary).accessibilityHidden(true)
                    Text(p.nombre)
                    Spacer()
                    Text(p.activo == true ? "Activado" : p.activo == false ? "Desactivado" : "No se pudo comprobar").foregroundStyle(.secondary)
                }
            }
        }
    }

    private var cambios: some View {
        Bloque("Últimos cambios") {
            Button("Ver historial") { m.recorrido.ir(.historial) }
        } contenido: {
            if m.eventos.isEmpty { Text("Sin cambios desde la primera revisión.").foregroundStyle(.secondary) }
            ForEach(m.eventos.prefix(5)) { e in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(e.fecha.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(enEspanol))).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                    Text(verbatim: e.titulo).lineLimit(1).truncationMode(.middle).help(e.titulo)
                }
            }
        }
    }
}

struct Tarjeta: View {
    @EnvironmentObject var m: Modelo
    let titulo: String, cantidad: Int, icono: String, seccion: Seccion, filtro: String?
    init(_ t: String, _ n: Int, _ i: String, _ s: Seccion, _ f: String?) { titulo = t; cantidad = n; icono = i; seccion = s; filtro = f }
    var body: some View {
        Button { m.recorrido.ir(seccion, filtro: filtro) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: icono).foregroundStyle(Color.accentColor)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                }
                .frame(height: 18)
                Text(m.estado.actualizado == nil ? "…" : "\(cantidad)").font(.title.weight(.semibold)).monospacedDigit()
                Text(titulo).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()).modifier(Panel())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(titulo): \(cantidad). Ver detalle")
    }
}

struct Bloque<B: View, C: View>: View {
    let titulo: String, boton: B, contenido: C
    init(_ t: String, @ViewBuilder boton: () -> B, @ViewBuilder contenido: () -> C) { titulo = t; self.boton = boton(); self.contenido = contenido() }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text(titulo).font(.headline).accessibilityAddTraits(.isHeader); Spacer(); boton }
            contenido
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).modifier(Panel())
    }
}

struct FilaRecomendacion: View {
    @EnvironmentObject var m: Modelo
    let r: Recomendacion, reconocida: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(r.nivel.texto).fontWeight(.semibold).frame(width: 46, alignment: .leading)
                .foregroundStyle(r.nivel == .alta ? Color.red : r.nivel == .media ? .orange : .secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(r.hacer).fontWeight(.medium)
                Text(verbatim: r.porque).foregroundStyle(.secondary)
                if !r.detalle.isEmpty {
                    Text(verbatim: r.detalle).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(3).truncationMode(.middle).textSelection(.enabled)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 8) {
                    accion
                    if !r.clave.isEmpty { BotonAcciones(entradas: { entradasDeAsunto(r.clave, m.estado) }) }
                }
                Button(reconocida ? "Volver a mostrar" : "Lo reconozco") { m.motor.ignorar(r.id, !reconocida) }.buttonStyle(.link)
            }
            .fixedSize()
        }
    }

    @ViewBuilder private var accion: some View {
        switch r.accion {
        case .seccion(let s, let f): Button("Ver \(s.rawValue.lowercased())") { m.recorrido.ir(s, filtro: f) }
        case .ajustesMac(let u): Button("Abrir Ajustes del Sistema") { if let u = URL(string: u) { NSWorkspace.shared.open(u) } }
        case .ajustesApp: BotonAjustes { Text("Abrir ajustes de la app") }
        case nil: EmptyView()
        }
    }
}
