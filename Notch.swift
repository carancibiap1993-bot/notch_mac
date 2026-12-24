// Notch — Isla Dinámica para el notch del Mac.
// App nativa SwiftUI + AppKit. Se compila con build.sh (sin abrir Xcode).
// Nota: no usa @State (en algunas versiones de macOS requiere Xcode completo);
// todo el estado vive en ObservableObject.

import SwiftUI
import AppKit
import IOKit.ps
import UniformTypeIdentifiers

// MARK: - Actividades

enum Tipo: String, CaseIterable, Identifiable {
    case grabacion, musica, bateria, turno, bandeja, ejemplo
    var id: String { rawValue }
    /// Cuál se muestra en las orejas cuando hay varias (menor = más importante)
    var prioridad: Int {
        switch self {
        case .grabacion, .ejemplo: return 0
        case .musica: return 1
        case .bateria: return 2
        case .bandeja: return 3
        case .turno: return 4
        }
    }
    var nombre: String {
        switch self {
        case .grabacion: return "Grabación"
        case .musica: return "Música"
        case .turno: return "Turno"
        case .bandeja: return "Bandeja de archivos"
        case .bateria: return "Batería"
        case .ejemplo: return "Ejemplo"
        }
    }
}

struct Actividad: Identifiable {
    let id: Tipo
    var titulo: String
    var subtitulo: String = ""
    var valor: String = ""
    var progreso: Double? = nil
    var imagen: NSImage? = nil
    var activo: Bool = true          // música: sonando o en pausa
    var appID: String? = nil         // app de origen (para ocultarla si está en primer plano)
}

enum Modo { case reposo, orejas, bajo, expandido }

// MARK: - Medidas

enum Medida {
    static let alturaTarjeta: CGFloat = 56
    static let separacion: CGFloat = 6
    static let anchoPanel: CGFloat = 368
    static let curva: CGFloat = 6        // curvatura superior que funde la isla con la barra
    static let guarda: CGFloat = 6      // distancia mínima a menús e íconos
    static let lienzo = CGSize(width: 760, height: 420)
}

// MARK: - Modelo

final class Modelo: ObservableObject {
    @Published var actividades: [Actividad] = []
    @Published var ocultas: Set<Tipo> = []
    @Published var permitidas: Set<Tipo>
    @Published var expandido = false
    @Published var tarjetaBajoMouse: Tipo? = nil
    @Published var tarjetaPresionada: Tipo? = nil
    @Published var soltando = false
    @Published var archivos: [URL] = []
    @Published var diasTrabajo = 7
    @Published var diasDescanso = 7
    @Published var inicioTurno = Date()     // un primer día de turno cualquiera (referencia del ciclo)
    @Published var espacioOreja: CGFloat = 0
    @Published var espacioIzq: CGFloat = 0
    @Published var espacioDer: CGFloat = 0
    @Published var diagnostico = "midiendo…"
    @Published var notch = CGSize(width: 185, height: 32)
    @Published var appActiva: String? = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    @Published var franjaVisible = false
    @Published var permisoAccesibilidad = AXIsProcessTrusted()
    private var turnoFranja = 0

    private let prefs = UserDefaults.standard

