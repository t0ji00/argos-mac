import Darwin
import Foundation
import IOKit
import IOKit.ps

// Lectura del consumo del Mac con lo que macOS da sin administrador. Lo que falta es nil y se enseña como «No disponible», nunca como cero.

// MARK: - Procesador

struct Tics: Equatable { var usuario: UInt32 = 0, sistema: UInt32 = 0, libre: UInt32 = 0, amable: UInt32 = 0 }
struct UsoCPU: Equatable { var total: Double, usuario: Double, sistema: Double, nucleos: [Double?] }
/// Los núcleos de cada clase, en el orden en que los cuenta el sistema. Vacío si no se sabe.
struct ClasesNucleo: Equatable { var rendimiento: [Int] = [], eficiencia: [Int] = [] }

/// Los contadores son de 32 bits y dan la vuelta solos. Un salto enorme es un reinicio del contador: ese tramo no se sabe.
func usoCPU(_ a: [Tics], _ b: [Tics]) -> UsoCPU? {
    guard !a.isEmpty, a.count == b.count else { return nil }
    var u = 0.0, s = 0.0, t = 0.0, nucleos: [Double?] = []
    for (x, y) in zip(a, b) {
        let d = [y.usuario &- x.usuario, y.amable &- x.amable, y.sistema &- x.sistema, y.libre &- x.libre]
        guard d.allSatisfy({ $0 < UInt32.max / 2 }) else { return nil }
        let v = d.map(Double.init), total = v.reduce(0, +)
        nucleos.append(total > 0 ? (total - v[3]) / total * 100 : nil)
        u += v[0] + v[1]; s += v[2]; t += total
    }
    return t > 0 ? UsoCPU(total: (u + s) / t * 100, usuario: u / t * 100, sistema: s / t * 100, nucleos: nucleos) : nil
}

private let anfitrion = mach_host_self()
func leerTics() -> [Tics] {
    var n: natural_t = 0, p: processor_info_array_t?, c: mach_msg_type_number_t = 0
    guard host_processor_info(anfitrion, PROCESSOR_CPU_LOAD_INFO, &n, &p, &c) == KERN_SUCCESS, let p else { return [] }
    defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: p), vm_size_t(Int(c) * MemoryLayout<integer_t>.stride)) }
    return (0..<Int(n)).map { i in
        func x(_ q: Int32) -> UInt32 { UInt32(bitPattern: p[i * Int(CPU_STATE_MAX) + Int(q)]) }
        return Tics(usuario: x(CPU_STATE_USER), sistema: x(CPU_STATE_SYSTEM), libre: x(CPU_STATE_IDLE), amable: x(CPU_STATE_NICE))
    }
}

