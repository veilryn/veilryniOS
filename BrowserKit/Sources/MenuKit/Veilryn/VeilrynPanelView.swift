// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import SwiftUI

/// Veilryn's all-in-one panel, modelled on the desktop panel (privacy/modules/VeilrynPanel.sys.mjs).
/// Rule, as on desktop: a control that can't work yet, or can't apply to this page, is disabled
/// with the reason. Nothing is faked.
public struct VeilrynPanelView: View {
    @ObservedObject var store: VeilrynPanelStore
    let actions: VeilrynPanelActions
    @State private var forgetting = false
    @State private var confirmingReset = false
    @State private var showingConsent = false
    @State private var removing: (id: String, name: String)?

    public init(store: VeilrynPanelStore, actions: VeilrynPanelActions) {
        self.store = store
        self.actions = actions
    }

    private var model: VeilrynPanelModel { store.model }
    private var isWeb: Bool { model.host != nil }

    private var allElements: [MenuElement] {
        model.sections.filter { !$0.isHorizontalTabsSection }.flatMap(\.options)
    }
    private var switchElements: [MenuElement] {
        allElements.filter { model.switchIDs.contains($0.a11yId) }
    }
    private var pageElements: [MenuElement] {
        allElements.filter { !model.switchIDs.contains($0.a11yId) }
    }
    private var libraryElements: [MenuElement] {
        model.sections.filter(\.isHorizontalTabsSection).flatMap(\.options)
    }