    init() {
        if let guardadas = prefs.array(forKey: "permitidas2") as? [String] {
            permitidas = Set(guardadas.compactMap { Tipo(rawValue: $0) })
        } else {
            permitidas = Set(Tipo.allCases)
        }
        permitidas.insert(.ejemplo)
        // Turno: por defecto 7x7 con primer día de turno el miércoles 14-10-2026
        if prefs.object(forKey: "diasTrabajo") != nil {
            diasTrabajo = prefs.integer(forKey: "diasTrabajo")
            diasDescanso = prefs.integer(forKey: "diasDescanso")
            inicioTurno = Date(timeIntervalSince1970: prefs.double(forKey: "inicioTurno"))
        } else {
            var c = DateComponents(); c.year = 2026; c.month = 10; c.day = 14
            inicioTurno = Calendar.current.date(from: c) ?? Date()
        }
        archivos = (prefs.stringArray(forKey: "bandeja") ?? [])
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: Turno
    func fijarPatron(_ trabajo: Int, _ descanso: Int) {
        diasTrabajo = trabajo; diasDescanso = descanso
        guardarTurno()
    }
    /// "Hoy es mi primer día de turno" / "Hoy es mi primer día de descanso"
    func alinearHoy(enTurno: Bool) {
        let hoy = Calendar.current.startOfDay(for: Date())
        inicioTurno = enTurno ? hoy : Calendar.current.date(byAdding: .day, value: -diasTrabajo, to: hoy)!
        guardarTurno()
    }
    private func guardarTurno() {
        prefs.set(diasTrabajo, forKey: "diasTrabajo")
        prefs.set(diasDescanso, forKey: "diasDescanso")
        prefs.set(inicioTurno.timeIntervalSince1970, forKey: "inicioTurno")
        FuenteTurno.actualizar(self)
    }

    // MARK: Bandeja de archivos
    func agregarArchivos(_ urls: [URL]) {
        for u in urls where !archivos.contains(u) { archivos.append(u) }
        guardarBandeja()
    }
    func vaciarBandeja() {
        archivos.removeAll()
        guardarBandeja()
    }
    private func guardarBandeja() {
        prefs.set(archivos.map { $0.path }, forKey: "bandeja")
        if archivos.isEmpty {
            quitar(.bandeja)
        } else {
            let n = archivos.count
            poner(Actividad(id: .bandeja, titulo: n == 1 ? archivos[0].lastPathComponent : "\(n) archivos",
                            subtitulo: "Arrástralos donde quieras", valor: "\(n)"))
        }
    }
    func iniciarBandeja() { if !archivos.isEmpty { guardarBandeja() } }

    var visibles: [Actividad] {
        actividades.filter {
            permitidas.contains($0.id) && !ocultas.contains($0.id)
                // como en el iPhone: si la app de origen está en primer plano, no se repite en el notch
                && !($0.appID != nil && $0.appID == appActiva)
        }
        .sorted { $0.id.prioridad < $1.id.prioridad }
    }

    /// Cuando no hay espacio a los lados, la franja inferior se muestra solo unos segundos.
    func mostrarFranjaTemporal() {
        turnoFranja += 1
        let turno = turnoFranja
        withAnimation(resorte) { franjaVisible = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, self.turnoFranja == turno else { return }
            withAnimation(self.resorte) { self.franjaVisible = false }
        }
    }

    /// Ancho que necesita cada "oreja" (a cada lado del notch) para la actividad principal.
    var orejaNecesaria: CGFloat {
        guard let a = visibles.first else { return 0 }
        switch a.id {
        case .grabacion, .ejemplo: return 66
        case .bateria, .turno, .bandeja: return 44
        case .musica: return 34
        }
    }

    /// Anchos posibles de cada lado, del más completo al más compacto.
    static func anchos(_ t: Tipo, izquierda: Bool) -> [CGFloat] {
        switch (t, izquierda) {
        case (.grabacion, true), (.ejemplo, true): return [66, 26]
        default: return [40, 26]
        }
    }
    /// Cada lado usa lo que tenga libre: el izquierdo suele tener mucho más espacio.
    private func oreja(izquierda: Bool) -> CGFloat {
        guard let a = visibles.first else { return 0 }
        let libre = izquierda ? espacioIzq : espacioDer
        return Modelo.anchos(a.id, izquierda: izquierda).first { $0 <= libre } ?? 0
    }
    var orejaIzq: CGFloat { oreja(izquierda: true) }
    var orejaDer: CGFloat { oreja(izquierda: false) }
    /// Corrimiento horizontal de la isla cuando un lado es más ancho que el otro
    var desplazamiento: CGFloat { modo == .orejas ? (orejaDer - orejaIzq) / 2 : 0 }

    var modo: Modo {
        if expandido { return .expandido }
        if visibles.isEmpty { return .reposo }
        if orejaIzq > 0 && orejaDer > 0 { return .orejas }
        return franjaVisible ? .bajo : .reposo
    }

    var tamano: CGSize {
        switch modo {
        case .reposo:
            return notch
        case .orejas:
            return CGSize(width: notch.width + orejaIzq + orejaDer, height: notch.height)
        case .bajo:
            return CGSize(width: notch.width, height: notch.height + 24)
        case .expandido:
            let n = CGFloat(soltando ? visibles.count + 1 : visibles.count)
            let contenido = n == 0 ? 30 : n * Medida.alturaTarjeta + (n - 1) * Medida.separacion
            return CGSize(width: Medida.anchoPanel, height: notch.height + 6 + contenido + 12)
        }
    }

    var radio: CGFloat {
        switch modo {
        case .reposo, .orejas: return 10
        case .bajo: return 14
        case .expandido: return 26
        }
    }

    // ----- Acciones -----

    let resorte = Animation.spring(response: 0.45, dampingFraction: 0.82)

    func poner(_ a: Actividad, avisoImportante: Bool = false) {
        if let i = actividades.firstIndex(where: { $0.id == a.id }) {
            actividades[i] = a
            if avisoImportante {
                withAnimation(resorte) { _ = ocultas.remove(a.id) }
                mostrarFranjaTemporal()
            }
        } else {
            withAnimation(resorte) {
                actividades.append(a)
                ocultas.remove(a.id)
            }
            mostrarFranjaTemporal()
        }
    }

    func quitar(_ t: Tipo) {
        withAnimation(resorte) {
            actividades.removeAll { $0.id == t }
            ocultas.remove(t)
        }
    }

    func ocultar(_ t: Tipo) {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
            _ = ocultas.insert(t)
            if tarjetaBajoMouse == t { tarjetaBajoMouse = nil }
        }
    }

    /// Tocar una tarjeta abre la app de donde viene esa actividad.
    func abrir(_ a: Actividad) {
        let ws = NSWorkspace.shared
        switch a.id {
        case .musica:
            if let id = a.appID, let url = ws.urlForApplication(withBundleIdentifier: id) {
                ws.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
        case .bateria:
            if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") { ws.open(url) }
        case .bandeja:
            if !archivos.isEmpty { ws.activateFileViewerSelecting(archivos) }
        case .turno, .grabacion, .ejemplo:
            break   // se conecta en la fase 3
        }
    }

    func ocultarTodo() {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.88)) {
            visibles.forEach { ocultas.insert($0.id) }
        }
    }

    func mostrarEnNotch(_ t: Tipo) -> Bool { permitidas.contains(t) && !ocultas.contains(t) }

    func fijarMostrar(_ t: Tipo, _ valor: Bool) {
        withAnimation(resorte) {
            if valor {
                permitidas.insert(t)
                ocultas.remove(t)
            } else {
                permitidas.remove(t)
            }
        }
        prefs.set(permitidas.map { $0.rawValue }, forKey: "permitidas2")
    }
}

// MARK: - Forma de la isla

/// Rectángulo con esquinas inferiores redondeadas y curvas superiores que se funden con la barra.
struct FormaIsla: Shape {
    var radio: CGFloat
    var curva: CGFloat = Medida.curva

    var animatableData: CGFloat {
        get { radio }
        set { radio = newValue }
    }