private func sysctlNumero(_ n: String) -> Int? {
    var v: Int64 = 0, t = MemoryLayout<Int64>.size
    return sysctlbyname(n, &v, &t, nil, 0) == 0 ? (t == 4 ? Int(Int32(truncatingIfNeeded: v)) : Int(v)) : nil
}
func propiedad(_ e: io_registry_entry_t, _ k: String) -> Any? { IORegistryEntryCreateCFProperty(e, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }

/// Qué núcleo es de cada clase lo dice el árbol del equipo. Si no cuadra con hw.perflevel, no se separan.
func leerClasesNucleo(total: Int) -> ClasesNucleo {
    guard let p = sysctlNumero("hw.perflevel0.logicalcpu"), let e = sysctlNumero("hw.perflevel1.logicalcpu"), p + e == total else { return ClasesNucleo() }
    var r = ClasesNucleo()
    for i in 0..<total {
        let x = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus/cpu\(i)")
        guard x != 0 else { return ClasesNucleo() }
        defer { IOObjectRelease(x) }
        let c = (propiedad(x, "cluster-type") as? Data).map { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        if c == "P" { r.rendimiento.append(i) } else if c == "E" { r.eficiencia.append(i) }
    }
    return r.rendimiento.count == p && r.eficiencia.count == e ? r : ClasesNucleo()
}

func mediaDe(_ v: [Double?], _ cuales: [Int]) -> Double? {
    let x = cuales.compactMap { v.indices.contains($0) ? v[$0] : nil }
    return x.isEmpty ? nil : x.reduce(0, +) / Double(x.count)
}

// MARK: - Gráfica

struct UsoGPU: Equatable { var uso: Double?, memoriaMB: Double? }
/// Las claves no están documentadas: pueden faltar o cambiar de nombre en otra versión de macOS.
func interpretarGPU(_ d: [String: Any]?) -> UsoGPU {
    func n(_ k: String) -> Double? { (d?[k] as? NSNumber)?.doubleValue }
    return UsoGPU(uso: (n("Device Utilization %") ?? n("GPU Activity(%)")).flatMap { 0...100 ~= $0 ? $0 : nil }, memoriaMB: n("In use system memory").flatMap { $0 >= 0 ? $0 / 1_048_576 : nil })
}
private func cadaServicio(_ clase: String, _ f: (io_object_t) -> Void) {
    var it: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(clase), &it) == KERN_SUCCESS else { return }
    defer { IOObjectRelease(it) }
    while case let s = IOIteratorNext(it), s != 0 { f(s); IOObjectRelease(s) }
}
/// Con varias tarjetas se enseña la más ocupada.
func leerGPU() -> UsoGPU {
    var r: [UsoGPU] = []
    cadaServicio("IOAccelerator") { r.append(interpretarGPU(propiedad($0, "PerformanceStatistics") as? [String: Any])) }
    return r.max { ($0.uso ?? -1) < ($1.uso ?? -1) } ?? UsoGPU()
}

/// Lo que lleva usada la gráfica cada cliente, en nanosegundos. nil si el controlador no lo publica.
struct ClienteGPU: Equatable { var pid: Int, ns: UInt64 }
func interpretarCliente(_ creador: String?, _ uso: Any?) -> ClienteGPU? {
    guard let creador, creador.hasPrefix("pid "), let pid = Int(creador.dropFirst(4).prefix { $0.isNumber }), let u = uso as? [[String: Any]] else { return nil }
    return ClienteGPU(pid: pid, ns: u.reduce(0) { $0 &+ (($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0) })
}
func leerClientesGPU() -> [UInt64: ClienteGPU] {
    var r: [UInt64: ClienteGPU] = [:]
    cadaServicio("IOAccelerator") { a in
        var it: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(a, kIOServicePlane, &it) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(it) }
        while case let c = IOIteratorNext(it), c != 0 {
            defer { IOObjectRelease(c) }
            var id: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(c, &id) == KERN_SUCCESS, let x = interpretarCliente(propiedad(c, "IOUserClientCreator") as? String, propiedad(c, "AppUsage")) { r[id] = x }
        }
    }
    return r
}
/// Tanto por ciento de la gráfica que usó cada proceso entre dos lecturas.
func gpuPorPid(_ a: [UInt64: ClienteGPU], _ b: [UInt64: ClienteGPU], segundos: Double) -> [Int: Double] {
    guard segundos > 0 else { return [:] }
    var r: [Int: Double] = [:]
    for (id, y) in b { let antes = a[id]?.ns ?? 0; if y.ns > antes { r[y.pid, default: 0] += Double(y.ns - antes) / segundos / 1e7 } }
    return r.mapValues { min(100, $0) }
}

/// El total del controlador es de un instante y salta de 0 a 100. Sumar el tiempo de cada programa da la media de todo el rato.
func usoMedioGPU(_ d: [Int: Double]?) -> Double? { d.map { min(100, $0.values.reduce(0, +)) } }

// MARK: - RAM

struct DatosRAM: Equatable {
    var total = 0.0, usada = 0.0, apps = 0.0, reservada = 0.0, comprimida = 0.0, cache = 0.0  // MB
    var swap: Double?, swapTotal: Double?, presion: Int?
    var textoPresion: String { MemoriaMac(usada: usada, total: total, presion: presion).textoPresion }
    var porcentaje: Double? { total > 0 ? usada / total * 100 : nil }
}
func leerRAM() -> DatosRAM? {
    var s = vm_statistics64(), n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
    guard withUnsafeMutablePointer(to: &s, { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(anfitrion, HOST_VM_INFO64, $0, &n) } }) == KERN_SUCCESS else { return nil }
    func mb(_ p: Double) -> Double { p * Double(vm_kernel_page_size) / 1_048_576 }
    var r = DatosRAM()
    r.total = Double(ProcessInfo.processInfo.physicalMemory) / 1_048_576
    r.apps = mb(max(0, Double(s.internal_page_count) - Double(s.purgeable_count)))
    r.reservada = mb(Double(s.wire_count)); r.comprimida = mb(Double(s.compressor_page_count))
    r.cache = mb(Double(s.external_page_count) + Double(s.purgeable_count))
    r.usada = r.apps + r.reservada + r.comprimida
    r.presion = sysctlNumero("kern.memorystatus_vm_pressure_level")
    var x = xsw_usage(), t = MemoryLayout<xsw_usage>.size
    if sysctlbyname("vm.swapusage", &x, &t, nil, 0) == 0 { r.swap = Double(x.xsu_used) / 1_048_576; r.swapTotal = Double(x.xsu_total) / 1_048_576 }
    return r
}

