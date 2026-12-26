import Foundation
import IOKit

// Grados de los sensores internos (SMC), solo lectura y sin administrador. Apple no los documenta: si faltan o cambian, no hay cifra y queda el estado térmico, que sí es oficial.

struct GrupoTemp: Equatable {
    var media: Double, maximo: Double, sensores: Int
    /// Un sensor apagado da 0, y uno ausente puede dar cualquier cosa: esos no cuentan.
    init?(_ x: [Double], valido: ClosedRange<Double> = 5...125) {
        let v = x.filter { $0.isFinite && valido.contains($0) }
        guard !v.isEmpty else { return nil }
        media = v.reduce(0, +) / Double(v.count); maximo = v.max()!; sensores = v.count
    }
}
struct Temperaturas: Equatable { var cpu: GrupoTemp?, gpu: GrupoTemp?, bateria: GrupoTemp? }

enum ParteTemp: CaseIterable {
    case cpu, gpu, bateria
    /// Por el nombre: Tp y Te son los núcleos de rendimiento y de eficiencia; Tg, la gráfica; TB0T, TB1T…, la batería.
    static func de(_ k: String) -> ParteTemp? {
        k.hasPrefix("Tp") || k.hasPrefix("Te") ? .cpu : k.hasPrefix("Tg") ? .gpu : k.hasPrefix("TB") && k.hasSuffix("T") ? .bateria : nil
    }
    var valido: ClosedRange<Double> { self == .bateria ? 1...90 : 5...125 }
}

/// De dónde salen los números, aparte para poder probar sin sensores.
protocol OrigenTemp { func claves() -> [String]; func leer(_ k: String) -> Double? }

final class SensoresTemp {
    static let real = SensoresTemp(SMC.init)
    private let abrir: () -> OrigenTemp?, seguro = NSLock()
    private var origen: OrigenTemp?, grupos: [ParteTemp: [String]] = [:], intento: Double?, ultimas: [ParteTemp: (t: Double, g: GrupoTemp?)] = [:]
    init(_ abrir: @escaping () -> OrigenTemp?) { self.abrir = abrir }
    /// `edad`: si hay una lectura más reciente que estos segundos, sirve esa.
    func leer(_ partes: [ParteTemp] = ParteTemp.allCases, edad: Double = 1.5, ahora: Double = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9) -> Temperaturas {
        seguro.lock(); defer { seguro.unlock() }
        // Si no hay sensores no se insiste: se vuelve a mirar cada 10 minutos.
        if grupos.isEmpty, intento.map({ ahora - $0 >= 600 }) ?? true {
            intento = ahora; origen = abrir()
            for k in origen?.claves() ?? [] { if let p = ParteTemp.de(k) { grupos[p, default: []].append(k) } }
            if grupos.isEmpty { origen = nil }
        }
        func una(_ p: ParteTemp) -> GrupoTemp? {
            guard partes.contains(p), let o = origen, let ks = grupos[p] else { return nil }
            if let u = ultimas[p], ahora >= u.t, ahora - u.t < edad { return u.g }
            let g = GrupoTemp(ks.compactMap(o.leer), valido: p.valido)
            ultimas[p] = (ahora, g)
            return g
        }
        return Temperaturas(cpu: una(.cpu), gpu: una(.gpu), bateria: una(.bateria))
    }
    var nombres: [ParteTemp: [String]] { seguro.lock(); defer { seguro.unlock() }; return grupos }
}

/// Solo tiene órdenes de lectura: 5 lee un valor, 8 da el nombre de una clave por su posición y 9 dice de qué tipo es.
final class SMC: OrigenTemp {
    private enum Orden: UInt8 { case leer = 5, nombre = 8, ficha = 9 }
    private var c: io_connect_t = 0
    init?() {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard s != 0 else { return nil }
        defer { IOObjectRelease(s) }
        guard IOServiceOpen(s, mach_task_self_, 0, &c) == kIOReturnSuccess else { return nil }
    }
    deinit { IOServiceClose(c) }