    func path(in r: CGRect) -> Path {
        let f = curva
        let rr = min(radio, (r.height) / 2, (r.width - 2 * f) / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + f, y: r.minY + f), control: CGPoint(x: r.minX + f, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + f, y: r.maxY - rr))
        p.addQuadCurve(to: CGPoint(x: r.minX + f + rr, y: r.maxY), control: CGPoint(x: r.minX + f, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - f - rr, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - f, y: r.maxY - rr), control: CGPoint(x: r.maxX - f, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - f, y: r.minY + f))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - f, y: r.minY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Piezas visuales

struct Onda: View {
    let color: Color
    var barras = 5

    var body: some View {
        TimelineView(.animation) { contexto in
            let t = contexto.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(0..<barras, id: \.self) { i in
                    let fase = t * 6.5 + Double(i) * 0.9
                    Capsule()
                        .fill(color)
                        .frame(width: 2, height: 3 + 9 * CGFloat((sin(fase) + 1) / 2))
                }
            }
            .frame(height: 12)
        }
    }
}

struct PuntoGrabando: View {
    var body: some View {
        TimelineView(.animation) { contexto in
            let t = contexto.date.timeIntervalSinceReferenceDate
            Circle()
                .fill(Color(red: 1, green: 0.27, blue: 0.23))
                .frame(width: 7, height: 7)
                .background(Circle().fill(Color.red.opacity(0.18)).frame(width: 13, height: 13))
                .opacity(0.6 + 0.4 * (sin(t * 4.5) + 1) / 2)
        }
    }
}

/// Fondo de vidrio para las tarjetas.
struct Vidrio: ViewModifier {
    var radio: CGFloat = 18
    func body(content: Content) -> some View {
        content.background(
            RoundedRectangle(cornerRadius: radio, style: .continuous)
                .fill(LinearGradient(colors: [Color.white.opacity(0.085), Color.white.opacity(0.035)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(
                    RoundedRectangle(cornerRadius: radio, style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0.05)],
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.5)
                )
        )
    }
}

struct BotonVidrio: View {
    let texto: String?
    let icono: String?
    var tinte: Color? = nil
    let accion: () -> Void

    var body: some View {
        Button(action: accion) {
            Group {
                if let texto {
                    Text(texto).font(.system(size: 12, weight: .medium)).padding(.horizontal, 13).frame(height: 28)
                } else if let icono {
                    Image(systemName: icono).font(.system(size: 12, weight: .semibold)).frame(width: 30, height: 30)
                }
            }
            .foregroundStyle(tinte.map { $0.opacity(0.95) } ?? Color.white)
            .background(
                Capsule().fill((tinte ?? .white).opacity(tinte == nil ? 0.10 : 0.20))
                    .overlay(Capsule().strokeBorder((tinte ?? .white).opacity(0.3), lineWidth: 0.5))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(Pulsacion())
    }
}

/// Al presionar: se hunde y se ilumina, y vuelve con un pequeño rebote.
struct Pulsacion: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.82 : 1)
            .brightness(configuration.isPressed ? 0.25 : 0)
            .animation(configuration.isPressed
                       ? .easeOut(duration: 0.08)
                       : .spring(response: 0.32, dampingFraction: 0.45), value: configuration.isPressed)
    }
}

/// Transición de salida estilo macOS: se encoge, se desenfoca y se desvanece.
struct Desvanecer: ViewModifier {
    let cantidad: CGFloat
    func body(content: Content) -> some View {
        content
            .scaleEffect(1 - 0.14 * cantidad)
            .blur(radius: 8 * cantidad)
            .opacity(Double(1 - cantidad))
    }
}

extension AnyTransition {
    static var desvanecer: AnyTransition {
        .modifier(active: Desvanecer(cantidad: 1), identity: Desvanecer(cantidad: 0))
    }
}

// MARK: - Tarjetas

struct Tarjeta: View {
    let a: Actividad
    @ObservedObject var m: Modelo