// MARK: - Disco y red

struct Par: Equatable { var a: UInt64, b: UInt64 }  // leído y escrito, o recibido y enviado
/// Por segundo entre dos lecturas. Solo cuenta lo que está en las dos y no ha vuelto atrás; si no queda nada, no se sabe.
func ritmo(_ x: [String: Par], _ y: [String: Par], segundos: Double) -> (a: Double, b: Double)? {
    guard segundos > 0 else { return nil }
    var r = (a: 0.0, b: 0.0), hay = false
    for (k, n) in y { if let v = x[k], n.a >= v.a, n.b >= v.b { hay = true; r.a += Double(n.a - v.a); r.b += Double(n.b - v.b) } }
    return hay ? (r.a / segundos, r.b / segundos) : nil
}
/// Los discos de verdad. Una imagen de disco (.dmg) se lee del disco que la guarda y contaría dos veces.
func leerDiscos() -> [String: Par] {
    var r: [String: Par] = [:]
    cadaServicio("IOBlockStorageDriver") { s in
        let como = IORegistryEntrySearchCFProperty(s, kIOServicePlane, "Protocol Characteristics" as CFString, kCFAllocatorDefault, IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? [String: Any]
        guard como?["Physical Interconnect"] as? String != "Virtual Interface", let e = propiedad(s, "Statistics") as? [String: Any],
              let l = (e["Bytes (Read)"] as? NSNumber)?.uint64Value, let w = (e["Bytes (Write)"] as? NSNumber)?.uint64Value else { return }
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(s, &id)
        r[String(id)] = Par(a: l, b: w)
    }
    return r
}

struct Volumen: Equatable, Identifiable {
    var id: String { ruta }
    var ruta: String, total: Double, libre: Double, soloLectura = false
    var nombre: String { ruta == "/" ? "Disco de inicio" : (ruta as NSString).lastPathComponent }
}
struct Montado { var ruta: String, banderas: UInt32, bloque: Double, bloques: Double, libres: Double }
/// Solo lo que se ve en el Finder. Los volúmenes internos de macOS comparten el espacio del disco de inicio.
func volumenesDe(_ m: [Montado]) -> [Volumen] {
    m.filter { ($0.ruta == "/" || $0.ruta.hasPrefix("/Volumes/")) && ($0.ruta == "/" || $0.banderas & UInt32(MNT_DONTBROWSE) == 0) && $0.bloques > 0 }
        .map { Volumen(ruta: $0.ruta, total: $0.bloque * $0.bloques, libre: $0.bloque * $0.libres, soloLectura: $0.ruta != "/" && $0.banderas & UInt32(MNT_RDONLY) != 0) }
        .sorted { ($0.ruta != "/" ? 1 : 0, $0.ruta) < ($1.ruta != "/" ? 1 : 0, $1.ruta) }
}
/// Lo pregunta a la tabla del sistema, sin entrar en ningún disco: así no sale ningún permiso ni se despierta un disco externo.
func leerVolumenes() -> [Volumen] {
    var p: UnsafeMutablePointer<statfs>?
    let n = getmntinfo_r_np(&p, MNT_NOWAIT)
    guard n > 0, let p else { return [] }
    defer { free(p) }
    return volumenesDe((0..<Int(n)).map { i in
        let v = p[i]
        return Montado(ruta: withUnsafeBytes(of: v.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }, banderas: v.f_flags, bloque: Double(v.f_bsize), bloques: Double(v.f_blocks), libres: Double(v.f_bavail))
    })
}
/// SMART se le pregunta a diskutil, que es la vía pública y no pide administrador.
func interpretarSMART(_ d: Data) -> String {
    let p = (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any]
    switch p?["SMARTStatus"] as? String {
    case "Verified": return "Correcto"
    case "Failing": return "Con fallos: haz una copia de seguridad cuanto antes"
    default: return "No disponible"
    }
}

struct Interfaz: Equatable { var bytes: Par, paquetes: Par }
/// macOS 27 deja casi a cero lo recibido en el contador de la interfaz. Si se han enviado miles de paquetes y casi no consta ninguno de vuelta, no vale.
func entradaCreible(_ i: [String: Interfaz]) -> Bool {
    let e = i.values.reduce(0.0) { $0 + Double($1.paquetes.a) }, s = i.values.reduce(0.0) { $0 + Double($1.paquetes.b) }
    return s < 5000 || e > s / 200
}
/// Interfaces físicas. Las de VPN y puente repiten lo que ya pasa por ellas.
func esFisica(_ n: String) -> Bool { ["en", "pdp_ip", "ppp"].contains { n.hasPrefix($0) && n.dropFirst($0.count).allSatisfy(\.isNumber) && n.count > $0.count } }
func leerInterfaces() -> [String: Interfaz] {
    guard let l = if_nameindex() else { return [:] }
    defer { if_freenameindex(l) }
    var r: [String: Interfaz] = [:], i = 0
    while l[i].if_index != 0, let c = l[i].if_name {
        let nombre = String(cString: c), n = l[i].if_index
        i += 1
        guard esFisica(nombre) else { continue }
        var mib = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, Int32(n), IFDATA_GENERAL], d = ifmibdata(), t = MemoryLayout<ifmibdata>.size
        guard sysctl(&mib, 6, &d, &t, nil, 0) == 0 else { continue }
        r[nombre] = Interfaz(bytes: Par(a: d.ifmd_data.ifi_ibytes, b: d.ifmd_data.ifi_obytes), paquetes: Par(a: d.ifmd_data.ifi_ipackets, b: d.ifmd_data.ifi_opackets))
    }
    return r
}
/// Lo que lleva cada proceso en sus conexiones abiertas: «nombre.pid,recibido,enviado,».
func interpretarNettopProcesos(_ t: String) -> [Int: Par] {
    var r: [Int: Par] = [:]
    for l in t.split(separator: "\n") {
        let c = l.split(separator: ",", omittingEmptySubsequences: false)
        guard c.count >= 3, let e = UInt64(c[c.count - (c.last == "" ? 3 : 2)]), let s = UInt64(c[c.count - (c.last == "" ? 2 : 1)]),
              let quien = c.dropLast(c.last == "" ? 3 : 2).last, let pid = quien.split(separator: ".").last.flatMap({ Int($0) }) else { continue }
        let v = r[pid] ?? Par(a: 0, b: 0)
        r[pid] = Par(a: v.a + e, b: v.b + s)
    }
    return r
}
/// Un proceso que no estaba empieza de cero. Si su cuenta baja es que cerró conexiones: ese rato no suma, así que el total es un mínimo.
func redPorPid(_ a: [Int: Par], _ b: [Int: Par], segundos: Double) -> [Int: (baja: Double, sube: Double)] {
    guard segundos > 0 else { return [:] }
    var r: [Int: (baja: Double, sube: Double)] = [:]
    for (pid, y) in b { let x = a[pid] ?? Par(a: 0, b: 0); r[pid] = (Double(y.a > x.a ? y.a - x.a : 0) / segundos, Double(y.b > x.b ? y.b - x.b : 0) / segundos) }
    return r
}

