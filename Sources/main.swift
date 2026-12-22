// SPDX-License-Identifier: GPL-3.0-or-later
//
// Minutes for Mac: la app de la barra de menús que da al Kode el audio de una reunión. Con --cli, la línea de comandos de pruebas.

import AppKit
import SwiftUI

if let i = CommandLine.arguments.firstIndex(of: "--cli") { exit(Ordenes.correr(Array(CommandLine.arguments[(i + 1)...]))) }

@MainActor
final class Aplicacion: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate {
    private let m = Modelo()
    private var barra: NSStatusItem!
    private let panel = NSPopover()
    private var ventanas = [String: NSWindow]()
    private var dibujo: Dibujos.Barra?, cerrado = Date.distantPast

    func applicationDidFinishLaunching(_ n: Notification) {
        if let id = Bundle.main.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 { NSApp.terminate(nil); return }
        NSApp.mainMenu = menu()
        barra = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        barra.button?.target = self
        barra.button?.action = #selector(pulsar)
        barra.button?.imagePosition = .imageLeading
        barra.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        panel.behavior = .transient
        panel.delegate = self
        let h = NSHostingController(rootView: Panel(m: m, ajustes: { [weak self] in self?.ajustes() }, bienvenida: { [weak self] in self?.bienvenida() }, salir: { NSApp.terminate(nil) }))
        h.sizingOptions = .preferredContentSize
        panel.contentViewController = h
        m.alEstado = { [weak self] in self?.pintar() }
        m.alAcabarMal = { [weak self] in self?.abrirPanel() }        // lo que ha pasado se dice, aunque el panel esté cerrado
        m.empezar()
        pintar()
        let c = NSWorkspace.shared.notificationCenter
        c.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { let s = DispatchSemaphore(value: 0); self?.m.motor.pedir(.irse(s)); _ = s.wait(timeout: .now() + 2) }
        }
        c.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.m.motor.despertar() } }
        if !m.hecho { bienvenida() }
    }

    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        guard barra != nil else { return .terminateNow }
        let g = m.estado.grabando
        if g == .conMac || g == .abriendo {
            let a = NSAlert()
            a.messageText = "Quit while recording?"
            a.informativeText = m.estado.adpcm ? "The recording will be closed and saved on your Kode." : "Your Kode will keep recording with its own mic."
            a.addButton(withTitle: "Quit"); a.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            if a.runModal() != .alertFirstButtonReturn { return .terminateCancel }
        }
        let f = DispatchSemaphore(value: 0)
        m.motor.pedir(.adios(f)); _ = f.wait(timeout: .now() + 2)
        return .terminateNow
    }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows v: Bool) -> Bool { if m.hecho { abrirPanel() } else { bienvenida() }; return false }

    private func pintar() {
        guard let b = barra?.button else { return }
        let e = m.estado
        let q: Dibujos.Barra = e.grabando == .conMac || e.grabando == .cerrando || e.grabando == .conMicro ? .grabando
            : (e.kodes.isEmpty ? .sinKode : (e.kode == .listo || e.kode == .otraApp ? .listo : .espera))
        if q != dibujo { dibujo = q; b.image = Dibujos.barra(q) }
        if q == .grabando {
            b.attributedTitle = NSAttributedString(string: " " + duracion(e.ms), attributes: [.foregroundColor: NSColor.systemRed, .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)])
        } else if !b.title.isEmpty { b.title = "" }
        let t = "Minutes: " + m.frase.texto
        if b.toolTip != t { b.toolTip = t; b.setAccessibilityLabel(t) }
    }

    @objc private func pulsar() { if panel.isShown { panel.performClose(nil) } else if Date().timeIntervalSince(cerrado) > 0.2 { abrirPanel(); NSApp.activate(ignoringOtherApps: true) } }
    private func abrirPanel() {
        guard let b = barra?.button, !panel.isShown else { return }
        m.mirarPermisos()
        panel.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
    }
    func popoverDidClose(_ n: Notification) { cerrado = Date(); m.pideAviso = false }

    private func ventana(_ k: String, _ t: String, _ v: some View) {
        panel.performClose(nil)
        if ventanas[k] == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: v))
            w.title = t; w.styleMask = [.titled, .closable]; w.isReleasedWhenClosed = false; w.delegate = self
            w.center()
            ventanas[k] = w
        }
        NSApp.activate(ignoringOtherApps: true)
        ventanas[k]?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ n: Notification) { m.pararPrueba(); if let w = n.object as? NSWindow { ventanas = ventanas.filter { $0.value !== w } } }
    private func ajustes() { m.mirarPermisos(); ventana("ajustes", "Minutes for Mac", VistaAjustes(m: m)) }
    private func bienvenida() { ventana("bienvenida", "Minutes for Mac", Bienvenida(m: m, cerrar: { [weak self] in self?.ventanas["bienvenida"]?.close(); self?.abrirPanel() })) }

    private func menu() -> NSMenu {      // no se ve (la app vive en la barra), pero da Cmd-Q y Cmd-W a las ventanas
        let r = NSMenu(), a = NSMenuItem(), s = NSMenu()
        s.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        s.addItem(withTitle: "Quit Minutes for Mac", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        a.submenu = s; r.addItem(a)
        return r
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared, d = Aplicacion()
    app.delegate = d
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(d) { app.run() }
}