    private func pedir(_ o: Orden, clave: UInt32 = 0, bytes: UInt32 = 0, posicion: UInt32 = 0) -> [UInt8]? {
        var e = [UInt8](repeating: 0, count: 80), r = e, n = 80
        e.withUnsafeMutableBytes {
            $0.storeBytes(of: clave, toByteOffset: 0, as: UInt32.self); $0.storeBytes(of: bytes, toByteOffset: 28, as: UInt32.self)
            $0[42] = o.rawValue; $0.storeBytes(of: posicion, toByteOffset: 44, as: UInt32.self)
        }
        return IOConnectCallStructMethod(c, 2, e, 80, &r, &n) == kIOReturnSuccess && n == 80 && r[40] == 0 ? r : nil
    }
    private static func numero(_ k: String) -> UInt32 { k.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    private static func texto(_ r: [UInt8], _ i: Int) -> String { let x = entero(r, i); return String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: x >> $0) }, as: UTF8.self) }
    private static func entero(_ r: [UInt8], _ i: Int) -> UInt32 { r.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: i, as: UInt32.self) } }

    /// Las que empiezan por T y son un decimal de 4 bytes. Vienen ordenadas, así que se busca dónde empiezan en vez de recorrer las casi dos mil.
    func claves() -> [String] {
        guard let r = pedir(.leer, clave: Self.numero("#KEY"), bytes: 4) else { return [] }
        let total = Int(UInt32(bigEndian: Self.entero(r, 48)))
        guard (1...20_000).contains(total) else { return [] }
        func nombre(_ i: Int) -> String? { pedir(.nombre, posicion: UInt32(i)).map { Self.texto($0, 0) } }
        var a = 0, b = total
        while a < b { let m = (a + b) / 2; if (nombre(m) ?? "") < "T" { a = m + 1 } else { b = m } }
        var x: [String] = []
        for i in a..<total { guard let k = nombre(i), k.hasPrefix("T") else { break }; x.append(k) }
        return x.filter { k in ParteTemp.de(k) != nil && pedir(.ficha, clave: Self.numero(k)).map { Self.entero($0, 28) == 4 && Self.texto($0, 32) == "flt " } == true }
    }
    func leer(_ k: String) -> Double? {
        pedir(.leer, clave: Self.numero(k), bytes: 4).map { Double($0.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 48, as: Float.self) }) }
    }
}

func enGrados(_ x: Double?) -> String { x.flatMap { $0.isFinite ? "\(Int($0.rounded())) °C" : nil } ?? noDisponible }

/// Compara con la otra vía que hay sin administrador (los sensores HID de la batería). Uso: monitor --temperatura
func informeTemperatura() {
    let s = SensoresTemp.real, t0 = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
    _ = s.leer()
    let t1 = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
    for _ in 0..<50 { _ = s.leer([.cpu], edad: 0) }
    let t2 = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
    print("CPU gastada: buscar \(Double(t1 - t0) / 1e6) ms, cada lectura del procesador \(Double(t2 - t1) / 5e7) ms")
    for (p, k) in s.nombres { print(p, k.count, k.joined(separator: " ")) }
    let l = LectorRend(); _ = l.leer(porPrograma: false, cadaRed: 1e9)
    var x: [[Double]] = []
    for i in 0..<60 {
        sleep(1)
        let m = l.leer(porPrograma: false, cadaRed: 1e9), t = m.temp
        x.append([m.cpu?.total ?? 0, m.gpu.uso ?? 0, t.cpu?.media ?? 0, t.cpu?.maximo ?? 0, t.gpu?.media ?? 0, t.bateria?.media ?? 0])
        if i % 15 == 0 { print("térmico \(m.termico)", x[i].map { String(format: "%.1f", $0) }) }
    }
    func corr(_ a: Int, _ b: Int) -> Double {
        let n = Double(x.count), ma = x.map { $0[a] }.reduce(0, +) / n, mb = x.map { $0[b] }.reduce(0, +) / n
        let s = x.reduce((0.0, 0.0, 0.0)) { ($0.0 + ($1[a] - ma) * ($1[b] - mb), $0.1 + pow($1[a] - ma, 2), $0.2 + pow($1[b] - mb, 2)) }
        return s.0 / (s.1 * s.2).squareRoot()
    }
    print("correlación: procesador-uso CPU \(corr(2, 0)), procesador-uso GPU \(corr(2, 1)), gráfica-uso GPU \(corr(4, 1)), gráfica-uso CPU \(corr(4, 0)), uso CPU-GPU \(corr(0, 1))")
}