// MARK: - Energía

struct DatosBateria: Equatable {
    var carga: Int?, enchufado = false, cargando = false, vatiosBateria: Double?, vatiosMac: Double?, ciclos: Int?, aviso: String?, minutos: Int?
}
func interpretarBateria(_ d: [String: Any]?, _ fuente: [String: Any]?) -> DatosBateria? {
    guard d != nil || fuente != nil, (d?["BatteryInstalled"] as? Bool) != false, (fuente?["Is Present"] as? Bool) != false else { return nil }
    func n(_ k: String) -> Int? { (d?[k] as? NSNumber).map { Int($0.int64Value) } }
    var r = DatosBateria()
    let ahora = (fuente?["Current Capacity"] as? NSNumber)?.doubleValue ?? n("CurrentCapacity").map(Double.init), tope = (fuente?["Max Capacity"] as? NSNumber)?.doubleValue ?? n("MaxCapacity").map(Double.init)
    if let ahora, let tope, tope > 0 { r.carga = min(100, Int((ahora / tope * 100).rounded())) }
    r.enchufado = d?["ExternalConnected"] as? Bool ?? (fuente?["Power Source State"] as? String == "AC Power")
    r.cargando = d?["IsCharging"] as? Bool ?? (fuente?["Is Charging"] as? Bool ?? false)
    if let v = n("Voltage"), let a = n("Amperage"), abs(a) < 100_000 { r.vatiosBateria = Double(v) * Double(a) / 1_000_000 }
    r.vatiosMac = ((d?["PowerTelemetryData"] as? [String: Any])?["SystemLoad"] as? NSNumber).map { $0.doubleValue / 1000 }.flatMap { $0 > 0 && $0 < 1000 ? $0 : nil }
    if r.vatiosMac == nil, !r.enchufado, let b = r.vatiosBateria, b < 0 { r.vatiosMac = -b }
    r.ciclos = n("CycleCount")
    r.aviso = fuente?["BatteryHealthCondition"] as? String
    r.minutos = ((fuente?[r.cargando ? "Time to Full Charge" : "Time to Empty"]) as? NSNumber).map(\.intValue).flatMap { $0 > 0 && $0 < 6000 ? $0 : nil }
    return r
}
func leerBateria() -> DatosBateria? {
    var d: [String: Any]?, f: [String: Any]?
    cadaServicio("AppleSmartBattery") { s in
        d = [:]
        for k in ["BatteryInstalled", "CurrentCapacity", "MaxCapacity", "ExternalConnected", "IsCharging", "Voltage", "Amperage", "PowerTelemetryData", "CycleCount"] { d?[k] = propiedad(s, k) }
    }
    if let i = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let l = IOPSCopyPowerSourcesList(i)?.takeRetainedValue() as? [CFTypeRef] {
        f = l.lazy.compactMap { IOPSGetPowerSourceDescription(i, $0)?.takeUnretainedValue() as? [String: Any] }.first { $0["Type"] as? String == "InternalBattery" }
    }
    return interpretarBateria(d, f)
}
let nombresTermicos = ["Normal", "Tibio", "Caliente", "Crítico"]

