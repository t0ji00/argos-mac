import Foundation
import SwiftUI

// Cuánto ha bajado y subido cada programa, por día. Solo cantidades: ni direcciones ni contenido.

struct Bytes: Codable, Equatable {
    var baja = 0.0, sube = 0.0
    var total: Double { baja + sube }
    static func + (a: Bytes, b: Bytes) -> Bytes { Bytes(baja: a.baja + b.baja, sube: a.sube + b.sube) }
}
enum TramoRed: Int, CaseIterable, Identifiable {
    case hoy = 1, semana = 7, mes = 30
    var id: Int { rawValue }
    var nombre: String { self == .hoy ? "Hoy" : "\(rawValue) días" }
}
struct FilaTrafico: Identifiable { var id: String { nombre }; let nombre: String, b: Bytes }

struct Trafico: Codable, Equatable {
    static let topeDias = 35, topeProgramas = 120, otros = "Otros programas", sinNombre = "Procesos ya cerrados"
    struct Dia: Codable, Equatable { var programas: [String: Bytes] = [:], proyectos: [String: Bytes] = [:], medido = 0.0 }
    var desde: Date?, dias: [String: Dia] = [:]

    /// `d`: bytes de cada proceso desde la lectura anterior.
    mutating func sumar(_ d: [Int: Bytes], segundos: Double, nombres: [Int: String], proyectos: [Int: String], ahora: Date) {
        guard segundos > 0 else { return }
        if desde == nil { desde = ahora }
        let k = claveDia(ahora)
        var x = dias[k] ?? Dia()
        x.medido += segundos
        for (pid, b) in d where b.total > 0 && b.baja >= 0 && b.sube >= 0 {
            x.programas[nombres[pid] ?? Self.sinNombre, default: Bytes()] = x.programas[nombres[pid] ?? Self.sinNombre, default: Bytes()] + b
            if let p = proyectos[pid] { x.proyectos[p, default: Bytes()] = x.proyectos[p, default: Bytes()] + b }
        }
        if x.programas.count > Self.topeProgramas {
            for (n, b) in x.programas.filter({ $0.key != Self.otros }).sorted(by: { ($0.value.total, $1.key) > ($1.value.total, $0.key) }).dropFirst(Self.topeProgramas - 20) {
                x.programas[n] = nil; x.programas[Self.otros, default: Bytes()] = x.programas[Self.otros, default: Bytes()] + b
            }
        }
        dias[k] = x
        if dias.count > Self.topeDias { for v in dias.keys.sorted().dropLast(Self.topeDias) { dias[v] = nil } }
    }
    static func claves(_ n: Int, _ ahora: Date) -> [String] { (0..<n).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: ahora).map(claveDia) } }
    private func filas(_ t: TramoRed, _ ahora: Date, _ k: KeyPath<Dia, [String: Bytes]>) -> [FilaTrafico] {
        Self.claves(t.rawValue, ahora).compactMap { dias[$0] }.reduce(into: [String: Bytes]()) { r, d in r.merge(d[keyPath: k]) { $0 + $1 } }
            .map { FilaTrafico(nombre: $0.key, b: $0.value) }.sorted { ($0.b.total, $1.nombre) > ($1.b.total, $0.nombre) }
    }
    func programas(_ t: TramoRed, _ ahora: Date = Date()) -> [FilaTrafico] { filas(t, ahora, \.programas) }
    func proyectos(_ t: TramoRed, _ ahora: Date = Date()) -> [FilaTrafico] { filas(t, ahora, \.proyectos) }
    func total(_ clave: String) -> Bytes { dias[clave]?.programas.values.reduce(Bytes(), +) ?? Bytes() }
    func medido(_ t: TramoRed, _ ahora: Date = Date()) -> Double { Self.claves(t.rawValue, ahora).reduce(0) { $0 + (dias[$1]?.medido ?? 0) } }
}

/// Guarda como mucho 35 días. Vive en la cola de Motor.
final class LibroTrafico {
    private(set) var t = Trafico()
    private let archivo: URL
    private var sucio = false
    init(carpeta: URL) { archivo = carpeta.appendingPathComponent("red-por-dia.json") }
    func cargar() {
        guard let d = try? Data(contentsOf: archivo), d.count < 5_000_000 else { return }
        if let x = try? JSONDecoder().decode(Trafico.self, from: d) { t = x } else { try? FileManager.default.moveItem(at: archivo, to: archivo.appendingPathExtension("dañado")) }
    }
    func sumar(_ d: [Int: Bytes], segundos: Double, _ e: Estado, ahora: Date = Date()) {
        t.sumar(d, segundos: segundos, nombres: Dictionary(e.procesos.lazy.filter { d[$0.pid] != nil }.map { ($0.pid, $0.nombre) }, uniquingKeysWith: { a, _ in a }), proyectos: e.inventario.deProyecto, ahora: ahora)
        sucio = true
    }
    func guardar() {
        guard sucio, let d = try? JSONEncoder().encode(t) else { return }
        do { try d.write(to: archivo, options: .atomic); chmod(archivo.path, 0o600); sucio = false } catch {}
    }
}

