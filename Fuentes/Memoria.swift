import Darwin
import Foundation

/// Memoria del Mac, con las mismas cuentas que «Memoria usada» en Monitor de Actividad.
struct MemoriaMac: Equatable {
    var usada: Double, total: Double, presion: Int?  // en MB
    var textoPresion: String { presion.flatMap { [1: "normal", 2: "alta", 4: "crítica"][$0] } ?? "no disponible" }
    var frase: String { "\(enGB(usada)) de \(enGB(total)) en uso. Presión de memoria: \(textoPresion)." }
}

func enGB(_ mb: Double) -> String { (mb / 1024).formatted(.number.precision(.fractionLength(1)).locale(enEspanol)) + " GB" }
func enMB(_ mb: Double) -> String { mb >= 1024 ? enGB(mb) : mb.formatted(.number.precision(.fractionLength(mb < 10 ? 1 : 0)).locale(enEspanol)) + " MB" }

func leerMemoriaMac() -> MemoriaMac? {
    var s = vm_statistics64(), n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
    let puerto = mach_host_self()
    defer { mach_port_deallocate(mach_task_self_, puerto) }
    let r = withUnsafeMutablePointer(to: &s) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(puerto, HOST_VM_INFO64, $0, &n) } }
    guard r == KERN_SUCCESS else { return nil }
    let paginas = Double(s.internal_page_count) - Double(s.purgeable_count) + Double(s.wire_count) + Double(s.compressor_page_count)
    var nivel: Int32 = 0, largo = MemoryLayout<Int32>.size
    let ok = sysctlbyname("kern.memorystatus_vm_pressure_level", &nivel, &largo, nil, 0) == 0
    return MemoriaMac(usada: paginas * Double(vm_kernel_page_size) / 1_048_576, total: Double(ProcessInfo.processInfo.physicalMemory) / 1_048_576,
                      presion: ok ? Int(nivel) : nil)
}

/// Huella de memoria en MB, la que enseña Monitor de Actividad. macOS solo la da para tus procesos.
func huellaDePid(_ pid: Int) -> Double? {
    var r = rusage_info_v4()
    let k = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(Int32(pid), RUSAGE_INFO_V4, $0) } }
    return k == 0 ? Double(r.ri_phys_footprint) / 1_048_576 : nil
}

/// Verdadero solo si el kernel dice que el archivo no existe. Un error de permiso no cuenta.
func ejecutableBorrado(_ pid: Int, _ ruta: String) -> Bool {
    var buf = [CChar](repeating: 0, count: 4096)
    guard proc_pidpath(Int32(pid), &buf, 4096) <= 0, errno == ENOENT else { return false }
    return !ruta.hasPrefix("/") || enCarpetaProtegida(ruta) || faltaArchivo(ruta)
}

func faltaArchivo(_ ruta: String) -> Bool {
    var s = stat()
    return stat(ruta, &s) != 0 && (errno == ENOENT || errno == ENOTDIR)
}