// MARK: - Muestras

struct Muestra {
    var fecha = Date(), cpu: UsoCPU?, clases = ClasesNucleo(), carga: [Double] = [], gpu = UsoGPU(), ram: DatosRAM?
    var lee: Double?, escribe: Double?, baja: Double?, sube: Double?, bajaEsMinimo = false
    var volumenes: [Volumen] = [], bateria: DatosBateria?, termico = 0, temp = Temperaturas(), encendido: Double = 0, corte = false
    /// Procesador de las herramientas de macOS que lanza el Monitor, ya terminadas: viven tan poco que en la lista casi nunca salen.
    var hijosCPU: Double?
    var gpuPid: [Int: Double] = [:], hayGpuPid = false, redPid: [Int: (baja: Double, sube: Double)] = [:]
    var tramoRed: (segundos: Double, bytes: [Int: Bytes])?  // solo cuando hay una lectura nueva de nettop
}

/// Lo que se lee de verdad, aparte para poder probar las cuentas con contadores inventados.
struct Fuentes {
    var tics = leerTics, gpu = leerGPU, clientes = leerClientesGPU, ram = leerRAM, discos = leerDiscos, interfaces = leerInterfaces, volumenes = leerVolumenes, bateria = leerBateria
    var nettop = { interpretarNettopProcesos(ejecutar("/usr/bin/nettop", ["-L", "1", "-P", "-n", "-x", "-t", "external", "-J", "bytes_in,bytes_out"], limite: 5).salida) }
    /// Segundos de procesador que suman todos los procesos hijos ya terminados.
    var hijos: () -> Double? = {
        var r = rusage()
        guard getrusage(RUSAGE_CHILDREN, &r) == 0 else { return nil }
        return Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6
    }
    var temp: ([ParteTemp], Double) -> Temperaturas = { SensoresTemp.real.leer($0, edad: $1) }
    var termico = { ProcessInfo.processInfo.thermalState.rawValue }
    /// Segundos despierto y segundos totales: la diferencia es lo que ha dormido el Mac.
    var relojes = { (Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9, Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9) }
}