    var body: some View {
        HStack(spacing: 11) {
            icono
            VStack(alignment: .leading, spacing: 2) {
                Text(a.titulo).font(.system(size: 13, weight: .medium)).lineLimit(1)
                if let p = a.progreso {
                    BarraProgreso(valor: p).frame(height: 4).padding(.top, 4)
                } else if !a.subtitulo.isEmpty {
                    Text(a.subtitulo).font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.55)).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            derecha
        }
        .padding(.horizontal, 12)
        .frame(width: Medida.anchoPanel - 24, height: Medida.alturaTarjeta)
        .modifier(Vidrio())
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .brightness(m.tarjetaPresionada == a.id ? 0.08 : (m.tarjetaBajoMouse == a.id ? 0.03 : 0))
        .scaleEffect(m.tarjetaPresionada == a.id ? 0.95 : (m.tarjetaBajoMouse == a.id ? 1.015 : 1))
        .animation(m.tarjetaPresionada == a.id
                   ? .easeOut(duration: 0.1)
                   : .spring(response: 0.38, dampingFraction: 0.5), value: m.tarjetaPresionada)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: m.tarjetaBajoMouse)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in if m.tarjetaPresionada != a.id { m.tarjetaPresionada = a.id } }
                .onEnded { v in
                    m.tarjetaPresionada = nil
                    // solo abre si soltaste dentro de la tarjeta (como un botón de macOS)
                    if abs(v.translation.width) < 30 && abs(v.translation.height) < 20 { m.abrir(a) }
                },
            including: a.id == .bandeja ? .subviews : .all
        )
        .overlay(alignment: .topTrailing) {
            Button { m.ocultar(a.id) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .frame(width: 20, height: 20)
                    .background(
                        Circle().fill(Color.white.opacity(0.10))
                            .overlay(Circle().strokeBorder(
                                LinearGradient(colors: [Color.white.opacity(0.4), Color.white.opacity(0.08)],
                                               startPoint: .top, endPoint: .bottom), lineWidth: 0.5))
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(Pulsacion())
            .offset(x: 6, y: -6)
            .opacity(m.tarjetaBajoMouse == a.id ? 1 : 0)
            .scaleEffect(m.tarjetaBajoMouse == a.id ? 1 : 0.6)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: m.tarjetaBajoMouse)
        }
        .onHover { dentro in
            if dentro { m.tarjetaBajoMouse = a.id } else if m.tarjetaBajoMouse == a.id { m.tarjetaBajoMouse = nil }
        }
    }

    @ViewBuilder var icono: some View {
        switch a.id {
        case .grabacion, .ejemplo: PuntoGrabando().frame(width: 14)
        case .bateria: Image(systemName: "bolt.fill").foregroundStyle(Color.green).frame(width: 18)
        case .turno:
            Image(systemName: a.activo ? "hammer.fill" : "house.fill")
                .foregroundStyle(a.activo ? Color.colorTurno : Color.colorDescanso).frame(width: 18)
        case .bandeja: Image(systemName: "tray.full.fill").foregroundStyle(Color.white.opacity(0.85)).frame(width: 18)
        case .musica:
            Portada(imagen: a.imagen, lado: 34, radio: 9)
        }
    }

    @ViewBuilder var derecha: some View {
        switch a.id {
        case .grabacion, .ejemplo:
            Text(a.valor).font(.system(size: 15, weight: .medium)).monospacedDigit()
            BotonVidrio(texto: "Detener", icono: nil, tinte: Color(red: 1, green: 0.35, blue: 0.3)) {
                m.quitar(a.id)
            }
        case .musica:
            if a.activo { Onda(color: Color(red: 0.9, green: 0.85, blue: 0.75), barras: 4).padding(.trailing, 2) }
            HStack(spacing: 4) {
                BotonVidrio(texto: nil, icono: "backward.fill") { Musica.shared.comando(.anterior, app: a.appID) }
                BotonVidrio(texto: nil, icono: a.activo ? "pause.fill" : "play.fill") { Musica.shared.comando(.reproducirPausar, app: a.appID) }
                BotonVidrio(texto: nil, icono: "forward.fill") { Musica.shared.comando(.siguiente, app: a.appID) }
            }
        case .bandeja:
            HStack(spacing: 4) {
                ForEach(m.archivos.prefix(4), id: \.self) { url in
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                        .resizable().frame(width: 30, height: 30)
                        .help(url.lastPathComponent)
                        .onDrag { NSItemProvider(object: url as NSURL) }
                }
                if m.archivos.count > 4 {
                    Text("+\(m.archivos.count - 4)").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.6))
                }
                BotonVidrio(texto: nil, icono: "trash") { m.vaciarBandeja() }
            }
        case .turno:
            Text(a.valor).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .foregroundStyle(a.activo ? Color.colorTurno : Color.colorDescanso)
        default:
            Text(a.valor).font(.system(size: 13, weight: .medium)).monospacedDigit()
                .foregroundStyle(a.id == .bateria ? Color.green : Color.white)
        }
    }
}

struct Portada: View {
    let imagen: NSImage?
    let lado: CGFloat
    let radio: CGFloat
    var body: some View {
        Group {
            if let imagen {
                Image(nsImage: imagen).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color(red: 0.9, green: 0.85, blue: 0.75)
                    Image(systemName: "music.note").font(.system(size: lado * 0.45, weight: .semibold))
                        .foregroundStyle(Color.black.opacity(0.45))
                }
            }
        }
        .frame(width: lado, height: lado)
        .clipShape(RoundedRectangle(cornerRadius: radio, style: .continuous))
    }
}

struct BarraProgreso: View {
    let valor: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule().fill(Color.green).frame(width: g.size.width * min(1, max(0, valor)))
            }
        }
    }
}

// MARK: - Contenido compacto

struct LadoCompacto: View {
    let a: Actividad
    let izquierda: Bool
    var ancho: CGFloat = 100
    var mini: Bool { ancho <= 20 }

    var body: some View {
        switch a.id {
        case .grabacion, .ejemplo:
            if mini {
                if izquierda { PuntoGrabando() } else { Onda(color: Color(red: 1, green: 0.41, blue: 0.38), barras: 3) }
            } else if izquierda {
                HStack(spacing: 7) {
                    PuntoGrabando()
                    Text(a.valor).font(.system(size: 12, weight: .medium)).monospacedDigit()
                }
            } else {
                Onda(color: Color(red: 1, green: 0.41, blue: 0.38))
            }
        case .bateria:
            if izquierda { Image(systemName: "bolt.fill").foregroundStyle(Color.green) }
            else if mini { Text(a.valor.replacingOccurrences(of: "%", with: "")).font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.green).monospacedDigit() }
            else { Text(a.valor).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.green).monospacedDigit() }
        case .turno:
            let color = a.activo ? Color.colorTurno : Color.colorDescanso
            if izquierda { Image(systemName: a.activo ? "hammer.fill" : "house.fill").font(.system(size: 11)).foregroundStyle(color) }
            else { Text(a.valor).font(.system(size: mini ? 10 : 12, weight: .semibold)).foregroundStyle(color).monospacedDigit() }
        case .bandeja:
            if izquierda { Image(systemName: "tray.full.fill").font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.85)) }
            else { Text(a.valor).font(.system(size: mini ? 10 : 12, weight: .semibold)).monospacedDigit() }
        case .musica:
            if izquierda {
                Portada(imagen: a.imagen, lado: 16, radio: 4)
            } else if a.activo {
                Onda(color: Color(red: 0.9, green: 0.85, blue: 0.75), barras: mini ? 3 : 5)
            } else {
                Image(systemName: "pause.fill").font(.system(size: 10)).foregroundStyle(Color.white.opacity(0.5))
            }
        }
    }
}

