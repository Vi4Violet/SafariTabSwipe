// SafariTabSwipe — app de barre des menus avec fenêtre de réglages
//
//  • 3 doigts : onglet par onglet (avec retour arrière optionnel sans lever les doigts)
//  • 4 doigts : défilement des onglets (vitesse réglable, accélération optionnelle)
//  • Aperçu   : en défilement, retour à l'onglet de départ quand on lève les doigts
//
// Compiler avec ./build.sh (voir README.md).
// Utilise le framework privé MultitouchSupport : usage perso, pas pour l'App Store.

import Cocoa
import SwiftUI
import Combine
import ServiceManagement

// MARK: - Réglages

let targetBundleIDs: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview"]

/// Version vX.Y, injectée par build.sh depuis le fichier VERSION.
let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"

let defaults = UserDefaults.standard
defaults.register(defaults: [
    "enabled": true,
    "leftIsNext": true,
    "haptic": true,
    "showInDock": false,
    // 1. Onglet par onglet (3 doigts)
    "threeFinger": true,
    "sensitivity": 0.6,       // 0 = faible, 1 = élevée
    "reverseInSwipe": false,  // revenir en arrière sans lever les doigts
    // 2. Défilement (4 doigts)
    "fourFinger": true,
    "speed": 30.0,            // 1…100 %
    "acceleration": true,     // plus le geste est rapide, plus on va loin
    // 3. Aperçu (défilement uniquement)
    "preview": false,
    "language": "en",
])

/// Sensibilité (0…1) → distance à parcourir (fraction de la largeur du trackpad).
func thresholdFor(_ sensitivity: Double) -> Float {
    Float(0.22 - 0.17 * min(max(sensitivity, 0), 1))   // 0.22 (faible) … 0.05 (élevée)
}

/// Vitesse du défilement (1…100 %) → nombre d'onglets sur toute la largeur du trackpad.
func tabsPerWidthFor(_ speed: Double) -> Double {
    let p = (min(max(speed, 1), 100) - 1) / 99
    return 2 + p * 28                                  // 2 onglets (1 %) … 30 onglets (100 %)
}

/// Vitesse → distance pour passer chaque onglet.
func continuousThresholdFor(_ speed: Double) -> Float {
    Float(1 / tabsPerWidthFor(speed))
}

// Copie en mémoire des réglages, lue par le callback du trackpad.
var gEnabled = defaults.bool(forKey: "enabled")
var gLeftIsNext = defaults.bool(forKey: "leftIsNext")
var gHaptic = defaults.bool(forKey: "haptic")
var gThreeFinger = defaults.bool(forKey: "threeFinger")
var gThreshold = thresholdFor(defaults.double(forKey: "sensitivity"))
var gReverseInSwipe = defaults.bool(forKey: "reverseInSwipe")
var gFourFinger = defaults.bool(forKey: "fourFinger")
var gContinuousThreshold = continuousThresholdFor(defaults.double(forKey: "speed"))
var gAcceleration = defaults.bool(forKey: "acceleration")
var gPreview = defaults.bool(forKey: "preview")

// MARK: - Langue (anglais par défaut)

var gLanguage = defaults.string(forKey: "language") ?? "en"

/// Renvoie le texte dans la langue choisie dans les réglages.
func L(_ en: String, _ fr: String) -> String {
    gLanguage == "fr" ? fr : en
}

// MARK: - Diagnostic (affiché dans la fenêtre de réglages)

/// Défini par l'app ; appelé uniquement sur le thread principal.
var gEventSink: ((String) -> Void)?

func reportEvent(_ text: String) {
    let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
    gEventSink?("\(time) — \(text)")
}

// MARK: - Envoi des raccourcis à Safari

/// Envoie Ctrl+Tab (suivant) ou Ctrl+Maj+Tab (précédent).
/// La touche Tab (code 48) est la même en AZERTY et QWERTY.
func postCtrlTab(next: Bool) {
    let src = CGEventSource(stateID: .hidSystemState)
    var flags: CGEventFlags = .maskControl
    if !next { flags.insert(.maskShift) }
    for isDown in [true, false] {
        let e = CGEvent(keyboardEventSource: src, virtualKey: 48, keyDown: isDown)
        e?.flags = flags
        e?.post(tap: .cghidEventTap)
    }
}