/// Guarda la lectura anterior y calcula lo que pasó entre las dos.
final class LectorRend {
    private let f: Fuentes
    init(_ f: Fuentes = Fuentes()) { self.f = f }
    private var tics: [Tics] = [], discos: [String: Par] = [:], redes: [String: Interfaz] = [:], clientes: (t: Double, d: [UInt64: ClienteGPU])?, nettop: (t: Double, d: [Int: Par])?
    private var hijos: [(t: Double, s: Double)] = []
    private var reloj: (Double, Double)?, clases: ClasesNucleo?, ultimaRed: (t: Double, cada: Double, d: [Int: (baja: Double, sube: Double)])?

    /// `cadaRed`: cada cuántos segundos se puede preguntar a nettop, que es lo único que cuesta.
    func leer(porPrograma: Bool, cadaRed: Double) -> Muestra {
        var m = Muestra()
        let r = f.relojes(), antes = reloj, s = antes.map { r.1 - $0.1 } ?? 0
        reloj = r
        // Si durmió, los contadores mezclan antes y después: ese tramo queda en blanco.
        m.corte = antes.map { (r.1 - $0.1) - (r.0 - $0.0) > 1 || r.1 <= $0.1 } ?? true
        let vale = !m.corte
        if m.corte { clientes = nil; nettop = nil; ultimaRed = nil; hijos = [] }
        if let h = f.hijos() { hijos.append((r.1, h)); m.hijosCPU = mediaHijos(&hijos) }
        let t = f.tics()
        if vale { m.cpu = usoCPU(tics, t) }
        tics = t
        if clases == nil, !t.isEmpty { clases = leerClasesNucleo(total: t.count) }
        m.clases = clases ?? ClasesNucleo()
        var c = [0.0, 0.0, 0.0]
        if getloadavg(&c, 3) == 3 { m.carga = c }
        m.gpu = f.gpu()
        let k = f.clientes()
        if let x = clientes, r.1 > x.t, !k.isEmpty { m.gpuPid = gpuPorPid(x.d, k, segundos: r.1 - x.t); m.hayGpuPid = true; m.gpu.uso = usoMedioGPU(m.gpuPid) }
        clientes = k.isEmpty ? nil : (r.1, k)
        m.ram = f.ram()
        let d = f.discos()
        if vale, let x = ritmo(discos, d, segundos: s) { m.lee = x.a; m.escribe = x.b }
        discos = d
        let i = f.interfaces(), creible = entradaCreible(i)
        if vale {
            if creible { if let x = ritmo(redes.mapValues(\.bytes), i.mapValues(\.bytes), segundos: s) { m.baja = x.a; m.sube = x.b } }
            // Sin entrada fiable, lo enviado sigue saliendo de la interfaz.
            else if let x = ritmo(redes.mapValues { Par(a: 0, b: $0.bytes.b) }, i.mapValues { Par(a: 0, b: $0.bytes.b) }, segundos: s) { m.sube = x.b }
        }
        redes = i
        do {  // siempre: de aquí sale también el consumo por día
            if nettop == nil || r.1 - nettop!.t >= cadaRed - 0.5 {
                let n = f.nettop(), h = f.relojes().1
                if n.isEmpty { nettop = nil; ultimaRed = nil } else {
                    if let x = nettop, h > x.t { ultimaRed = (h, h - x.t, redPorPid(x.d, n, segundos: h - x.t)); m.tramoRed = (h - x.t, ultimaRed!.d.mapValues { [s = h - x.t] in Bytes(baja: $0.baja * s, sube: $0.sube * s) }) }
                    nettop = (h, n)
                }
            }
            // La media de su último tramo vale hasta el siguiente.
            if let u = ultimaRed, r.1 - u.t < max(cadaRed, u.cada) * 2.5 {
                m.redPid = u.d
                if !creible { m.baja = u.d.values.reduce(0) { $0 + $1.baja }; m.bajaEsMinimo = true }
            }
        }
        m.volumenes = f.volumenes(); m.bateria = f.bateria(); m.termico = f.termico(); m.temp = f.temp(ParteTemp.allCases, 1.5)
        var b = timeval(), q = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &b, &q, nil, 0) == 0 { m.encendido = max(0, m.fecha.timeIntervalSince1970 - Double(b.tv_sec)) }
        return m
    }
}