// MARK: - Isla

struct Isla: View {
    @ObservedObject var m: Modelo

    var body: some View {
        let t = m.tamano
        let f = Medida.curva
        let principal = m.visibles.first

        ZStack(alignment: .top) {
            // Orejas (a los lados del notch)
            if m.modo == .orejas, let a = principal {
                HStack(spacing: 0) {
                    LadoCompacto(a: a, izquierda: true, ancho: m.orejaIzq - 8)
                        .frame(width: m.orejaIzq - 8, alignment: .center)
                    Spacer().frame(width: m.notch.width + 16)
                    LadoCompacto(a: a, izquierda: false, ancho: m.orejaDer - 8)
                        .frame(width: m.orejaDer - 8, alignment: .center)
                }
                .frame(height: m.notch.height)
                .transition(.opacity.animation(.easeOut(duration: 0.2).delay(0.12)))
            }

            // Franja bajo el notch (cuando no hay espacio a los lados)
            if m.modo == .bajo, let a = principal {
                HStack(spacing: 8) {
                    LadoCompacto(a: a, izquierda: true)
                    LadoCompacto(a: a, izquierda: false)
                }
                .scaleEffect(0.92)
                .frame(height: 24)
                .padding(.top, m.notch.height)
                .transition(.opacity.animation(.easeOut(duration: 0.2).delay(0.12)))
            }

            // Panel expandido
            if m.modo == .expandido {
                VStack(spacing: Medida.separacion) {
                    if m.soltando {
                        HStack(spacing: 8) {
                            Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 15))
                            Text("Suelta para guardar en la bandeja").font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(Color.white.opacity(0.9))
                        .frame(width: Medida.anchoPanel - 24, height: Medida.alturaTarjeta)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                        )
                        .transition(.desvanecer)
                    } else if m.visibles.isEmpty {
                        Text("Sin actividades en segundo plano")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.white.opacity(0.5))
                            .frame(height: 30)
                    }
                    ForEach(m.visibles) { a in
                        Tarjeta(a: a, m: m)
                            .transition(.desvanecer)
                    }
                }
                .padding(.top, m.notch.height + 6)
                .transition(.opacity.animation(.easeOut(duration: 0.18).delay(0.1)))
            }
        }
        .frame(width: t.width, height: t.height, alignment: .top)
        .padding(.horizontal, f)
        .foregroundStyle(Color.white)
        .background(FormaIsla(radio: m.radio).fill(Color.black))
        .clipShape(FormaIsla(radio: m.radio))
        .shadow(color: .black.opacity(m.modo == .expandido ? 0.35 : 0), radius: 18, y: 10)
        .contentShape(FormaIsla(radio: m.radio))
        .contextMenu { MenuNotch(m: m) }
        .onDrop(of: [UTType.fileURL], isTargeted: $m.soltando) { proveedores in
            for pr in proveedores {
                _ = pr.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { m.agregarArchivos([url]) }
                }
            }
            return true
        }
        .offset(x: m.desplazamiento)
        .animation(m.resorte, value: m.soltando)
        .animation(m.resorte, value: m.modo)
        .animation(m.resorte, value: m.desplazamiento)
        .animation(m.resorte, value: m.visibles.count)
    }
}

struct MenuNotch: View {
    @ObservedObject var m: Modelo

    var body: some View {
        ForEach([Tipo.grabacion, .musica, .bateria, .turno, .bandeja]) { t in
            Toggle(t.nombre, isOn: Binding(get: { m.mostrarEnNotch(t) }, set: { m.fijarMostrar(t, $0) }))
        }
        Divider()
        Menu("Mi turno: \(m.diasTrabajo)x\(m.diasDescanso)") {
            ForEach([[4, 4], [4, 3], [5, 2], [7, 7], [10, 10], [14, 14]], id: \.self) { p in
                Button((m.diasTrabajo == p[0] && m.diasDescanso == p[1] ? "✓ " : "    ") + "\(p[0])x\(p[1])") {
                    m.fijarPatron(p[0], p[1])
                }
            }
            Divider()
            Button("Hoy es mi primer día de turno") { m.alinearHoy(enTurno: true) }
            Button("Hoy es mi primer día de descanso") { m.alinearHoy(enTurno: false) }
        }
        if !m.archivos.isEmpty {
            Button("Vaciar bandeja") { m.vaciarBandeja() }
        }
        Divider()
        if !m.permisoAccesibilidad {
            Button("Activar permiso de Accesibilidad…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
            Divider()
        }
        Button("Ocultar todo") { m.ocultarTodo() }
        Button("Probar actividad de ejemplo") { Demo.shared.alternar(m) }
        Divider()
        Button("Salir de Notch") { NSApp.terminate(nil) }
    }
}

struct Raiz: View {
    @ObservedObject var m: Modelo
    var body: some View {
        VStack(spacing: 0) {
            Isla(m: m)
            Spacer(minLength: 0)
        }
        .frame(width: Medida.lienzo.width, height: Medida.lienzo.height, alignment: .top)
    }
}

// MARK: - Fuentes de actividades

/// Actividad de ejemplo para probar animaciones (un contador tipo grabación).
final class Demo {
    static let shared = Demo()
    private var timer: Timer?
    private var segundos = 0

