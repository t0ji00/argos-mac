import Foundation

func probarRendimiento(_ ver: (String, Bool) -> Void) {
    func t(_ u: UInt32, _ s: UInt32, _ l: UInt32) -> Tics { Tics(usuario: u, sistema: s, libre: l) }
    func casi(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 0.01 } ?? false }
    // Procesador
    let u = usoCPU([t(100, 100, 100), t(0, 0, 0)], [t(150, 125, 125), t(0, 0, 100)])
    ver("rendimiento: procesador total y por núcleo", casi(u?.total, 37.5) && casi(u?.usuario, 25) && casi(u?.sistema, 12.5) && casi(u?.nucleos[0], 75) && casi(u?.nucleos[1], 0))
    ver("rendimiento: el contador de 32 bits da la vuelta", casi(usoCPU([t(.max - 9, 0, 0)], [t(40, 0, 50)])?.total, 50))
    ver("rendimiento: contador reiniciado, sin dato", usoCPU([t(5000, 5000, 5000)], [t(1, 1, 1)]) == nil)
    ver("rendimiento: sin tiempo entre lecturas no se divide por cero", usoCPU([t(1, 1, 1)], [t(1, 1, 1)]) == nil && usoCPU([], []) == nil && usoCPU([t(1, 1, 1)], []) == nil)
    ver("rendimiento: un núcleo parado no es 0 %", { let x = usoCPU([t(0, 0, 0), t(0, 0, 0)], [t(10, 0, 10), t(0, 0, 0)]); return casi(x?.total, 50) && x?.nucleos[1] == .some(nil) }())
    ver("rendimiento: media por clase de núcleo", mediaDe([10, 20, nil, 40], [0, 1, 2]) == 15 && mediaDe([nil], [0]) == nil && mediaDe([], [3]) == nil)
    // Gráfica
    ver("rendimiento: gráfica", interpretarGPU(["Device Utilization %": 42, "In use system memory": 1_048_576]) == UsoGPU(uso: 42, memoriaMB: 1))
    ver("rendimiento: gráfica sin claves es «No disponible», no 0", interpretarGPU([:]) == UsoGPU() && interpretarGPU(nil).uso == nil && interpretarGPU(["Device Utilization %": 900]).uso == nil && Recurso.gpu.valor(Muestra()) == noDisponible && enPorcentaje(0) == "0 %")
    let k = interpretarCliente("pid 88, Un, nombre", [["accumulatedGPUTime": 5], ["accumulatedGPUTime": 7], ["otra": 1]])
    ver("rendimiento: cliente de la gráfica", k == ClienteGPU(pid: 88, ns: 12) && interpretarCliente("88", [[:]]) == nil && interpretarCliente("pid 88, x", nil) == nil && interpretarCliente(nil, []) == nil)
    let g = gpuPorPid([1: ClienteGPU(pid: 5, ns: 1_000_000_000), 2: ClienteGPU(pid: 6, ns: 900)], [1: ClienteGPU(pid: 5, ns: 1_500_000_000), 2: ClienteGPU(pid: 6, ns: 10), 3: ClienteGPU(pid: 5, ns: 100_000_000)], segundos: 2)
    ver("rendimiento: gráfica por programa, con reinicio y cliente nuevo", casi(g[5], 30) && g[6] == nil && gpuPorPid([:], [1: ClienteGPU(pid: 1, ns: 9)], segundos: 0).isEmpty)
    ver("rendimiento: la media de la gráfica gana al dato de un instante", usoMedioGPU([5: 30, 6: 90]) == 100 && usoMedioGPU([5: 30, 6: 12]) == 42 && usoMedioGPU(nil) == nil && usoMedioGPU([:]) == 0)
    // Disco y red
    let r = ritmo(["a": Par(a: 100, b: 0), "b": Par(a: 900, b: 9)], ["a": Par(a: 300, b: 50), "b": Par(a: 1, b: 1), "nuevo": Par(a: 9999, b: 9999)], segundos: 2)
    ver("rendimiento: varios discos, uno reiniciado y otro recién conectado", casi(r?.a, 100) && casi(r?.b, 25))
    ver("rendimiento: sin discos comunes o sin tiempo, sin dato", ritmo([:], ["a": Par(a: 1, b: 1)], segundos: 1) == nil && ritmo(["a": Par(a: 0, b: 0)], ["a": Par(a: 1, b: 1)], segundos: 0) == nil && ritmo(["a": Par(a: 5, b: 5)], ["a": Par(a: 1, b: 9)], segundos: 1) == nil)
    let oculto = UInt32(MNT_DONTBROWSE), lee = UInt32(MNT_RDONLY)
    let v = volumenesDe([Montado(ruta: "/Volumes/USB", banderas: 0, bloque: 512, bloques: 100, libres: 10), Montado(ruta: "/System/Volumes/Data", banderas: oculto, bloque: 1, bloques: 1, libres: 1), Montado(ruta: "/Volumes/Recovery", banderas: oculto, bloque: 1, bloques: 1, libres: 1),
                         Montado(ruta: "/", banderas: lee, bloque: 4096, bloques: 1000, libres: 250), Montado(ruta: "/Volumes/App", banderas: lee, bloque: 1, bloques: 5, libres: 0), Montado(ruta: "/Volumes/Vacio", banderas: 0, bloque: 0, bloques: 0, libres: 0)])
    ver("rendimiento: volúmenes que se ven en el Finder", v.map(\.nombre) == ["Disco de inicio", "App", "USB"] && v[0].libre == 1_024_000 && !v[0].soloLectura && v[1].soloLectura && v[2].total == 51_200)
    func smart(_ s: String) -> String { interpretarSMART((try? PropertyListSerialization.data(fromPropertyList: ["SMARTStatus": s], format: .xml, options: 0)) ?? Data()) }
    ver("rendimiento: SMART", smart("Verified") == "Correcto" && smart("Failing").contains("copia") && smart("Not Supported") == noDisponible && interpretarSMART(Data()) == noDisponible)
    ver("rendimiento: solo interfaces físicas", ["en0", "en12", "pdp_ip0"].allSatisfy(esFisica) && !["lo0", "utun3", "bridge0", "awdl0", "en", "enx"].contains(where: esFisica))
    func inter(_ e: UInt64, _ s: UInt64) -> [String: Interfaz] { ["en0": Interfaz(bytes: Par(a: e * 100, b: s * 100), paquetes: Par(a: e, b: s))] }
    ver("rendimiento: entrada de la interfaz que macOS no cuenta", !entradaCreible(inter(91, 60_000_000)) && entradaCreible(inter(50_000, 60_000)) && entradaCreible(inter(0, 20)) && entradaCreible([:]))
    let n = interpretarNettopProcesos(",bytes_in,bytes_out,\nApp con. puntos.12,100,20,\nApp.12,1,2,\nmala,x,y,\nSin.99,5,6")
    ver("rendimiento: nettop por proceso", n == [12: Par(a: 101, b: 22), 99: Par(a: 5, b: 6)])
    let rp = redPorPid([1: Par(a: 100, b: 100), 2: Par(a: 50, b: 50)], [1: Par(a: 300, b: 100), 2: Par(a: 10, b: 60), 3: Par(a: 20, b: 0)], segundos: 2)
    ver("rendimiento: red por programa, sin negativos", rp[1]?.baja == 100 && rp[1]?.sube == 0 && rp[2]?.baja == 0 && rp[2]?.sube == 5 && rp[3]?.baja == 10 && redPorPid([:], [1: Par(a: 1, b: 1)], segundos: 0).isEmpty)
    // Batería
    let b = interpretarBateria(["BatteryInstalled": true, "ExternalConnected": false, "IsCharging": false, "Voltage": 12_000, "Amperage": -1000, "CycleCount": 7, "PowerTelemetryData": ["SystemLoad": 9500]], ["Type": "InternalBattery", "Is Present": true, "Current Capacity": 40, "Max Capacity": 80, "Time to Empty": 90])
    ver("rendimiento: batería", b == DatosBateria(carga: 50, enchufado: false, cargando: false, vatiosBateria: -12, vatiosMac: 9.5, ciclos: 7, aviso: nil, minutos: 90))
    ver("rendimiento: batería sin algunas claves", { let x = interpretarBateria([:], ["Current Capacity": 5, "Max Capacity": 0, "Power Source State": "AC Power"]); return x?.carga == nil && x?.vatiosMac == nil && x?.ciclos == nil && x?.enchufado == true && x?.minutos == nil }())
    ver("rendimiento: Mac sin batería", interpretarBateria(nil, nil) == nil && interpretarBateria(["BatteryInstalled": false], nil) == nil && Recurso.energia.valor(Muestra()) == "Sin batería" && !Recurso.energia.detalle(Muestra()).contains("Batería"))

    // El lector entero, con un Mac inventado.
    var paso = 0, despierto = 0.0, total = 0.0, conTics = true, redes = 0
    var f = Fuentes()
    f.relojes = { (despierto, total) }
    f.tics = { conTics ? [t(UInt32(paso) * 50, 0, UInt32(paso) * 50)] : [] }
    f.gpu = { UsoGPU() }; f.clientes = { [:] }; f.ram = { nil }; f.volumenes = { [] }; f.bateria = { nil }; f.termico = { 0 }; f.temp = { _, _ in Temperaturas() }
    f.discos = { ["d": Par(a: UInt64(paso) * 1000, b: 0)] }; f.interfaces = { inter(91, 100_000 + UInt64(paso) * 10) }
    f.nettop = { redes += 1; return [4: Par(a: UInt64(paso) * 500, b: 0)] }
    let l = LectorRend(f)
    func avanzar(_ s: Double, sueño: Double = 0) -> Muestra { paso += 1; despierto += s; total += s + sueño; return l.leer(porPrograma: false, cadaRed: 60) }
    let m1 = avanzar(30), m2 = avanzar(30), m3 = avanzar(30)
    ver("rendimiento: la primera lectura no inventa ceros", m1.corte && m1.cpu == nil && m1.lee == nil && m1.sube == nil && m1.baja == nil)
    ver("rendimiento: segunda lectura", casi(m2.cpu?.total, 50) && casi(m2.lee, 1000 / 30) && casi(m2.sube, 1000 / 30) && m2.baja == nil && m2.gpu.uso == nil)
    ver("rendimiento: la bajada sale de nettop y se dice que es un mínimo", casi(m3.baja, 1000 / 60) && m3.bajaEsMinimo && redes == 2)
    let m4 = avanzar(30, sueño: 3600), m5 = avanzar(30)
    ver("rendimiento: si el Mac durmió, ese tramo queda en blanco", m4.corte && m4.cpu == nil && m4.lee == nil && m4.baja == nil && !m5.corte && casi(m5.lee, 1000 / 30))
    conTics = false
    ver("rendimiento: si falla una lectura, las demás siguen", { let x = avanzar(30); return x.cpu == nil && casi(x.lee, 1000 / 30) }())
    let igual = l.leer(porPrograma: false, cadaRed: 60)
    ver("rendimiento: dos lecturas a la vez no dividen por cero", igual.lee == nil && igual.sube == nil)

    // Historial
    let hoy = 1_800_000_000.0
    func punto(_ s: Double, _ cpu: Double?, _ presion: Double? = 0) -> PuntoRend { var x = PuntoRend(t: hoy + s, v: Array(repeating: nil, count: Serie.allCases.count)); x.v[Serie.cpu.rawValue] = cpu; x.v[Serie.presion.rawValue] = presion; return x }
    var h = HistorialRend([], ahora: hoy)
    for s in stride(from: 0.0, to: 300, by: 2) where !(100..<220).contains(s) { h.meter(punto(s, s == 40 ? nil : 10)) }
    let tr = h.tramos(.cpu, .cinco, ahora: hoy + 298)
    ver("rendimiento: los huecos cortan la gráfica", tr.count == 3 && tr[0].count == 20 && h.tramos(.gpu, .cinco, ahora: hoy + 298).isEmpty)
    h = HistorialRend([], ahora: hoy)
    for (s, c, p) in [(0.0, 10.0, 0.0), (20, 20, 2), (40, 30, 0), (60, 90, 0)] { h.meter(punto(s, c, p)) }
    ver("rendimiento: media por minuto, y lo peor en la presión", h.minutos.count == 1 && h.minutos[0][.cpu] == 20 && h.minutos[0][.presion] == 2 && h.paraGuardar.count == 2)
    h = HistorialRend([], ahora: hoy)
    for i in 0..<3000 { h.meter(punto(Double(i) * 60, 5)) }
    ver("rendimiento: como mucho 24 horas", h.minutos.count <= 1440 && h.paraGuardar.count <= 1440 && h.recientes.count <= 11 && h.tramos(.cpu, .dia, ahora: hoy + 2999 * 60).map(\.count).reduce(0, +) <= 290 && h.tramos(.cpu, .dia, ahora: hoy + 2999 * 60).count == 1)
    ver("rendimiento: el historial guardado ocupa poco", ((try? JSONEncoder().encode(h.paraGuardar).count) ?? .max) < 400_000)
    ver("rendimiento: al cargar se descarta lo viejo, lo futuro y lo mal formado", HistorialRend([punto(-90_000, 1), punto(-60, 1), punto(500, 1), PuntoRend(t: hoy - 5, v: [1])], ahora: hoy).minutos.count == 1)
    h.meter(punto(0, 5))
    ver("rendimiento: si se atrasa el reloj no se mezcla", h.recientes.count == 1 && h.minutos.allSatisfy { $0.t < hoy })

    // Avisos
    func muestra(_ min: Double, presion: Int? = 1, libre: Double = 500, carga: Int? = 80, enchufado: Bool = true, cpu: Double = 100, termico: Int = 0, corte: Bool = false) -> Muestra {
        var x = Muestra(); x.fecha = Date(timeIntervalSince1970: hoy + min * 60); x.corte = corte; x.termico = termico
        x.ram = DatosRAM(total: 16, usada: 15, presion: presion); x.volumenes = [Volumen(ruta: "/", total: 1e12, libre: libre * 1e9)]
        x.bateria = DatosBateria(carga: carga, enchufado: enchufado); x.cpu = UsoCPU(total: cpu, usuario: cpu, sistema: 0, nucleos: []); x.gpu = UsoGPU(uso: 100)
        return x
    }
    let aj = AjustesRend()
    var w = VigiaRend()
    func pasa(_ x: Muestra, _ a: AjustesRend? = nil) -> [String] { w.ver(x, a ?? aj).map(\.clave) }
    ver("rendimiento: procesador y gráfica al máximo no avisan por defecto", (0..<20).allSatisfy { pasa(muestra(Double($0))).isEmpty })
    ver("rendimiento: una subida breve de presión no avisa", pasa(muestra(20, presion: 4)).isEmpty && pasa(muestra(21, presion: 4)).isEmpty && pasa(muestra(21.5, presion: 2)).isEmpty && pasa(muestra(23, presion: 4)).isEmpty)
    ver("rendimiento: presión crítica sostenida avisa una vez", pasa(muestra(24, presion: 4)).isEmpty && pasa(muestra(25, presion: 4)) == ["presion"] && (26..<200).allSatisfy { pasa(muestra(Double($0), presion: 4)).isEmpty })
    ver("rendimiento: si se arregla y vuelve, avisa otra vez", (200..<204).allSatisfy { pasa(muestra(Double($0))).isEmpty } && (204...206).flatMap { pasa(muestra(Double($0), presion: 4)) } == ["presion"])
    ver("rendimiento: pero no antes de una hora", (207..<211).allSatisfy { pasa(muestra(Double($0))).isEmpty } && (211...220).allSatisfy { pasa(muestra(Double($0), presion: 4)).isEmpty })
    w = VigiaRend()
    ver("rendimiento: sin dato no se avisa", (0..<9).allSatisfy { pasa(muestra(Double($0), presion: nil, carga: nil, enchufado: false)).isEmpty })
    ver("rendimiento: disco, batería y temperatura", Set((10...13).flatMap { pasa(muestra(Double($0), libre: 19, carga: 15, enchufado: false, termico: 2)) }) == ["disco", "bateria", "termico"])
    w = VigiaRend()
    ver("rendimiento: con cargador la batería baja no avisa", (0..<9).allSatisfy { pasa(muestra(Double($0), carga: 5)).isEmpty })
    ver("rendimiento: dormir reinicia la cuenta", pasa(muestra(20, presion: 4)).isEmpty && pasa(muestra(500, presion: 4, corte: true)).isEmpty && pasa(muestra(502, presion: 4)) == ["presion"])
    var con = aj; con.cpu = true; con.gpu = true; con.disco = false; w = VigiaRend()
    ver("rendimiento: los avisos se pueden elegir", (0...2).flatMap { pasa(muestra(Double($0), libre: 1), con) } == ["cpu", "gpu"])
    let raro = try? JSONDecoder().decode(AjustesRend.self, from: Data(#"{"discoGB":-4,"presion":"x","minutos":9999,"cpu":true}"#.utf8))
    ver("rendimiento: ajustes incompletos o dañados", raro?.discoGB == 1 && raro?.presion == true && raro?.minutos == 30 && raro?.cpu == true && raro?.gpu == false)

    // Programas y proyectos
    func p(_ pid: Int, _ ruta: String, _ cpu: Double, _ mb: Double, lee: Double? = nil) -> Proceso { var x = Proceso(pid: pid, ppid: 1, usuario: "ana", cpu: cpu, mb: mb, tiempo: "1", ruta: ruta, huella: true); x.lee = lee; x.escribe = lee; return x }
    var e = Estado()
    e.procesos = [p(1, "/Applications/Uno.app/Contents/MacOS/Uno", 10, 5, lee: 7), p(2, "/Applications/Uno.app/Contents/Frameworks/Uno Helper.app/Contents/MacOS/Uno Helper", 30, 50, lee: 3), p(3, "/usr/bin/dos", 1, 1),
                  Proceso(pid: 4, ppid: 1, usuario: "ana", cpu: 0, mb: 0, tiempo: "1", ruta: "", zombi: true)]
    var mm = Muestra(); mm.gpuPid = [2: 40]; mm.redPid = [1: (100, 5)]
    let pr = porPrograma(e.procesos, mm), uno = pr.first { $0.nombre == "Uno" }
    ver("rendimiento: una app y sus ayudantes cuentan juntos", pr.count == 2 && uno?.procesos == 2 && uno?.cpu == 40 && uno?.mb == 55 && uno?.lee == 10 && uno?.gpu == 40 && uno?.baja == 100 && uno?.pid == 2 && pr.first { $0.nombre == "dos" }?.conDisco == false)
    var inv = Inventario(); inv.proyecto = "Biblioteca"; var otro = Inventario(); otro.proyecto = "Recetas"
    e.inventario.grupos = [GrupoInv(inv: inv), GrupoInv(inv: otro)]; e.inventario.deProyecto = [2: "Biblioteca", 3: "Biblioteca", 4: "Biblioteca"]
    let py = porProyecto(e, mm)
    // % del Mac entero
    ver("% del Mac: seis copias a 92 % de un núcleo, con 8 núcleos", enDelMac(552, nucleos: 8) == "69 %" && enDelMac(552, nucleos: 10) == "55 %")
    ver("% del Mac: nunca más de 100 ni menos de 0", enDelMac(900, nucleos: 8) == "100 %" && enDelMac(-3, nucleos: 8) == "0 %" && enDelMac(50, nucleos: 0) == "50 %")
    ver("% del Mac: lo pequeño no sale como 0", enDelMac(0.01, nucleos: 8).hasPrefix("<0") && enDelMac(0, nucleos: 8) == "0 %" && enDelMac(0.84, nucleos: 8).hasSuffix("1 %") && enDelMac(0.84, nucleos: 8).count == 5 && enDelMac(79.9, nucleos: 8) == "10 %")
    ver("% del Mac: sin dato", enDelMac(nil) == noDisponible && enDelMac(.nan) == noDisponible && nucleosDelMac == ProcessInfo.processInfo.processorCount)
    var seis = Estado(); seis.procesos = (1...6).map { Proceso(pid: $0, ppid: 1, usuario: "ana", cpu: 92, mb: 71, tiempo: "", ruta: "/x/calculo") } + [Proceso(pid: 9, ppid: 1, usuario: "ana", cpu: 5, mb: 1, tiempo: "", ruta: "/x/solo")]
    let cs = porPrograma(seis.procesos, Muestra()).sorted { $0.cpu > $1.cpu }
    ver("% del Mac: copias entre paréntesis solo si hay más de una", cs.map(\.conCopias) == ["calculo (6)", "solo"] && enDelMac(cs[0].cpu, nucleos: 8) == "69 %")
    // El propio Monitor: él, sus herramientas vivas y el acumulado de las terminadas, sin contar nada dos veces
    func pq(_ pid: Int, _ ppid: Int, _ cpu: Double, _ mb: Double) -> Proceso { Proceso(pid: pid, ppid: ppid, usuario: "yo", cpu: cpu, mb: mb, tiempo: "", ruta: "/x/\(pid)", huella: true) }
    var ep = Estado(); ep.procesos = [pq(50, 1, 0.8, 100), pq(51, 50, 30, 5), pq(52, 51, 9, 2), pq(53, 50, 40, 7), pq(60, 1, 20, 9), pq(61, 1, 70, 3)]
    ep.inventario.grupos = e.inventario.grupos; ep.inventario.deProyecto = [53: "Biblioteca", 60: "Biblioteca"]
    var mp = Muestra(); mp.hijosCPU = 0.2
    let mio = propio(ep, mp, yo: 50), suyo = porProyecto(ep, mp, yo: 50).first { $0.nombre == "Biblioteca" }
    ver("propio: suma la app y sus herramientas sin contarlas dos veces", casi(mio.cpu, 1.0) && mio.mb == 107 && mio.procesos == 3 && !mio.sinCPU)
    ver("propio: no quita procesos a un proyecto ni coge ajenos", casi(suyo?.cpu, 60) && suyo?.procesos == 2)
    ep.inventario.deProyecto = [50: "Biblioteca", 51: "Biblioteca", 52: "Biblioteca", 60: "Biblioteca"]
    ver("propio: abierto desde un proyecto, cuenta una sola vez", propio(ep, mp, yo: 50).procesos == 4 && porProyecto(ep, mp, yo: 50).first { $0.nombre == "Biblioteca" }?.procesos == 1)
    mp.hijosCPU = nil
    ver("propio: sin medida sale sin dato, no 0", propio(ep, mp, yo: 50).sinCPU && propio(Estado(), Muestra(), yo: 50).sinCPU)
    var hs: [(t: Double, s: Double)] = [(0, 5)]
    let h0 = mediaHijos(&hs); hs.append((30, 5.3)); let h1 = mediaHijos(&hs)
    for k in 1...20 { hs.append((30 + Double(k) * 30, 5.3)); _ = mediaHijos(&hs) }
    ver("propio: media del último minuto y lista corta", h0 == nil && casi(h1, 1) && casi(mediaHijos(&hs), 0) && hs.count <= 3)
    let antesHijos = Fuentes().hijos() ?? -1
    _ = ejecutar("/bin/ps", ["-axo", "pid,%cpu,comm"])
    ver("propio: el sistema suma las herramientas terminadas", (Fuentes().hijos() ?? -1) > antesHijos && antesHijos >= 0)
    ver("rendimiento: consumo por proyecto", py.map(\.nombre) == ["Biblioteca", "Recetas"] && py[0].cpu == 31 && py[0].procesos == 2 && py[0].gpu == 40 && py[1].procesos == 0)
    ver("rendimiento: textos y escalas", enBytes(999) == "999 B" && enBytes(999_600).hasSuffix("MB") && enBytes(0) == "0 B" && enVelocidad(nil) == noDisponible && topeRedondo(0, minimo: 10) == 10 && topeRedondo(11, minimo: 1) == 20 && topeRedondo(2e6, minimo: 1) == 2e6 && enDuracion(90_000) == "1 día y 1 h")

    // Guardar y volver a leer, y lo que hay de verdad en este Mac.
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("monitor-prueba-" + UUID().uuidString)
    try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let lr = LectorRend(), archivo = tmp.appendingPathComponent("rendimiento.json")
    try? Data("roto".utf8).write(to: archivo)
    let mo = MotorRend(carpeta: tmp, lector: lr)
    mo.arrancar(); mo.ajustar(con); mo.guardarYa()
    var leidos: AjustesRend?
    let m2o = MotorRend(carpeta: tmp, lector: LectorRend(f)), listo = DispatchSemaphore(value: 0)
    m2o.alCambiar = { leidos = $0.ajustes; listo.signal() }
    m2o.arrancar(); m2o.ver(.otra); _ = listo.wait(timeout: .now() + 10)
    ver("rendimiento: se guarda y se recupera, y un archivo dañado se aparta", leidos == con && FileManager.default.fileExists(atPath: archivo.path + ".dañado"))
    let real = LectorRend()
    _ = real.leer(porPrograma: true, cadaRed: 0); usleep(600_000)
    let x = real.leer(porPrograma: true, cadaRed: 0)
    ver("rendimiento: lectura real dentro de lo posible", (x.cpu.map { 0...100 ~= $0.total } ?? false) && (x.ram.map { $0.usada > 100 && $0.usada < $0.total * 1.5 } ?? false) && x.volumenes.first?.ruta == "/" && x.encendido > 0)
}

/// Compara con las herramientas de macOS. No enseña nombres de programas. Uso: monitor --rendimiento [muestras]
func informeRendimiento(_ veces: Int) {
    func n(_ x: Double?, _ d: Int = 1) -> String { x.map { String(format: "%.\(d)f", $0) } ?? "sin dato" }
    let l = LectorRend(), t = leerClasesNucleo(total: leerTics().count)
    print("núcleos: \(leerTics().count), rendimiento \(t.rendimiento), eficiencia \(t.eficiencia)")
    _ = l.leer(porPrograma: true, cadaRed: 0)
    for _ in 0..<max(1, veces) {
        let a = leerTics(), d0 = leerDiscos(), t0 = Date()
        // El dato total de la gráfica es de un instante: se toma muchas veces para compararlo con la media.
        var fin = false, instantes: [Double] = []
        let hilo = DispatchGroup()
        DispatchQueue.global().async(group: hilo) { while !fin { if let u = leerGPU().uso { instantes.append(u) }; usleep(100_000) } }
        // iostat mide el mismo rato que nosotros; su primera línea es la media desde que se encendió.
        let io = ejecutar("/usr/sbin/iostat", ["-dC", "-K", "-n", "1", "-w", "5", "-c", "2"]).salida.split(separator: "\n").last.map { $0.split(separator: " ").compactMap { Double($0) } } ?? []
        fin = true; hilo.wait()
        let s = Date().timeIntervalSince(t0), b = leerTics(), d1 = leerDiscos(), disco = ritmo(d0, d1, segundos: s), cpu = usoCPU(a, b)
        let x = l.leer(porPrograma: true, cadaRed: 0)
        print("cpu \(n(cpu?.total)) (iostat \(io.count >= 6 ? n(100 - io[5]) : "?")) | disco MB/s \(n(disco.map { ($0.a + $0.b) / 1_048_576 }, 2)) (iostat \(io.count >= 3 ? n(io[2], 2) : "?")) | gpu \(n(x.gpu.uso)) (media de \(instantes.count) lecturas del controlador \(n(instantes.isEmpty ? nil : instantes.reduce(0, +) / Double(instantes.count)))) | red KB/s baja \(n(x.baja.map { $0 / 1000 }))\(x.bajaEsMinimo ? " mín" : "") sube \(n(x.sube.map { $0 / 1000 })) | térmico \(x.termico)")
        if let r = x.ram { print("  ram: apps \(Int(r.apps)) reservada \(Int(r.reservada)) comprimida \(Int(r.comprimida)) caché \(Int(r.cache)) swap \(n(r.swap)) presión \(r.presion ?? -1)") }
        if let q = x.bateria { print("  batería \(q.carga ?? -1) %, enchufado \(q.enchufado), cargando \(q.cargando), Mac \(n(q.vatiosMac)) W, batería \(n(q.vatiosBateria)) W, ciclos \(q.ciclos ?? -1)") }
    }
    print("volúmenes: \(leerVolumenes().map { "\(enBytes($0.libre)) de \(enBytes($0.total))\($0.soloLectura ? " (solo lectura)" : "")" })")
}