/// Media del último minuto, porque estas herramientas trabajan a ratos. Deja en la lista solo lo que hace falta para la próxima vez.
func mediaHijos(_ x: inout [(t: Double, s: Double)]) -> Double? {
    guard let u = x.last else { return nil }
    while x.count > 2, u.t - x[1].t >= 60 { x.removeFirst() }
    guard let p = x.first, u.t - p.t >= 1, u.s >= p.s else { return nil }
    return (u.s - p.s) / (u.t - p.t) * 100
}

// MARK: - Por programa y por proyecto

struct Consumo: Identifiable {
    var id: String, nombre: String, pid = 0, procesos = 0, cpu = 0.0, mb = 0.0, conRSS = false, lee = 0.0, escribe = 0.0, conDisco = false, sinCPU = false, gpu = 0.0, baja = 0.0, sube = 0.0
    fileprivate var mayor = -1.0
    /// Con cuántos procesos suma, si son más de uno: «calculo (6)».
    var conCopias: String { procesos > 1 ? "\(nombre) (\(procesos))" : nombre }
    mutating func sumar(_ p: Proceso, _ g: Double, _ r: (baja: Double, sube: Double)?) {
        procesos += 1; cpu += p.cpu; mb += p.mb; gpu += g; baja += r?.baja ?? 0; sube += r?.sube ?? 0
        if !p.huella { conRSS = true }
        if let l = p.lee, let e = p.escribe { lee += l; escribe += e; conDisco = true }
        if p.mb > mayor { mayor = p.mb; pid = p.pid }
    }
}
/// Todos los procesos de una app cuentan como uno: su carpeta .app más externa.
func programaDe(_ ruta: String, _ nombre: String) -> (clave: String, nombre: String) {
    guard ruta.hasPrefix("/"), let r = ruta.range(of: ".app/") else { return (ruta.isEmpty ? nombre : ruta, nombre) }
    let app = String(ruta[..<r.lowerBound])
    return (app + ".app", (app as NSString).lastPathComponent)
}
func porPrograma(_ ps: [Proceso], _ m: Muestra) -> [Consumo] {
    var r: [String: Consumo] = [:]
    for p in ps where !p.zombi {
        let q = programaDe(p.ruta, p.nombre)
        r[q.clave, default: Consumo(id: q.clave, nombre: q.nombre)].sumar(p, m.gpuPid[p.pid] ?? 0, m.redPid[p.pid])
    }
    return Array(r.values)
}
/// Lo que consume cada proyecto con inventario, con los procesos que ha lanzado.
func porProyecto(_ e: Estado, _ m: Muestra, yo: Int = Int(getpid())) -> [Consumo] {
    let mios = arbolPropio(e, yo)
    var r = Dictionary(e.inventario.grupos.map { ($0.inv.proyecto, Consumo(id: $0.inv.proyecto, nombre: $0.inv.proyecto)) }, uniquingKeysWith: { a, _ in a })
    for p in e.procesos where !p.zombi && !mios.contains(p.pid) { if let k = e.inventario.deProyecto[p.pid] { r[k]?.sumar(p, m.gpuPid[p.pid] ?? 0, m.redPid[p.pid]) } }
    return r.values.sorted { $0.nombre < $1.nombre }
}