    func alternar(_ m: Modelo) {
        if timer != nil {
            timer?.invalidate(); timer = nil
            m.quitar(.ejemplo)
            return
        }
        segundos = 0
        m.poner(Actividad(id: .ejemplo, titulo: "Actividad de ejemplo", subtitulo: "Prueba de animación", valor: "00:00"))
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self, weak m] _ in
            guard let self, let m else { return }
            guard m.actividades.contains(where: { $0.id == .ejemplo }) else {
                self.timer?.invalidate(); self.timer = nil; return
            }
            self.segundos += 1
            let texto = String(format: "%02d:%02d", self.segundos / 60, self.segundos % 60)
            m.poner(Actividad(id: .ejemplo, titulo: "Actividad de ejemplo", subtitulo: "Prueba de animación", valor: texto))
        }
    }
}

/// Música: escucha los avisos que Spotify y Apple Music envían a macOS.
final class Musica {
    static let shared = Musica()
    enum Comando { case reproducirPausar, siguiente, anterior }

    static let spotify = "com.spotify.client"
    static let appleMusic = "com.apple.Music"

    private weak var m: Modelo?
    private var portadaActual: String?

    func iniciar(_ m: Modelo) {
        self.m = m
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main) { [weak self] n in
            self?.recibir(n.userInfo, app: Musica.spotify)
        }
        dnc.addObserver(forName: Notification.Name("com.apple.Music.playerInfo"), object: nil, queue: .main) { [weak self] n in
            self?.recibir(n.userInfo, app: Musica.appleMusic)
        }
        // Si ya hay música sonando al abrir Notch, la consulta una vez
        for app in [Musica.spotify, Musica.appleMusic] where estaAbierta(app) {
            consultar(app)
        }
    }

    private func estaAbierta(_ app: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == app }
    }

    private func nombreScript(_ app: String) -> String { app == Musica.spotify ? "Spotify" : "Music" }

    @discardableResult
    private func script(_ codigo: String) -> String? {
        var error: NSDictionary?
        let r = NSAppleScript(source: codigo)?.executeAndReturnError(&error)
        return error == nil ? r?.stringValue : nil
    }

    private func consultar(_ app: String) {
        let n = nombreScript(app)
        guard let salida = script("""
            tell application "\(n)"
                set e to player state as string
                if e is "stopped" then return "stopped"
                return e & "||" & (name of current track) & "||" & (artist of current track)
            end tell
            """) else { return }
        let partes = salida.components(separatedBy: "||")
        if partes.count >= 3 {
            recibir(["Player State": partes[0].capitalized, "Name": partes[1], "Artist": partes[2]], app: app)
        }
    }

    private func recibir(_ info: [AnyHashable: Any]?, app: String) {
        guard let info, let m else { return }
        let estado = (info["Player State"] as? String ?? "").lowercased()
        if estado == "stopped" || estado.isEmpty {
            if m.actividades.first(where: { $0.id == .musica })?.appID == app { m.quitar(.musica) }
            return
        }
        let nombre = info["Name"] as? String ?? "Sin título"
        let artista = info["Artist"] as? String ?? ""
        let previa = m.actividades.first { $0.id == .musica }
        let cambio = previa?.titulo != nombre || previa?.appID != app
        var a = Actividad(id: .musica, titulo: nombre, subtitulo: artista)
        a.activo = estado == "playing"
        a.appID = app
        a.imagen = cambio ? nil : previa?.imagen
        m.poner(a, avisoImportante: cambio)
        if cambio && app == Musica.spotify { cargarPortadaSpotify(cancion: nombre) }
    }

    private func cargarPortadaSpotify(cancion: String) {
        guard let texto = script("tell application \"Spotify\" to artwork url of current track"),
              let url = URL(string: texto) else { return }
        portadaActual = cancion
        URLSession.shared.dataTask(with: url) { [weak self] datos, _, _ in
            guard let datos, let imagen = NSImage(data: datos) else { return }
            DispatchQueue.main.async {
                guard let self, let m = self.m, self.portadaActual == cancion,
                      var a = m.actividades.first(where: { $0.id == .musica }), a.titulo == cancion else { return }
                a.imagen = imagen
                m.poner(a)
            }
        }.resume()
    }

    func comando(_ c: Comando, app: String?) {
        let id = app ?? Musica.spotify
        guard estaAbierta(id) else { return }
        let n = nombreScript(id)
        let orden: String
        switch c {
        case .reproducirPausar: orden = "playpause"
        case .siguiente: orden = "next track"
        case .anterior: orden = id == Musica.spotify ? "previous track" : "back track"
        }
        script("tell application \"\(n)\" to \(orden)")
    }
}

extension Color {
    static let colorTurno = Color(red: 1.0, green: 0.72, blue: 0.3)       // ámbar
    static let colorDescanso = Color(red: 0.55, green: 0.6, blue: 1.0)    // índigo
}