func haptic() {
    if gHaptic {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}

/// Vérifie que Safari est au premier plan et que l'Accessibilité est accordée.
func canSendToSafari(context: String) -> Bool {
    let front = NSWorkspace.shared.frontmostApplication
    guard let id = front?.bundleIdentifier, targetBundleIDs.contains(id) else {
        reportEvent(L("\(context), but the frontmost app is “\(front?.localizedName ?? "unknown")”, not Safari.",
                        "\(context), mais l'app au premier plan est « \(front?.localizedName ?? "inconnue") », pas Safari."))
        return false
    }
    guard AXIsProcessTrusted() else {
        reportEvent(L("\(context), but macOS is blocking Ctrl+Tab: Accessibility access is missing.",
                        "\(context), mais macOS bloque l'envoi de Ctrl+Tab : accès Accessibilité manquant."))
        return false
    }
    return true
}

// MARK: - File d'envoi des touches (espacées pour que Safari n'en perde aucune)

let keyQueue = DispatchQueue(label: "safaritabswipe.keys")
let keyInterval: useconds_t = 10_000   // 10 ms entre deux changements d'onglet

func enqueueCtrlTabs(next: Bool, count: Int) {
    guard count > 0 else { return }
    keyQueue.async {
        for _ in 0..<count {
            postCtrlTab(next: next)
            usleep(keyInterval)
        }
    }
}

// MARK: - Position exacte de l'onglet dans Safari (AppleScript)

struct TabPosition {
    let bundleID: String
    let windowID: Int
    let tabIndex: Int
}

/// Lit la fenêtre et l'onglet actifs de Safari. nil si l'accès « Automatisation » est refusé.
func currentSafariTab(bundleID: String) -> TabPosition? {
    let source = """
    tell application id "\(bundleID)"
        if (count of windows) is 0 then return ""
        set w to front window
        return ((id of w) as text) & "," & ((index of current tab of w) as text)
    end tell
    """
    var error: NSDictionary?
    guard let out = NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue else { return nil }
    let parts = out.split(separator: ",").compactMap { Int($0) }
    guard parts.count == 2 else { return nil }
    return TabPosition(bundleID: bundleID, windowID: parts[0], tabIndex: parts[1])
}

/// Remet Safari exactement sur l'onglet donné.
func restoreSafariTab(_ p: TabPosition) -> Bool {
    let source = """
    tell application id "\(p.bundleID)"
        set w to window id \(p.windowID)
        set current tab of w to tab \(p.tabIndex) of w
    end tell
    """
    var error: NSDictionary?
    _ = NSAppleScript(source: source)?.executeAndReturnError(&error)
    return error == nil
}

// MARK: - Changement d'onglet

// État de l'aperçu (thread principal uniquement)
var previewActive = false
var previewNet = 0                 // onglets parcourus (secours si AppleScript indisponible)
var previewStart: TabPosition?     // onglet exact de départ

/// Change d'onglet. `steps` > 1 quand un geste rapide fait passer plusieurs onglets d'un coup.
func switchTabs(next: Bool, steps: Int, preview: Bool, fingers: Int) {
    guard gEnabled, steps > 0 else { return }
    let label = next ? L("next tab", "onglet suivant") : L("previous tab", "onglet précédent")
    guard canSendToSafari(context: L("\(fingers)-finger swipe detected (\(label))", "Balayage à \(fingers) doigts détecté (\(label))")) else { return }

    enqueueCtrlTabs(next: next, count: steps)
    haptic()

    if preview && previewActive {
        previewNet += next ? steps : -steps
        reportEvent(L("Preview: \(previewNet > 0 ? "+" : "")\(previewNet) tab(s) from the start",
                      "Aperçu : \(previewNet > 0 ? "+" : "")\(previewNet) onglet(s) depuis le départ"))
    } else {
        let what = steps > 1 ? "\(steps) × \(label)" : label
        reportEvent(L("\(fingers) fingers: \(what) ✓", "\(fingers) doigts : \(what) ✓"))
    }
}

func beginPreview() {
    previewActive = true
    previewNet = 0
    previewStart = nil
    if let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, targetBundleIDs.contains(id) {
        previewStart = currentSafariTab(bundleID: id)
    }
    reportEvent(previewStart != nil
                ? L("Preview: starting tab saved (#\(previewStart!.tabIndex))…",
                    "Aperçu : onglet de départ mémorisé (n° \(previewStart!.tabIndex))…")
                : L("Preview: 4-finger scrolling (starting tab unreadable, will return by counting)…",
                    "Aperçu : défilement à 4 doigts (onglet de départ non lisible, retour par comptage)…"))
}

/// Fin du défilement à 4 doigts en mode aperçu : retour à l'onglet de départ.
func endPreview() {
    guard previewActive else { return }
    previewActive = false
    let n = previewNet
    let start = previewStart
    previewNet = 0
    previewStart = nil
    guard n != 0 else {
        reportEvent(L("Preview ended: no tabs scrolled.", "Aperçu terminé : aucun onglet parcouru."))
        return
    }

    // On attend que tous les changements d'onglet en file soient passés, puis on revient.
    keyQueue.async {
        DispatchQueue.main.async {
            if let start = start, restoreSafariTab(start) {
                haptic()
                reportEvent(L("Preview ended: back to the exact starting tab (#\(start.tabIndex)) ✓",
                               "Aperçu terminé : retour exact à l'onglet de départ (n° \(start.tabIndex)) ✓"))
                return
            }
            // Secours : on revient en comptant les onglets parcourus.
            guard canSendToSafari(context: L("End of preview", "Fin de l'aperçu")) else { return }
            enqueueCtrlTabs(next: n < 0, count: abs(n))
            haptic()
            reportEvent(L("Preview ended: returned by counting (\(abs(n)) tab\(abs(n) > 1 ? "s" : "")). Allow SafariTabSwipe to control Safari for an exact return.",
                           "Aperçu terminé : retour par comptage (\(abs(n)) onglet\(abs(n) > 1 ? "s" : "")). Autorise SafariTabSwipe à contrôler Safari pour un retour exact."))
        }
    }
}

// MARK: - Détection des gestes (thread du trackpad)

typealias MTDeviceRef = UnsafeMutableRawPointer
typealias MTContactCallback = @convention(c) (Int32, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32

// Struct "Finger" de MultitouchSupport : 96 octets ; position normalisée (0…1) à l'offset 32 (x) et 36 (y).
let fingerStride = 96
let normXOffset = 32
let normYOffset = 36

var gestureFingers = 0      // 0 = aucun geste, 3 = onglet par onglet, 4 = défilement
var waitForLift = false     // ignore tout jusqu'à ce que les doigts soient levés
var firedAny = false        // au moins un changement d'onglet pendant ce geste

// 3 doigts — onglet par onglet
var firstDir = 0            // sens du premier changement d'onglet (-1 / +1), 0 = pas encore
var atStartTab = true       // true = on est sur l'onglet de départ du geste
var anchorX: Float = 0
var anchorY: Float = 0

// 4 doigts — défilement
var smoothX: Float = 0      // position lissée (moins de tremblements)
var smoothY: Float = 0
var lastTime: Double = 0
var velocity: Float = 0     // vitesse lissée, en largeurs de trackpad par seconde
var accumulated: Float = 0  // distance horizontale accumulée, le reste est conservé entre les onglets
var travelX: Float = 0      // distances totales, pour reconnaître un geste vertical
var travelY: Float = 0

func resetGesture() {
    gestureFingers = 0
    waitForLift = false
    firedAny = false
    firstDir = 0
    atStartTab = true
    accumulated = 0
    velocity = 0
}

/// `movedRight` : sens du mouvement des doigts. Traduit en onglet suivant/précédent selon le réglage.
func fire(movedRight: Bool, steps: Int = 1) {
    firedAny = true
    let next = (movedRight != gLeftIsNext)
    let fingers = gestureFingers
    let preview = (fingers == 4 && gPreview)
    DispatchQueue.main.async { switchTabs(next: next, steps: steps, preview: preview, fingers: fingers) }
}

/// Fin du geste en cours (doigts levés ou nombre de doigts changé).
func endGesture() {
    if gestureFingers == 4 { DispatchQueue.main.async { endPreview() } }
    gestureFingers = 0
    firstDir = 0
    atStartTab = true
    accumulated = 0
}

func handleThreeFingers(x: Float, y: Float) {
    let dx = x - anchorX
    let dy = y - anchorY
    let threshold = gThreshold

    // Premier changement d'onglet du geste.
    if firstDir == 0 {
        // Geste surtout vertical : on ignore.
        if abs(dy) > abs(dx) * 1.5 && abs(dy) > threshold {
            anchorX = x; anchorY = y
            return
        }
        if abs(dx) >= threshold {
            firstDir = dx > 0 ? 1 : -1
            atStartTab = false
            anchorX = x; anchorY = y
            fire(movedRight: dx > 0)
        }
        return
    }

    // Sans l'option retour arrière : un seul onglet par balayage.
    guard gReverseInSwipe else { return }

    // Avec l'option : aller-retour uniquement entre l'onglet de départ et son voisin.
    // Depuis le voisin, seul le sens inverse compte ; depuis le départ, seul le sens initial compte.
    let wantedDir = atStartTab ? firstDir : -firstDir
    let movingWanted = (wantedDir > 0 && dx > 0) || (wantedDir < 0 && dx < 0)
    if !movingWanted {
        // Les doigts continuent dans l'autre sens (élan) : on suit le point le plus loin, sans rien déclencher.
        anchorX = x
        return
    }
    if abs(dx) >= threshold {
        atStartTab.toggle()
        anchorX = x; anchorY = y
        fire(movedRight: wantedDir > 0)
    }
}

func handleFourFingers(x: Float, y: Float, time: Double) {
    // Lissage léger de la position : supprime les micro-tremblements sans ajouter de retard sensible.
    let alpha: Float = 0.5
    let newX = smoothX + alpha * (x - smoothX)
    let newY = smoothY + alpha * (y - smoothY)
    let dx = newX - smoothX
    let dy = newY - smoothY
    smoothX = newX
    smoothY = newY

    let dt = Float(max(time - lastTime, 0.002))
    lastTime = time
    velocity = 0.7 * velocity + 0.3 * (abs(dx) / dt)

    travelX += abs(dx)
    travelY += abs(dy)

    // Geste vertical avant tout défilement : ce n'est pas pour nous.
    if !firedAny && travelY > 0.08 && travelY > travelX * 1.5 {
        endGesture()
        waitForLift = true
        return
    }

    // Accélération : un geste lent reste précis, un geste rapide va plus loin.
    var gain: Float = 1
    if gAcceleration {
        gain = min(1 + max(0, velocity - 0.4) * 1.2, 4)
    }

    // On accumule la distance et on garde le reste : le rythme des onglets suit exactement le doigt.
    accumulated += dx * gain
    let step = gContinuousThreshold
    guard abs(accumulated) >= step else { return }
    let movedRight = accumulated > 0
    var steps = 0
    while abs(accumulated) >= step && steps < 12 {
        accumulated += movedRight ? -step : step
        steps += 1
    }
    fire(movedRight: movedRight, steps: steps)
}

let contactCallback: MTContactCallback = { _, data, count, time, _ in
    let c = Int(count)

    // Après un geste, on attend que les doigts soient levés (évite qu'un 4→3 doigts lance un autre geste).
    if waitForLift {
        if c <= 1 { waitForLift = false }
        return 0
    }

    // Le nombre de doigts a changé : fin du geste en cours.
    if gestureFingers != 0 && c != gestureFingers {
        // 3 → 4 doigts avant tout changement d'onglet : c'est en fait un défilement qui démarre.
        let upgrade = gestureFingers == 3 && c == 4 && gFourFinger && !firedAny
        endGesture()
        if !upgrade {
            if c >= 2 { waitForLift = true }
            return 0
        }
    }

    let wanted = gEnabled && ((c == 3 && gThreeFinger) || (c == 4 && gFourFinger))
    guard wanted, let data = data else { return 0 }

    var sx: Float = 0, sy: Float = 0
    for i in 0..<c {
        sx += data.load(fromByteOffset: i * fingerStride + normXOffset, as: Float.self)
        sy += data.load(fromByteOffset: i * fingerStride + normYOffset, as: Float.self)
    }
    let x = sx / Float(c), y = sy / Float(c)

    // Début d'un geste.
    if gestureFingers == 0 {
        gestureFingers = c
        firedAny = false
        firstDir = 0
        atStartTab = true
        anchorX = x; anchorY = y
        smoothX = x; smoothY = y
        lastTime = time
        velocity = 0
        accumulated = 0
        travelX = 0; travelY = 0
        if c == 4 && gPreview {
            DispatchQueue.main.async { beginPreview() }
        } else {
            DispatchQueue.main.async { reportEvent(L("\(c) fingers detected on the trackpad…", "\(c) doigts détectés sur le trackpad…")) }
        }
        return 0
    }

    if c == 3 {
        handleThreeFingers(x: x, y: y)
    } else {
        handleFourFingers(x: x, y: y, time: time)
    }
    return 0
}

// MARK: - Accès au framework privé MultitouchSupport

final class Multitouch {
    typealias CreateListFn = @convention(c) () -> Unmanaged<CFMutableArray>
    typealias RegisterFn = @convention(c) (MTDeviceRef, MTContactCallback) -> Void
    typealias StartFn = @convention(c) (MTDeviceRef, Int32) -> Void
    typealias StopFn = @convention(c) (MTDeviceRef) -> Void

    private let createList: CreateListFn
    private let register: RegisterFn
    private let unregister: RegisterFn?
    private let startDevice: StartFn
    private let stopDevice: StopFn?

    private var list: CFMutableArray?
    private(set) var devices: [MTDeviceRef] = []

    init?() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let h = dlopen(path, RTLD_NOW),
              let c = dlsym(h, "MTDeviceCreateList"),
              let r = dlsym(h, "MTRegisterContactFrameCallback"),
              let s = dlsym(h, "MTDeviceStart") else { return nil }
        createList = unsafeBitCast(c, to: CreateListFn.self)
        register = unsafeBitCast(r, to: RegisterFn.self)
        startDevice = unsafeBitCast(s, to: StartFn.self)
        unregister = dlsym(h, "MTUnregisterContactFrameCallback").map { unsafeBitCast($0, to: RegisterFn.self) }
        stopDevice = dlsym(h, "MTDeviceStop").map { unsafeBitCast($0, to: StopFn.self) }
    }

    func start() {
        let l = createList().takeRetainedValue()
        list = l
        for i in 0..<CFArrayGetCount(l) {
            guard let raw = CFArrayGetValueAtIndex(l, i) else { continue }
            let dev = MTDeviceRef(mutating: raw)
            register(dev, contactCallback)
            startDevice(dev, 0)
            devices.append(dev)
        }
    }

    func stop() {
        for dev in devices {
            unregister?(dev, contactCallback)
            stopDevice?(dev)
        }
        devices = []
        list = nil
        resetGesture()
        previewActive = false
        previewNet = 0
        previewStart = nil
    }

    func restart() {
        stop()
        start()
    }
}

let multitouch = Multitouch()

// MARK: - Modèle des réglages (partagé entre le menu et la fenêtre)

final class SettingsModel: ObservableObject {
    // Général
    @Published var enabled: Bool {
        didSet { gEnabled = enabled; defaults.set(enabled, forKey: "enabled"); onChange?() }
    }
    @Published var leftIsNext: Bool {
        didSet { gLeftIsNext = leftIsNext; defaults.set(leftIsNext, forKey: "leftIsNext") }
    }
    @Published var haptic: Bool {
        didSet { gHaptic = haptic; defaults.set(haptic, forKey: "haptic") }
    }
    @Published var showInDock: Bool {
        didSet { defaults.set(showInDock, forKey: "showInDock"); applyDockPolicy() }
    }

    // 1. Onglet par onglet (3 doigts)
    @Published var threeFinger: Bool {
        didSet { gThreeFinger = threeFinger; defaults.set(threeFinger, forKey: "threeFinger"); onChange?() }
    }
    @Published var sensitivity: Double {
        didSet { gThreshold = thresholdFor(sensitivity); defaults.set(sensitivity, forKey: "sensitivity") }
    }
    @Published var reverseInSwipe: Bool {
        didSet { gReverseInSwipe = reverseInSwipe; defaults.set(reverseInSwipe, forKey: "reverseInSwipe") }
    }

    // 2. Défilement (4 doigts)
    @Published var fourFinger: Bool {
        didSet { gFourFinger = fourFinger; defaults.set(fourFinger, forKey: "fourFinger"); onChange?() }
    }
    @Published var speed: Double {
        didSet { gContinuousThreshold = continuousThresholdFor(speed); defaults.set(speed, forKey: "speed") }
    }
    @Published var acceleration: Bool {
        didSet { gAcceleration = acceleration; defaults.set(acceleration, forKey: "acceleration") }
    }

    // 3. Aperçu (défilement)
    @Published var preview: Bool {
        didSet { gPreview = preview; defaults.set(preview, forKey: "preview"); onChange?() }
    }

    // État
    @Published var language: String {
        didSet { gLanguage = language; defaults.set(language, forKey: "language"); onLanguageChange?() }
    }

    @Published var lastEvent = L("No gesture detected yet. Put 3 or 4 fingers on the trackpad.",
                                 "Aucun geste détecté pour l'instant. Pose 3 ou 4 doigts sur le trackpad.")
    @Published private(set) var launchAtLogin = false
    @Published private(set) var launchNeedsApproval = false
    @Published private(set) var axTrusted = false
    @Published private(set) var deviceCount = 0

    /// Appelé quand un réglage visible dans le menu change (icône, coches).
    var onChange: (() -> Void)?
    /// Appelé quand la langue change (menu et titre de fenêtre à retraduire).
    var onLanguageChange: (() -> Void)?

    init() {
        enabled = gEnabled
        leftIsNext = gLeftIsNext
        haptic = gHaptic
        showInDock = defaults.bool(forKey: "showInDock")
        threeFinger = gThreeFinger
        sensitivity = defaults.double(forKey: "sensitivity")
        reverseInSwipe = gReverseInSwipe
        fourFinger = gFourFinger
        speed = defaults.double(forKey: "speed")
        acceleration = gAcceleration
        preview = gPreview
        language = gLanguage
        refreshStatus()
    }

    func applyDockPolicy() {
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
        // Quand l'icône disparaît du Dock, macOS peut cacher la fenêtre : on la ramène.
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.filter { $0.isVisible }.forEach { $0.makeKeyAndOrderFront(nil) }
        }
    }

    func refreshStatus() {
        axTrusted = AXIsProcessTrusted()
        deviceCount = multitouch?.devices.count ?? 0
        if #available(macOS 13.0, *) {
            let st = SMAppService.mainApp.status
            launchAtLogin = (st == .enabled)
            launchNeedsApproval = (st == .requiresApproval)
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        guard #available(macOS 13.0, *) else { return }
        let service = SMAppService.mainApp
        do {
            if on {
                try service.register()
                if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
            } else {
                try service.unregister()
            }
        } catch {
            let a = NSAlert()
            a.messageText = L("Couldn't change Open at Login", "Impossible de modifier l'ouverture au démarrage")
            a.informativeText = error.localizedDescription + L("\n\nTip: the app must be in the Applications folder.",
                                                                "\n\nAstuce : l'app doit être dans le dossier Applications.")
            a.runModal()
        }
        refreshStatus()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func openTrackpadSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func redetect() {
        multitouch?.restart()
        refreshStatus()
    }
}

// MARK: - Fenêtre de réglages (SwiftUI)

/// Texte d'aide gris sous un réglage.
struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }
}

