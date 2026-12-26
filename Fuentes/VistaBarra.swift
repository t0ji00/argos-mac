import SwiftUI

/// Lo que sale al pulsar en la barra de menús.
struct PanelBarra: View {
    @EnvironmentObject var m: Modelo
    @ObservedObject var c: CentroRend
    @ObservedObject var s: SegundoPlano
    var conVentana = true, alPasar: () -> Void = {}
    let alIr: (Seccion?, String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { alIr(.resumen, nil) } label: {
                HStack(spacing: 8) {
                    Image(nsImage: m.pendientes.isEmpty ? Logo.deBarra : Logo.deBarraConAviso).accessibilityHidden(true)
                    Text(m.pendientes.isEmpty ? "Nada que revisar" : "Por revisar: \(m.pendientes.count)").fontWeight(.semibold)
                    Spacer()
                    Text("\(m.estado.conexiones.count) conexiones").font(.caption).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Divider()
            if let x = c.foto.muestra {
                ForEach(Recurso.allCases) { r in fila(r, x) }
                let p = porPrograma(m.estado.procesos, x).filter { $0.cpu > 0 }.sorted { ($0.cpu, $1.id) > ($1.cpu, $0.id) }.prefix(3)
                Divider()
                tabla("Los que más consumen", Array(p), x, copias: true, vacio: "Ninguno ahora mismo.")
                let y = porProyecto(m.estado, x).filter { $0.procesos > 0 }.sorted { $0.cpu > $1.cpu }.prefix(4) + [propio(m.estado, x)]
                Divider()
                tabla("Por proyecto", Array(y), x, vacio: "").help(ayudaPropio)
                Text("CPU: % del Mac entero. Entre paréntesis, cuántos procesos suma.").font(.caption2).foregroundStyle(.secondary)
            } else { Text("Haciendo la primera lectura…").foregroundStyle(.secondary) }
            Divider()
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Button { alIr(nil, nil) } label: { rotulo("Abrir Argos", "macwindow") }.buttonStyle(.borderedProminent)
                    Button { alIr(.rendimiento, nil) } label: { rotulo("Rendimiento", "speedometer") }
                }
                GridRow {
                    Button { m.motor.revisarAhora() } label: { rotulo("Revisar ahora", "arrow.clockwise") }
                    Button(action: alPasar) { rotulo(conVentana ? "Pasar a segundo plano" : "Ya en segundo plano", conVentana ? "menubar.arrow.up.rectangle" : "checkmark") }.disabled(!conVentana)
                        .help("Cierra la ventana y sigue vigilando desde la barra de menús.")
                }
            }.controlSize(.regular)
            Toggle(isOn: $s.activado) { Text("Usar en segundo plano al cerrar la ventana").frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch)
            Divider()
            // Aparte y a todo lo ancho: es lo único que deja de vigilar.
            Button { NSApp.terminate(nil) } label: { rotulo("Salir y dejar de vigilar", "power") }.controlSize(.regular).help("Cierra Argos del todo. No es lo mismo que pasar a segundo plano.")
        }
        .controlSize(.small)
        .padding(14).frame(width: 370)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func rotulo(_ t: String, _ icono: String) -> some View {
        HStack(spacing: 5) { Image(systemName: icono).accessibilityHidden(true); Text(t).lineLimit(1).fixedSize() }.font(.callout).frame(maxWidth: .infinity)
    }
    private func fila(_ r: Recurso, _ x: Muestra) -> some View {
        Button { alIr(.rendimiento, r.rawValue) } label: {
            HStack(spacing: 8) {
                Image(systemName: r.icono).foregroundStyle(Color.accentColor).frame(width: 18).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(r.rawValue).foregroundStyle(.secondary)
                        Text(r == .ram ? enPorcentaje(x.ram?.porcentaje) + (x.ram.map { ", presión \($0.textoPresion)" } ?? "") : r.valor(x)).fontWeight(.semibold).monospacedDigit()
                    }
                    Text(r.detalle(x)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                .lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                MiniGrafica(tramos: series(r, x).map { c.foto.historial.tramos($0, .cinco, ahora: x.fecha.timeIntervalSince1970) }, tope: tope(r, x), ahora: x.fecha.timeIntervalSince1970).frame(width: 78, height: 26)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityHint("Abre su detalle en Rendimiento")
    }
    private func series(_ r: Recurso, _ x: Muestra) -> [Serie] {
        switch r {
        case .cpu: return [.cpu]
        case .gpu: return [.gpu]
        case .temp: return [x.temp.cpu == nil ? .termico : .tempCPU]
        case .ram: return [.ram]
        case .disco: return [.lee, .escribe]
        case .red: return [.baja, .sube]
        case .energia: return [.vatios]
        }
    }
    private func tope(_ r: Recurso, _ x: Muestra) -> (Double?, Double) { r == .cpu || r == .gpu || r == .ram ? (100, 1) : r == .disco ? (nil, 1e6) : r == .red ? (nil, 1e5) : r == .temp ? (x.temp.cpu == nil ? 3 : 110, 1) : (nil, 10) }

    /// Fijos, para que las columnas de las dos tablas caigan en el mismo sitio.
    private let anchos: [CGFloat] = [44, 44, 58]
    private func cifra(_ t: String, _ i: Int) -> some View { Text(t).lineLimit(1).minimumScaleFactor(0.8).frame(width: anchos[i], alignment: .trailing) }
    private func tabla(_ titulo: String, _ p: [Consumo], _ x: Muestra, copias: Bool = false, vacio: String) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow {
                Text(titulo).fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(.leading)
                ForEach(Array(zip(["CPU", "GPU", "RAM"], anchos)), id: \.0) { t, a in Text(t).font(.caption).foregroundStyle(.secondary).frame(width: a, alignment: .trailing) }
            }
            if p.isEmpty { Text(vacio).font(.caption).foregroundStyle(.secondary) }
            ForEach(p) { y in
                GridRow {
                    Text(verbatim: copias ? y.conCopias : y.nombre).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                    cifra(y.sinCPU ? "–" : enDelMac(y.cpu), 0); cifra(x.hayGpuPid ? enPorcentaje(y.gpu) : "–", 1); cifra(y.procesos == 0 ? "–" : enMB(y.mb), 2)
                }.monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct MiniGrafica: View {
    let tramos: [[[(t: Double, v: Double)]]], tope: (Double?, Double), ahora: Double
    var body: some View {
        let techo = tope.0 ?? topeRedondo(tramos.flatMap { $0.flatMap { $0.map(\.v) } }.max() ?? 0, minimo: tope.1)
        Canvas { c, s in
            c.stroke(Path(roundedRect: CGRect(origin: .zero, size: s).insetBy(dx: 0.5, dy: 0.5), cornerRadius: 3), with: .color(.primary.opacity(0.18)), lineWidth: 1)
            c.clip(to: Path(CGRect(origin: .zero, size: s)))
            for (i, serie) in tramos.enumerated() { for t in serie where !t.isEmpty {
                let ps = t.map { CGPoint(x: s.width * (1 - (ahora - $0.t) / 300), y: 2 + (s.height - 4) * (1 - min(1, max(0, $0.v / techo)))) }
                if ps.count == 1 { c.fill(Path(ellipseIn: CGRect(x: ps[0].x - 1.5, y: ps[0].y - 1.5, width: 3, height: 3)), with: .color(i == 0 ? .accentColor : .primary)); continue }
                var p = Path(); p.addLines(ps)
                c.stroke(p, with: .color(i == 0 ? .accentColor : .primary), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round, dash: i == 0 ? [] : [3, 3]))
            } }
        }
        .accessibilityHidden(true)
    }
}

struct AjustesBarraVista: View {
    @ObservedObject var c: CentroBarra
    var conMuesca = NSScreen.screens.contains { $0.safeAreaInsets.top > 0 }
    private var ejemplo: NSImage {
        let v = ValoresBarra(cpu: 47, temp: 71, gpu: 38, ram: 69, lee: 12e6, escribe: 3.4e6, libre: 221e9, baja: 2.1e6, sube: 310e3, bateria: 68, termico: 0)
        let h = Dictionary(uniqueKeysWithValues: DatoBarra.allCases.map { d in (d, (0..<DibujoBarra.puntos).map { i -> Double? in (v.grafica(d) ?? 0) * (0.6 + 0.4 * sin(Double(i) / 2)) }) })
        let d = DibujoBarra(a: c.ajustes)
        return d.conEscudo(d.contenido(v, h), aviso: false)
    }
    var body: some View {
        let ancho = DibujoBarra(a: c.ajustes).ancho
        Form {
            Section {
                Toggle("Mostrar el consumo junto al escudo", isOn: Binding(get: { !c.ajustes.soloEscudo }, set: { c.ajustes.soloEscudo = !$0 }))
                if !c.ajustes.datos.isEmpty {
                    HStack { Text("Ejemplo"); Spacer(); Image(nsImage: ejemplo).renderingMode(.template).accessibilityLabel("Ejemplo de la barra") }
                    if !c.ocultos.isEmpty {
                        Label("Ahora no caben: " + c.ocultos.map(\.nombre).joined(separator: ", ") + ". Volverán solos cuando haya sitio.", systemImage: "exclamationmark.triangle").font(.callout)
                    } else if esAnchaParaLaBarra(ancho, conMuesca: conMuesca) {
                        Label("Ocupa mucho. " + (conMuesca ? "Este Mac tiene muesca y " : "") + "puede que no quepa. Quita algún dato" + (c.ajustes.dosLineas ? "" : " o usa dos líneas") + (c.ajustes.grafica ? " o quita las minigráficas." : "."), systemImage: "exclamationmark.triangle").font(.callout)
                    }
                }
            } footer: { Text(conMuesca ? "El escudo y las cifras son un solo botón. Si no cabe junto a la muesca, se quitan cifras empezando por la última. Puedes moverlo arrastrando con la tecla ⌘." : "El escudo y las cifras son un solo botón. Si macOS lo esconde por falta de sitio, quita algún dato. Puedes moverlo arrastrando con la tecla ⌘.").foregroundStyle(.secondary) }
            if !c.ajustes.soloEscudo {
                Section("Datos y orden") {
                    ForEach(c.ajustes.orden) { d in
                        HStack {
                            Toggle(d.nombre, isOn: Binding(get: { c.ajustes.activos.contains(d) }, set: { if $0 { c.ajustes.activos.insert(d) } else { c.ajustes.activos.remove(d) } })).toggleStyle(.checkbox)
                            Spacer()
                            Button { c.ajustes.mover(d, -1) } label: { Image(systemName: "chevron.up") }.disabled(c.ajustes.orden.first == d).accessibilityLabel("Subir \(d.nombre)")
                            Button { c.ajustes.mover(d, 1) } label: { Image(systemName: "chevron.down") }.disabled(c.ajustes.orden.last == d).accessibilityLabel("Bajar \(d.nombre)")
                        }.buttonStyle(.borderless)
                    }
                }
                Section {
                    Picker("Tamaño", selection: $c.ajustes.dosLineas) { Text("Compacto, en dos líneas").tag(true); Text("En una línea").tag(false) }
                    Picker("Formato", selection: $c.ajustes.grafica) { Text("Solo números").tag(false); Text("Números y minigráfica").tag(true) }
                    Picker("Actualizar cada", selection: $c.ajustes.segundos) { ForEach(AjustesBarra.frecuencias, id: \.self) { Text("\($0) segundos").tag($0) } }
                } footer: {
                    Text("El procesador va de 0 a 100 % del Mac entero. TEMP es la media del procesador en °C: sale de sensores que Apple no documenta y puede faltar tras una actualización. Un triángulo junto a RAM avisa de presión alta; relleno, crítica. La red, el espacio libre y la batería cambian cada 30 segundos, para gastar poco. En modo de bajo consumo se actualiza cada 10 segundos, y se para con la pantalla apagada.").foregroundStyle(.secondary)
                }
                Section { Button("Restaurar los valores originales") { c.ajustes = AjustesBarra() }.disabled(c.ajustes == AjustesBarra()) }
            }
        }
        .formStyle(.grouped)
    }
}