struct BloqueTrafico: View {
    @EnvironmentObject var m: Modelo
    let t: Trafico
    var ahora = Date()
    @EstadoLocal var tramo = TramoRed.hoy
    @EstadoLocal private var porProyecto = false
    var body: some View {
        let filas = porProyecto ? t.proyectos(tramo, ahora) : t.programas(tramo, ahora), suma = Trafico.claves(tramo.rawValue, ahora).map(t.total).reduce(Bytes(), +)
        Bloque("Consumo de internet") {
            HStack {
                Picker("Ver por", selection: $porProyecto) { Text("Programas").tag(false); Text("Proyectos").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Picker("Periodo", selection: $tramo) { ForEach(TramoRed.allCases) { Text($0.nombre).tag($0) } }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        } contenido: {
            Text("↓ \(enBytes(suma.baja))   ↑ \(enBytes(suma.sube))").font(.title2.weight(.semibold)).monospacedDigit().accessibilityLabel("Bajada \(enBytes(suma.baja)), subida \(enBytes(suma.sube))")
            if tramo != .hoy { GraficaDias(dias: Trafico.claves(tramo.rawValue, ahora).map { ($0, t.dias[$0] == nil ? nil : t.total($0)) }) }
            if filas.isEmpty { Text(porProyecto ? "Ningún proyecto ha usado internet en este periodo." : "Todavía no hay datos de este periodo.").foregroundStyle(.secondary) } else {
                Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 6) {
                    GridRow {
                        Text(porProyecto ? "Proyecto" : "Programa").frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(.leading)
                        Text("Baja"); Text("Sube")
                    }.font(.caption).foregroundStyle(.secondary)
                    ForEach(filas.prefix(12)) { f in
                        GridRow { Text(verbatim: f.nombre).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading); Text(enBytes(f.b.baja)); Text(enBytes(f.b.sube)) }.monospacedDigit()
                    }
                }
                if filas.count > 12 { Text("Y \(filas.count - 12) más.").font(.caption).foregroundStyle(.secondary) }
            }
            Text(nota).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var nota: String {
        guard let d = t.desde else { return "Se empieza a medir ahora. Solo se guardan cantidades por programa, no direcciones ni contenido." }
        return "Se mide desde el \(d.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: enEspanol))). En este periodo se ha medido durante \(enDuracion(t.medido(tramo, ahora))): lo que pasó con Argos cerrado o el Mac dormido no cuenta. Es un mínimo, porque las conexiones muy breves pueden escaparse. Solo se guardan cantidades por programa, durante \(Trafico.topeDias) días; no direcciones ni contenido."
    }
}

/// Una barra por día: lo que baja y, encima, lo que sube. Un día sin medir queda vacío, no a cero.
struct GraficaDias: View {
    let dias: [(String, Bytes?)]
    var body: some View {
        let techo = topeRedondo(dias.compactMap { $0.1?.total }.max() ?? 0, minimo: 1e6)
        VStack(alignment: .leading, spacing: 4) {
            Text("Máximo de la escala: \(enBytes(techo)) al día").font(.caption2).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: dias.count > 10 ? 3 : 10) {
                ForEach(dias, id: \.0) { k, b in
                    VStack(spacing: 1) {
                        Spacer(minLength: 0)
                        if let b {
                            Rectangle().fill(Color.primary.opacity(0.55)).frame(height: 90 * b.sube / techo)
                            Rectangle().fill(Color.accentColor).frame(height: max(1, 90 * b.baja / techo))
                        }
                    }
                    .frame(maxWidth: .infinity).frame(height: 94).background(Color.primary.opacity(0.05))
                    .help(b.map { "\(corta(k)): ↓ \(enBytes($0.baja)) ↑ \(enBytes($0.sube))" } ?? "\(corta(k)): sin medir")
                    .accessibilityElement(children: .ignore).accessibilityLabel(corta(k)).accessibilityValue(b.map { "Bajada \(enBytes($0.baja)), subida \(enBytes($0.sube))" } ?? "Sin medir")
                }
            }
            HStack { Text(corta(dias.first?.0 ?? "")); Spacer(); Text("Hoy") }.font(.caption2).foregroundStyle(.secondary)
            HStack(spacing: 14) {
                HStack(spacing: 5) { Rectangle().fill(Color.accentColor).frame(width: 9, height: 9); Text("Bajada") }
                HStack(spacing: 5) { Rectangle().fill(Color.primary.opacity(0.55)).frame(width: 9, height: 9); Text("Subida") }
            }.font(.caption).foregroundStyle(.secondary)
        }
    }
    private func corta(_ k: String) -> String { let p = k.split(separator: "-"); return p.count == 3 ? "\(Int(p[2]) ?? 0)/\(Int(p[1]) ?? 0)" : k }
}