/// Turno: cuántos días faltan para bajar (en turno) o para subir (en descanso).
enum FuenteTurno {
    private static let formato: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_CL")
        f.dateFormat = "EEEE d 'de' MMMM"
        return f
    }()

    static func actualizar(_ m: Modelo) {
        let cal = Calendar.current
        let hoy = cal.startOfDay(for: Date())
        let ref = cal.startOfDay(for: m.inicioTurno)
        let t = max(1, m.diasTrabajo), d = max(1, m.diasDescanso)
        let ciclo = t + d
        let dias = cal.dateComponents([.day], from: ref, to: hoy).day ?? 0
        let i = ((dias % ciclo) + ciclo) % ciclo
        var a: Actividad
        if i < t {
            // En turno: se baja el último día de trabajo
            let faltan = t - 1 - i
            let bajada = cal.date(byAdding: .day, value: faltan, to: hoy)!
            a = Actividad(id: .turno, titulo: "En turno · día \(i + 1) de \(t)",
                          subtitulo: faltan == 0 ? "Hoy bajas 🏠" : "Bajas el \(formato.string(from: bajada))",
                          valor: faltan == 0 ? "Hoy" : "\(faltan)d")
            a.activo = true
        } else {
            // Descanso: se sube el día antes del primer día de turno
            let r = i - t
            let faltan = d - 1 - r
            let subida = cal.date(byAdding: .day, value: faltan, to: hoy)!
            a = Actividad(id: .turno, titulo: "Descanso · día \(r + 1) de \(d)",
                          subtitulo: faltan == 0 ? "Hoy subes ✈️" : "Subes el \(formato.string(from: subida))",
                          valor: faltan == 0 ? "Hoy" : "\(faltan)d")
            a.activo = false
        }
        let previo = m.actividades.first { $0.id == .turno }
        if previo?.titulo != a.titulo || previo?.subtitulo != a.subtitulo { m.poner(a) }
    }
}

/// Batería: aparece mientras carga o cuando queda poca.
final class FuenteBateria {
    private var ultimoEnchufado: Bool?

    func leer() -> (nivel: Int, cargando: Bool, enchufado: Bool)? {
        guard let snap = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let fuentes = IOPSCopyPowerSourcesList(snap)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for f in fuentes {
            guard let d = IOPSGetPowerSourceDescription(snap, f)?.takeUnretainedValue() as? [String: Any] else { continue }
            let nivel = d[kIOPSCurrentCapacityKey] as? Int ?? 0
            let cargando = d[kIOPSIsChargingKey] as? Bool ?? false
            let enchufado = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            return (nivel, cargando, enchufado)
        }
        return nil
    }

    func actualizar(_ m: Modelo) {
        guard let b = leer() else { return }
        let recienEnchufado = ultimoEnchufado == false && b.enchufado
        ultimoEnchufado = b.enchufado
        if (b.enchufado && b.nivel < 100) || b.nivel <= 20 {
            m.poner(Actividad(id: .bateria,
                              titulo: b.enchufado ? (b.cargando ? "Cargando" : "Conectado") : "Batería baja",
                              valor: "\(b.nivel)%"),
                    avisoImportante: recienEnchufado || b.nivel == 20)
        } else if m.actividades.contains(where: { $0.id == .bateria }) {
            m.quitar(.bateria)
        }
    }
}

// MARK: - Medición de la barra de menús

enum Barra {
    /// Rectángulos (origen arriba-izquierda) de los menús de la app activa.
    /// Ojo: si la app tiene muchos menús, macOS pasa los que sobran al lado derecho del notch.
    static func menus() -> [CGRect]? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        var valor: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXMenuBarAttribute as CFString, &valor) == .success,
              let barra = valor else { return [] }
        var hijos: CFTypeRef?
        guard AXUIElementCopyAttributeValue(barra as! AXUIElement, kAXChildrenAttribute as CFString, &hijos) == .success,
              let elementos = hijos as? [AXUIElement] else { return [] }
        var lista: [CGRect] = []
        for el in elementos {
            var pos: CFTypeRef?
            var tam: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &pos)
            AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &tam)
            var p = CGPoint.zero
            var t = CGSize.zero
            if let pos { AXValueGetValue(pos as! AXValue, .cgPoint, &p) }
            if let tam { AXValueGetValue(tam as! AXValue, .cgSize, &t) }
            if t.width > 0 { lista.append(CGRect(origin: p, size: t)) }
        }
        return lista
    }

    /// Borde izquierdo del primer ícono de estado a la derecha del notch.
    static func inicioIconos(desde: CGFloat, altoBarra: CGFloat) -> CGFloat? {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return nil }
        var minimo = CGFloat.greatestFiniteMagnitude
        for w in info {
            guard let capa = w[kCGWindowLayer as String] as? Int, capa == 25,
                  let b = w[kCGWindowBounds as String] as? [String: Any],
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { continue }
            if r.minY < altoBarra && r.minX >= desde && r.width < 400 && r.width > 0 { minimo = min(minimo, r.minX) }
        }
        return minimo < .greatestFiniteMagnitude ? minimo : nil
    }
}

// MARK: - Ventana

final class PanelNotch: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class VistaHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - App

final class Delegado: NSObject, NSApplicationDelegate {
    let modelo = Modelo()
    var panel: PanelNotch!
    let bateria = FuenteBateria()
    var timers: [Timer] = []
    var dentroDesde: Date?
    var fueraDesde: Date?

    func applicationDidFinishLaunching(_ n: Notification) {
        let opciones = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opciones)