    public var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                header
                if forgetting {
                    VeilrynForgetView(host: model.host,
                                      label: model.siteLabel,
                                      dataStore: actions.dataStore) { forgetting = false }
                } else {
                    menu
                }
            }
            .padding(.bottom, 12)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .background(VeilPanel.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .confirmationDialog("Reset \(model.siteLabel)?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { actions.resetSite() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes Veilryn's choices for this site (desktop mode, ad blocking and consent) and reloads the page. Cookies and site data are kept.")
        }
        .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible) {
            Button("Remove", role: .destructive) { if let id = removing?.id { actions.removeExtension(id) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The extension and the data it stored are deleted.")
        }
    }

    private var header: some View {
        HStack {
            Spacer()
            Button(action: actions.close) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(VeilPanel.text)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close")
            .accessibilityIdentifier("MainMenu.CloseMenuButton")
        }
        .padding(.horizontal, 6)
        .padding(.top, 8)
    }

    @ViewBuilder private var menu: some View {
        if let title = model.bannerTitle { banner(title) }

        Button(action: { if isWeb { actions.siteProtections() } }) { gauge }
            .buttonStyle(VeilPressStyle())
            .accessibilityHint(isWeb ? "Opens site protections" : "")
            .accessibilityIdentifier("MainMenu.SiteProtectionHeader")

        section("This site") {
            grid {
                ForEach(Array(switchElements.enumerated()), id: \.offset) { _, element in
                    chip(element.title, element.infoTitle ?? "", element.isActive, element.isEnabled, element.a11yId) {
                        element.action?()
                    }
                }
                chip("Ad blocking", adBlockingSub, model.adBlockingOn, isWeb && model.hasBlockingLists && model.adBlockingEverywhere, "") {
                    actions.setSiteBlocking(!model.adBlockingOn)
                }
                chip("Clean links", model.cleanLinksOn ? "Tracking parameters removed" : "Off everywhere", model.cleanLinksOn, true, "") {
                    actions.setCleanLinks(!model.cleanLinksOn)
                }
                chip("Consent", consentSub, isWeb && model.consentSiteOn, isWeb && model.consentEverywhere, "MainMenu.Consent") {
                    actions.setSiteConsent(!model.consentSiteOn)
                }
            }
        }

        section("Filter preset") {
            HStack(spacing: 6) {
                ForEach(["Basic", "Balanced", "Strict", "Custom"], id: \.self) { name in
                    let key = name.lowercased()
                    button(name, enabled: true, selected: model.activePreset == key) {
                        actions.applyPreset(key)
                    }
                }
            }
            button(model.adBlockingEverywhere ? "Blocking on everywhere" : "Blocking off everywhere",
                   enabled: model.hasBlockingLists, selected: model.adBlockingEverywhere) {
                actions.setBlockingEverywhere(!model.adBlockingEverywhere)
            }
            Text("Choosing a preset downloads its lists. Nothing updates on its own.")
                .font(VeilPanel.font(11))
                .foregroundColor(VeilPanel.muted)
        }

        if !pageElements.isEmpty {
            section("Page") {
                grid { elementButtons(pageElements) }
            }
        }

        section("Library") {
            grid { elementButtons(libraryElements) }
        }

        if model.extensionsAvailable { extensionsSection }

        section("Site data") {
            grid {
                button("Permissions", enabled: false) {}
                button("Canvas", enabled: false) {}
                button("Consent choices", enabled: true, selected: showingConsent) { showingConsent.toggle() }
                button("Dark mode settings", enabled: false) {}
            }
            if showingConsent { consentChoices }
            button("Forget this site…", enabled: isWeb) { forgetting = true }
        }

        footer
    }

    private var extensionsSection: some View {
        section("Extensions") {
            ForEach(model.extensions, id: \.id) { item in extensionRow(item) }
            grid {
                if let store = model.extensionStore {
                    button("Add from \(store)", enabled: !model.extensionBusy, id: "MainMenu.AddExtension",
                           action: actions.installFromStore)
                }
                button("Install from file…", enabled: !model.extensionBusy, id: "MainMenu.InstallExtensionFile",
                       action: actions.installFromFile)
            }
            Text(extensionsNote)
                .font(VeilPanel.font(11))
                .foregroundColor(VeilPanel.muted)
        }
    }

    private var extensionsNote: String {
        if model.extensionBusy { return "Working…" }
        let waiting = model.extensions.filter(\.needsRestart).map(\.name)
        if !waiting.isEmpty { return "Restart Veilryn to finish: \(waiting.joined(separator: ", "))." }
        if model.extensions.isEmpty {
            return "Open an extension's page on the Chrome Web Store or Firefox Add-ons, then add it here."
        }
        return "Tap an extension to open it. Extensions don't run in private tabs."
    }

    private func extensionRow(_ item: VeilrynExtensionItem) -> some View {
        HStack(spacing: 0) {
            Button { actions.runExtension(item.id) } label: {
                HStack(spacing: 10) {
                    Group {
                        if let icon = item.icon {
                            Image(uiImage: icon).resizable().scaledToFit()
                        } else {
                            Image(systemName: "puzzlepiece.extension").foregroundColor(VeilPanel.muted)
                        }
                    }
                    .frame(width: 22, height: 22)
                    .accessibilityHidden(true)
                    Text(item.name)
                        .font(VeilPanel.font(12, .medium))
                        .foregroundColor(VeilPanel.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if !item.isOn {
                        Text("Off").font(VeilPanel.font(10)).foregroundColor(VeilPanel.muted)
                    } else if !item.badge.isEmpty {
                        Text(item.badge)
                            .font(VeilPanel.font(10, .semibold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 5)
                            .background(Color.white, in: Capsule())
                    }
                }
                .padding(.leading, 12)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(VeilPressStyle())
            .disabled(!item.isOn || item.needsRestart || model.extensionBusy)
            .accessibilityHint("Opens the extension")
            Menu {
                if item.hasOptions && item.isOn && !item.needsRestart {
                    Button("Options") { actions.extensionOptions(item.id) }
                }
                Button(item.isOn ? "Turn off" : "Turn on") { actions.setExtensionOn(item.id, !item.isOn) }
                Button("Remove…", role: .destructive) { removing = (item.id, item.name) }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundColor(VeilPanel.text)
                    .frame(width: 44, height: 44)
            }
            .disabled(model.extensionBusy)
            .accessibilityLabel("\(item.name) options")
        }
        .background(VeilPanel.panel, in: CutCornerShape.button)
        .overlay(CutCornerShape.button.strokeBorder(VeilPanel.border, lineWidth: 1))
    }

    private func elementButtons(_ elements: [MenuElement]) -> some View {
        ForEach(Array(elements.enumerated()), id: \.offset) { _, element in
            button(element.title, enabled: element.isEnabled, selected: element.isActive, id: element.a11yId) {
                element.action?()
            }
        }
    }

    private func banner(_ title: String) -> some View {
        HStack(spacing: 8) {
            Button(action: actions.defaultBrowser) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(VeilPanel.font(13, .semibold)).foregroundColor(VeilPanel.text)
                    if let subtitle = model.bannerSubtitle {
                        Text(subtitle).font(VeilPanel.font(11)).foregroundColor(VeilPanel.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(action: actions.dismissBanner) {
                Image(systemName: "xmark")
                    .foregroundColor(VeilPanel.muted)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Dismiss")
        }
        .padding(.leading, 12)
        .background(VeilPanel.panel, in: CutCornerShape.chip)
        .overlay(CutCornerShape.chip.strokeBorder(VeilPanel.border, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    // MARK: - Ring

    private var adBlockingSub: String {
        if !model.hasBlockingLists { return "Choose a preset" }
        if !model.adBlockingEverywhere { return "Off everywhere" }
        return model.adBlockingOn ? "On for this site" : "Off for this site"
    }

    private var consentSub: String {
        if !model.consentEverywhere { return "Off everywhere" }
        if !model.consentSiteOn { return isWeb ? "Off for this site" : "Websites only" }
        return model.consentStatus ?? "On for this site"
    }

    private var consentChoices: some View {
        VStack(spacing: 6) {
            button(model.consentEverywhere ? "Automatic consent on" : "Automatic consent off",
                   enabled: true, selected: model.consentEverywhere) {
                actions.setConsentEverywhere(!model.consentEverywhere)
            }
            grid {
                ForEach(model.consentCategories, id: \.id) { category in
                    chip(category.title, category.accepted ? "Accept" : "Reject",
                         category.accepted, model.consentEverywhere, "") {
                        actions.setConsentCategory(category.id, !category.accepted)
                    }
                }
            }
            Text("Strictly necessary cookies are always accepted. Rules from Consent-O-Matic, bundled with Veilryn.")
                .font(VeilPanel.font(11))
                .foregroundColor(VeilPanel.muted)
        }
    }

    private var protections: [(label: String, on: Bool)] {
        [("Tracking protection", isWeb && model.trackingProtectionOn),
         ("Ad blocking", isWeb && model.adBlockingOn),
         ("Fingerprinting protection", false),
         ("Canvas protection", false),
         ("Link cleaning", model.cleanLinksOn),
         ("Consent manager", isWeb && model.consentSiteOn),
         ("Pop-up blocking", model.popupBlockingOn),
         ("HTTPS", isWeb && model.isSecure)]
    }

    private var gauge: some View {
        let list = protections
        let on = list.filter(\.on).count
        return VStack(spacing: 4) {
            ZStack {
                Canvas { context, size in
                    let scale = min(size.width, size.height) / 200
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    func point(_ radius: CGFloat, _ degrees: Double) -> CGPoint {
                        let angle = degrees * .pi / 180
                        return CGPoint(x: center.x + radius * scale * CGFloat(cos(angle)),
                                       y: center.y + radius * scale * CGFloat(sin(angle)))
                    }
                    for index in 0..<28 {
                        var tick = Path()
                        tick.move(to: point(70, 135 + Double(index) * 10))
                        tick.addLine(to: point(73, 135 + Double(index) * 10))
                        context.stroke(tick, with: .color(VeilPanel.graphite), lineWidth: 1)
                    }
                    let span = 270.0 / Double(list.count)
                    for (index, item) in list.enumerated() {
                        var segment = Path()
                        let start = 135 + Double(index) * span + 1.5
                        segment.addArc(center: center, radius: 84 * scale,
                                       startAngle: .degrees(start), endAngle: .degrees(start + span - 3),
                                       clockwise: false)
                        context.stroke(segment, with: .color(item.on ? .white : VeilPanel.border),
                                       lineWidth: 10 * scale)
                    }
                }
                VStack(spacing: 0) {
                    Text(model.trackersBlocked.map(String.init) ?? "—")
                        .font(VeilPanel.font(40, .light))
                        .foregroundColor(VeilPanel.text)
                    Text("TRACKERS BLOCKED")
                        .font(VeilPanel.font(8, .medium))
                        .foregroundColor(VeilPanel.muted)
                        .padding(.top, 6)
                    Text("\(on) / \(list.count) on")
                        .font(VeilPanel.font(11))
                        .foregroundColor(VeilPanel.text)
                        .padding(.top, 10)
                }
            }
            .frame(width: 184, height: 184)
            .padding(.bottom, -14)
            Text(model.siteLabel)
                .font(VeilPanel.font(13, .medium))
                .foregroundColor(VeilPanel.text)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(isWeb ? "Tap for site protections" : "Protections apply to websites")
                .font(VeilPanel.font(11))
                .foregroundColor(VeilPanel.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(model.siteLabel). \(on) of \(list.count) protections on: "
            + list.map { "\($0.label) \($0.on ? "on" : "off")" }.joined(separator: ", "))
    }

    // MARK: - Building blocks

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(title.uppercased())
                    .font(VeilPanel.font(9, .semibold))
                    .foregroundColor(VeilPanel.muted)
                    .accessibilityAddTraits(.isHeader)
                Rectangle().fill(VeilPanel.border).frame(height: 1)
            }
            content()
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private func grid<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)],
                  spacing: 6) { content() }
    }

    private func chip(_ name: String, _ sub: String, _ on: Bool, _ enabled: Bool, _ id: String,
                      action: @escaping () -> Void = {}) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(VeilPanel.font(12, .semibold)).foregroundColor(VeilPanel.text)
                    Text(sub)
                        .font(VeilPanel.font(10))
                        .foregroundColor(VeilPanel.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Rectangle()
                    .fill(on ? Color.white : Color.clear)
                    .overlay(Rectangle().stroke(on ? Color.white : VeilPanel.graphite, lineWidth: 1))
                    .frame(width: 16, height: 8)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(on ? VeilPanel.elevated : VeilPanel.panel, in: CutCornerShape.chip)
            .overlay(CutCornerShape.chip.strokeBorder(on ? VeilPanel.muted : VeilPanel.border, lineWidth: 1))
            .contentShape(CutCornerShape.chip)
        }
        .buttonStyle(VeilPressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityIdentifier(id)
    }

    private func button(_ title: String, enabled: Bool, selected: Bool = false, id: String = "",
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(VeilPanel.font(11, selected ? .semibold : .medium))
                .foregroundColor(selected ? .black : VeilPanel.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(selected ? Color.white : VeilPanel.panel, in: CutCornerShape.button)
                .overlay(CutCornerShape.button.strokeBorder(selected ? Color.white : VeilPanel.border,
                                                            lineWidth: 1))
                .contentShape(CutCornerShape.button)
        }
        .buttonStyle(VeilPressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityIdentifier(id)
    }

    private var footer: some View {
        HStack(spacing: 0) {
            footerButton("Reset site", enabled: isWeb, id: "MainMenu.ResetSite") { confirmingReset = true }
            Rectangle().fill(VeilPanel.border).frame(width: 1, height: 20)
            footerButton("Settings", enabled: true, id: "MainMenu.Settings", action: actions.settings)
        }
        .overlay(Rectangle().fill(VeilPanel.border).frame(height: 1), alignment: .top)
        .padding(.horizontal, 16)
        .padding(.top, 2)
    }

    private func footerButton(_ title: String, enabled: Bool, id: String = "",
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title.uppercased())
                .font(VeilPanel.font(10, .medium))
                .foregroundColor(VeilPanel.muted)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityIdentifier(id)
    }
}