/// El Monitor y lo que tiene lanzado ahora mismo. Si algo de eso es de un proyecto por méritos propios, se queda en su proyecto.
private func arbolPropio(_ e: Estado, _ yo: Int) -> Set<Int> {
    var r: Set<Int> = [yo], antes = 0
    let deQuien = e.inventario.deProyecto[yo]
    while r.count != antes {
        antes = r.count
        for p in e.procesos where r.contains(p.ppid) && (e.inventario.deProyecto[p.pid] == nil || e.inventario.deProyecto[p.pid] == deQuien) { r.insert(p.pid) }
    }
    return r
}
/// Lo que gasta el propio Monitor. El procesador de sus herramientas sale del acumulado de las que ya terminaron; el de las que siguen vivas entra ahí al terminar, así que aquí no se suma.
func propio(_ e: Estado, _ m: Muestra, yo: Int = Int(getpid())) -> Consumo {
    var c = Consumo(id: "·monitor", nombre: "Argos")
    let mios = arbolPropio(e, yo)
    for q in e.procesos where !q.zombi && mios.contains(q.pid) {
        c.sumar(q, m.gpuPid[q.pid] ?? 0, m.redPid[q.pid])
        if q.pid != yo { c.cpu -= q.cpu }
    }
    if let h = m.hijosCPU, e.procesos.contains(where: { $0.pid == yo }) { c.cpu += h } else { c.sinCPU = true }
    return c
}
let ayudaPropio = "La línea de Argos incluye las herramientas de macOS que usa: su procesador es la media del último minuto; su memoria solo cuenta mientras están abiertas, y su disco puede quedar fuera. No incluye lo que gasta macOS al dibujar su ventana y la barra."

// MARK: - Textos

let noDisponible = "No disponible"
func enPorcentaje(_ x: Double?) -> String { x.map { "\(Int($0.rounded())) %" } ?? noDisponible }
let nucleosDelMac = max(1, ProcessInfo.processInfo.processorCount)
/// Procesador en % del Mac entero, de 0 a 100. Por dentro, `cpu` de cada proceso sigue siendo % de un núcleo, como en ps y top: aquí solo cambia lo que se enseña.
func delMac(_ x: Double, nucleos: Int = nucleosDelMac) -> Double { min(100, max(0, x) / Double(max(1, nucleos))) }
func enDelMac(_ x: Double?, nucleos: Int = nucleosDelMac) -> String {
    guard let x, x.isFinite else { return noDisponible }
    let v = delMac(x, nucleos: nucleos)
    func d(_ y: Double) -> String { y.formatted(.number.precision(.fractionLength(1)).locale(enEspanol)) }
    if v <= 0 { return "0 %" }
    if v < 0.1 { return "<" + d(0.1) + " %" }
    return (v < 9.95 ? d(v) : "\(Int(v.rounded()))") + " %"
}
func enVelocidad(_ x: Double?) -> String { x.map { enBytes($0) + "/s" } ?? noDisponible }
/// Unidades de mil, como el Finder.
func enBytes(_ x: Double) -> String {
    let u = ["B", "KB", "MB", "GB", "TB"]
    var v = max(0, x), i = 0
    while v >= 999.5, i < u.count - 1 { v /= 1000; i += 1 }
    return v.formatted(.number.precision(.fractionLength(i > 1 && v < 99.95 ? 1 : 0)).locale(enEspanol)) + " " + u[i]
}
func enVatios(_ x: Double?) -> String { x.map { $0.formatted(.number.precision(.fractionLength(1)).locale(enEspanol)) + " W" } ?? noDisponible }
func enDuracion(_ s: Double) -> String {
    let m = Int(s / 60), d = m / 1440, h = m / 60 % 24
    return d > 0 ? "\(d) \(d == 1 ? "día" : "días") y \(h) h" : h > 0 ? "\(h) h y \(m % 60) min" : "\(m) min"
}