/// Grise et bloque un groupe de réglages.
struct Inactive: ViewModifier {
    let inactive: Bool
    func body(content: Content) -> some View {
        content.disabled(inactive).opacity(inactive ? 0.45 : 1)
    }
}

extension View {
    func inactive(_ flag: Bool) -> some View { modifier(Inactive(inactive: flag)) }
}

struct SettingsView: View {
    @ObservedObject var s: SettingsModel
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            generalSection
            oneByOneSection
            scrollSection
            previewSection
            diagnosticSection
            systemSection
            versionSection
        }
        .formStyle(.grouped)
        .frame(minWidth: 460, maxWidth: .infinity, minHeight: 420, maxHeight: .infinity)
        .onReceive(timer) { _ in s.refreshStatus() }
    }

    private var generalSection: some View {
        Section(L("General", "Général")) {
            Picker(L("Language", "Langue"), selection: $s.language) {
                Text("English").tag("en")
                Text("Français").tag("fr")
            }
            Toggle(L("Enable SafariTabSwipe", "Activer SafariTabSwipe"), isOn: $s.enabled)
            Group {
                Picker(L("Next tab", "Onglet suivant"), selection: $s.leftIsNext) {
                    Text(L("Swipe left", "Balayer vers la gauche")).tag(true)
                    Text(L("Swipe right", "Balayer vers la droite")).tag(false)
                }
                Toggle(L("Haptic feedback", "Retour haptique"), isOn: $s.haptic)
            }
            .inactive(!s.enabled)
        }
    }

    private var oneByOneSection: some View {
        Section(L("1. Tab by tab — 3 fingers", "1. Onglet par onglet — 3 doigts")) {
            Toggle(L("Enable the 3-finger gesture", "Activer le geste à 3 doigts"), isOn: $s.threeFinger)
            Group {
                Hint(L("One swipe = one tab. Lift your fingers to switch again.",
                       "Un balayage = un onglet. Lève les doigts pour changer à nouveau."))

                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Sensitivity", "Sensibilité"))
                    Slider(value: $s.sensitivity, in: 0...1) {
                        EmptyView()
                    } minimumValueLabel: {
                        Text(L("Low", "Faible")).font(.caption)
                    } maximumValueLabel: {
                        Text(L("High", "Élevée")).font(.caption)
                    }
                    Hint(L("Distance to travel: \(Int((thresholdFor(s.sensitivity) * 100).rounded()))% of the trackpad width.",
                           "Distance à parcourir : \(Int((thresholdFor(s.sensitivity) * 100).rounded())) % de la largeur du trackpad."))
                }

                VStack(alignment: .leading, spacing: 2) {
                    Toggle(L("Go back without lifting your fingers", "Revenir en arrière sans lever les doigts"), isOn: $s.reverseInSwipe)
                    Hint(L("After switching tabs, swiping the other way takes you back to the starting tab. You can go back and forth while your fingers stay down, never more than one tab away.",
                           "Après un changement d'onglet, balayer dans l'autre sens ramène à l'onglet de départ. Aller-retour possible tant que les doigts restent posés, jamais plus d'un onglet d'écart."))
                }
            }
            .inactive(!s.enabled || !s.threeFinger)
        }
    }

    private var scrollSection: some View {
        Section(L("2. Tab scrolling — 4 fingers", "2. Défilement des onglets — 4 doigts")) {
            Toggle(L("Enable the 4-finger gesture", "Activer le geste à 4 doigts"), isOn: $s.fourFinger)
            Group {
                Hint(L("Tabs scroll as long as you slide, following your fingers.",
                       "Les onglets défilent tant que tu glisses, au rythme de tes doigts."))

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(L("Speed", "Vitesse"))
                        Spacer()
                        Text("\(Int(s.speed.rounded())) %")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $s.speed, in: 1...100, step: 1) {
                        EmptyView()
                    } minimumValueLabel: {
                        Text("1 %").font(.caption)
                    } maximumValueLabel: {
                        Text("100 %").font(.caption)
                    }
                    Hint(L("About \(Int(tabsPerWidthFor(s.speed).rounded())) tabs across the full trackpad width (slow gesture).",
                           "Environ \(Int(tabsPerWidthFor(s.speed).rounded())) onglets sur toute la largeur du trackpad (geste lent)."))
                }

                VStack(alignment: .leading, spacing: 2) {
                    Toggle(L("Acceleration", "Accélération"), isOn: $s.acceleration)
                    Hint(L("A slow gesture stays precise, a fast one goes through more tabs.",
                           "Un geste lent reste précis, un geste rapide traverse plus d'onglets."))
                }
            }
            .inactive(!s.enabled || !s.fourFinger)

            if s.fourFinger {
                HStack(alignment: .firstTextBaseline) {
                    Text(L("Turn off “Swipe between full-screen apps” in the trackpad settings, otherwise macOS also uses the 4-finger swipe.",
                           "Décoche « Balayer entre les apps en plein écran » dans les réglages du trackpad, sinon macOS utilise aussi le balayage à 4 doigts."))
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                    Button(L("Open…", "Ouvrir…")) { s.openTrackpadSettings() }
                        .controlSize(.small)
                }
            }
        }
    }

    private var previewSection: some View {
        Section(L("3. Preview — scrolling only", "3. Aperçu — défilement uniquement")) {
            VStack(alignment: .leading, spacing: 2) {
                Toggle(L("Return to the starting tab when lifting your fingers", "Revenir à l'onglet de départ en levant les doigts"), isOn: $s.preview)
                Hint(s.fourFinger
                     ? L("Scroll through tabs with 4 fingers to take a look, then lift your fingers: Safari goes back to where you were.",
                         "Fais défiler les onglets à 4 doigts pour jeter un œil, puis lève les doigts : Safari revient là où tu étais.")
                     : L("Enable 4-finger scrolling first.", "Active d'abord le défilement à 4 doigts."))
            }
            .inactive(!s.enabled || !s.fourFinger)
        }
    }

    private var diagnosticSection: some View {
        Section(L("Diagnostics", "Diagnostic")) {
            Text(s.lastEvent)
                .font(.callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Hint(L("To test: keep this window open, click in Safari, then make a gesture.",
                   "Pour tester : laisse cette fenêtre ouverte, clique dans Safari, puis fais un geste."))
        }
    }

    private var systemSection: some View {
        Section(L("System", "Système")) {
            Toggle(L("Show icon in the Dock", "Afficher l'icône dans le Dock"), isOn: $s.showInDock)
            Toggle(L("Open at login", "Ouvrir au démarrage"), isOn: Binding(
                get: { s.launchAtLogin || s.launchNeedsApproval },
                set: { s.setLaunchAtLogin($0) }))
            if s.launchNeedsApproval {
                Text(L("Needs approval in System Settings > General > Login Items.", "À approuver dans Réglages Système > Général > Ouverture."))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack {
                if s.axTrusted {
                    Label(L("Accessibility allowed", "Accessibilité autorisée"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Label(L("Accessibility not allowed", "Accessibilité non autorisée"), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Spacer()
                    Button(L("Open Settings…", "Ouvrir les réglages…")) { s.openAccessibilitySettings() }
                }
            }

            HStack {
                Text(L("Trackpads detected: \(s.deviceCount)", "Trackpads détectés : \(s.deviceCount)"))
                Spacer()
                Button(L("Detect again", "Redétecter")) { s.redetect() }
            }
        }
    }

    private var versionSection: some View {
        Section("Version") {
            HStack {
                Text(L("Build version", "Version de build"))
                Spacer()
                Text("v\(appVersion)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = SettingsModel()
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var settingsWindow: NSWindow?

    private var enabledItem: NSMenuItem!
    private var threeItem: NSMenuItem!
    private var fourItem: NSMenuItem!
    private var previewItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        buildMenu()
        menu.delegate = self
        statusItem.menu = menu
        model.onChange = { [weak self] in self?.refreshMenu() }
        model.onLanguageChange = { [weak self] in self?.languageChanged() }
        gEventSink = { [weak model] text in model?.lastEvent = text }
        if model.showInDock { NSApp.setActivationPolicy(.regular) }

        if let mt = multitouch {
            mt.start()
        } else {
            let a = NSAlert()
            a.messageText = L("Can't read the trackpad", "Impossible de lire le trackpad")
            a.informativeText = L("The MultitouchSupport framework couldn't be loaded on this Mac.",
                                  "Le framework MultitouchSupport n'a pas pu être chargé sur ce Mac.")
            a.runModal()
        }
        model.refreshStatus()
        refreshMenu()

        // Après une mise en veille, les trackpads doivent être réenregistrés.
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake),
            name: NSWorkspace.didWakeNotification, object: nil)

        if !AXIsProcessTrusted() {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        }

        // Premier lancement : on montre la fenêtre de réglages.
        if !defaults.bool(forKey: "hasLaunchedBefore") {
            defaults.set(true, forKey: "hasLaunchedBefore")
            showSettings()
        }
    }

    /// Double-cliquer sur l'app (ou son icône du Dock) ouvre les réglages.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    // MARK: Menu

    private func item(_ title: String, _ action: Selector?, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        return i
    }

    private func buildMenu() {
        let header = NSMenuItem(title: "SafariTabSwipe v\(appVersion)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        enabledItem = item(L("Enabled", "Activé"), #selector(toggleEnabled), key: "e")
        menu.addItem(enabledItem)
        menu.addItem(.separator())

        threeItem = item(L("Tab by tab (3 fingers)", "Onglet par onglet (3 doigts)"), #selector(toggleThree))
        fourItem = item(L("Scrolling (4 fingers)", "Défilement (4 doigts)"), #selector(toggleFour))
        previewItem = item(L("Scroll preview", "Aperçu du défilement"), #selector(togglePreview))
        menu.addItem(threeItem)
        menu.addItem(fourItem)
        menu.addItem(previewItem)
        menu.addItem(.separator())

        menu.addItem(item(L("Settings…", "Réglages…"), #selector(showSettings), key: ","))
        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: L("Quit SafariTabSwipe", "Quitter SafariTabSwipe"),
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshMenu()
    }

    private func refreshMenu() {
        enabledItem.state = model.enabled ? .on : .off
        threeItem.state = model.threeFinger ? .on : .off
        fourItem.state = model.fourFinger ? .on : .off
        previewItem.state = model.preview ? .on : .off
        previewItem.isEnabled = model.fourFinger

        guard let button = statusItem?.button else { return }
        let name = model.enabled ? "hand.draw" : "hand.raised.slash"
        let img = NSImage(systemSymbolName: name, accessibilityDescription: "SafariTabSwipe")
        img?.isTemplate = true
        button.image = img
        button.toolTip = model.enabled ? L("SafariTabSwipe — active", "SafariTabSwipe — actif")
                                        : L("SafariTabSwipe — paused", "SafariTabSwipe — en pause")
    }

    // MARK: Actions

    @objc private func toggleEnabled() { model.enabled.toggle() }
    @objc private func toggleThree() { model.threeFinger.toggle() }
    @objc private func toggleFour() { model.fourFinger.toggle() }
    @objc private func togglePreview() { model.preview.toggle() }

    @objc private func didWake() { model.redetect() }

    /// Retraduit le menu et le titre de la fenêtre.
    private func languageChanged() {
        menu.removeAllItems()
        buildMenu()
        refreshMenu()
        settingsWindow?.title = L("SafariTabSwipe Settings", "Réglages de SafariTabSwipe")
        model.lastEvent = L("Language changed. Put 3 or 4 fingers on the trackpad to test.",
                            "Langue modifiée. Pose 3 ou 4 doigts sur le trackpad pour tester.")
    }

    @objc func showSettings() {
        model.refreshStatus()
        if settingsWindow == nil {
            let hosting = NSHostingController(rootView: SettingsView(s: model))
            if #available(macOS 13.0, *) {
                hosting.sizingOptions = [.minSize]   // la fenêtre garde la taille qu'on lui donne
            }
            let w = NSWindow(contentViewController: hosting)
            w.title = L("SafariTabSwipe Settings", "Réglages de SafariTabSwipe")
            w.styleMask = [.titled, .closable, .resizable]
            w.setContentSize(NSSize(width: 500, height: 820))
            w.contentMinSize = NSSize(width: 460, height: 420)
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Lancement

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // pas d'icône dans le Dock par défaut
app.run()