        panel = PanelNotch(contentRect: NSRect(origin: .zero, size: Medida.lienzo),
                           styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.ignoresMouseEvents = true
        let host = VistaHost(rootView: Raiz(m: modelo))
        host.frame = NSRect(origin: .zero, size: Medida.lienzo)
        panel.contentView = host
        ubicar()
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.ubicar() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] n in
            guard let self else { return }
            self.revisarAppEnFrente()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.medirBarra() }
        }
        Musica.shared.iniciar(modelo)
        FuenteTurno.actualizar(modelo)
        modelo.iniciarBandeja()
        timers.append(Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            FuenteTurno.actualizar(self.modelo)
        })

        timers.append(Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.seguirMouse() })
        timers.append(Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.medirBarra() })
        timers.append(Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in self?.revisarAppEnFrente() })
        timers.append(Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.bateria.actualizar(self.modelo)
        })
        medirBarra()
        bateria.actualizar(modelo)
    }

    /// Pantalla con notch (la integrada) o, si no hay, la principal.
    var pantalla: NSScreen {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    func ubicar() {
        let s = pantalla
        let f = s.frame
        var ancho: CGFloat = 185
        var alto = NSStatusBar.system.thickness
        if s.safeAreaInsets.top > 0, let izq = s.auxiliaryTopLeftArea, let der = s.auxiliaryTopRightArea {
            ancho = f.width - izq.width - der.width
            alto = s.safeAreaInsets.top
        }
        modelo.notch = CGSize(width: ancho, height: alto)
        panel.setFrameOrigin(NSPoint(x: f.midX - Medida.lienzo.width / 2, y: f.maxY - Medida.lienzo.height))
    }

    /// La app "en frente" solo cuenta si tiene una ventana visible.
    /// Si minimizas Spotify (⌘M) sigue siendo la app activa, pero ya no la estás viendo:
    /// en ese caso la música tiene que aparecer en el notch.
    func revisarAppEnFrente() {
        var visible: String? = nil
        if let app = NSWorkspace.shared.frontmostApplication, !app.isHidden {
            let pid = app.processIdentifier
            let ventanas = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            let tieneVentana = ventanas.contains { w in
                guard (w[kCGWindowOwnerPID as String] as? Int32) == pid,
                      (w[kCGWindowLayer as String] as? Int) == 0,
                      let b = w[kCGWindowBounds as String] as? [String: Any],
                      let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { return false }
                return r.width > 120 && r.height > 120
            }
            if tieneVentana { visible = app.bundleIdentifier }
        }
        if visible != modelo.appActiva {
            withAnimation(modelo.resorte) { modelo.appActiva = visible }
        }
    }

    func medirBarra() {
        let s = pantalla
        let principal = NSScreen.screens.first?.frame ?? s.frame
        // Coordenadas con origen arriba-izquierda (las que usan Accesibilidad y CGWindow)
        let centro = s.frame.midX - principal.minX
        let izqNotch = centro - modelo.notch.width / 2
        let derNotch = centro + modelo.notch.width / 2
        let permiso = AXIsProcessTrusted()
        if permiso != modelo.permisoAccesibilidad { modelo.permisoAccesibilidad = permiso }
        // Sin permiso de Accesibilidad no sabemos dónde terminan los menús: no se usan los costados
        guard let menus = Barra.menus() else {
            if modelo.espacioOreja != 0 { modelo.espacioOreja = 0 }
            modelo.espacioIzq = 0
            modelo.espacioDer = 0
            modelo.diagnostico = "sin permiso de Accesibilidad"
            return
        }
        // Se ignora todo lo que macOS esconde detrás del notch (menús o íconos que no caben)
        let finIzq = menus.filter { $0.maxX <= izqNotch + 2 }.map { $0.maxX }.max() ?? 0
        let menusDer = menus.filter { $0.minX >= derNotch - 2 }.map { $0.minX }.min()
        let iconos = Barra.inicioIconos(desde: derNotch - 2, altoBarra: modelo.notch.height + 4)
        let inicioDer = [menusDer, iconos].compactMap { $0 }.min() ?? (s.frame.width - 60)
        let libreIzq = izqNotch - finIzq - Medida.guarda
        let libreDer = inicioDer - derNotch - Medida.guarda
        let espacio = max(0, min(libreIzq, libreDer))
        modelo.diagnostico = "izq \(Int(libreIzq)) · der \(Int(libreDer)) · notch \(Int(modelo.notch.width))"
        if abs(espacio - modelo.espacioOreja) > 1 || abs(max(0, libreIzq) - modelo.espacioIzq) > 1
            || abs(max(0, libreDer) - modelo.espacioDer) > 1 {
            withAnimation(modelo.resorte) {
                modelo.espacioOreja = espacio
                modelo.espacioIzq = max(0, libreIzq)
                modelo.espacioDer = max(0, libreDer)
            }
        }
    }

    /// Activa la isla solo cuando el mouse está encima; el resto del tiempo los clics pasan a través.
    func seguirMouse() {
        let s = pantalla
        let mouse = NSEvent.mouseLocation
        let t = modelo.tamano
        let ancho = t.width + 2 * Medida.curva
        let zona = NSRect(x: s.frame.midX - ancho / 2 + modelo.desplazamiento, y: s.frame.maxY - t.height, width: ancho, height: t.height)
            .insetBy(dx: -4, dy: -4)
        let dentro = zona.contains(mouse)
        panel.ignoresMouseEvents = !dentro

        let ahora = Date()
        if dentro {
            fueraDesde = nil
            if dentroDesde == nil { dentroDesde = ahora }
            // pequeña espera para que pasar el mouse rumbo a un menú no la abra
            if !modelo.expandido, let d = dentroDesde, ahora.timeIntervalSince(d) > 0.18 {
                withAnimation(modelo.resorte) { modelo.expandido = true }
            }
        } else {
            dentroDesde = nil
            if fueraDesde == nil { fueraDesde = ahora }
            if modelo.expandido, let f = fueraDesde, ahora.timeIntervalSince(f) > 0.25 {
                withAnimation(modelo.resorte) {
                    modelo.expandido = false
                    modelo.tarjetaBajoMouse = nil
                }
            }
        }
    }
}

@main
struct NotchApp {
    static func main() {
        let app = NSApplication.shared
        let delegado = Delegado()
        app.delegate = delegado
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
