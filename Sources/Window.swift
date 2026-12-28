import AppKit
import SwiftUI

// The command-line SDK exposes SwiftUI.State as a macro but does not ship its
// SwiftUIMacros plugin, so state uses the public SwiftUICore property-wrapper
// spelling. Remove these aliases once the command-line tools include that plugin.
private typealias TextState = SwiftUICore.State<String>
private typealias FlagState = SwiftUICore.State<Bool>

extension MainPanel {
    var title: String {
        switch self {
        case .overview: "Overview"
        case .location: "System Location"
        case .timeZone: "Time Zones"
        case .appearance: "Appearance"
        case .menuBar: "Menu Bar"
        case .general: "General"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .location: "mappin.and.ellipse"
        case .timeZone: "globe"
        case .appearance: "circle.lefthalf.filled"
        case .menuBar: "menubar.rectangle"
        case .general: "gearshape"
        }
    }
}

extension View {
    /// The one card surface used across the window, so every page reads as one family.
    func cardBackground(cornerRadius: CGFloat = 12) -> some View {
        background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(.quinary))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(.separator, lineWidth: 0.5))
    }
}

struct DongbaWindow: View {
    @ObservedObject var controller: AppDelegate
    @ObservedObject var location: LocationModel

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<MainPanel?>(
                get: { controller.activePanel },
                set: { if let panel = $0 { controller.activePanel = panel } }
            )) {
                Section {
                    ForEach([MainPanel.overview, .location, .timeZone, .appearance], id: \.self) { panel in
                        NavigationLink(value: panel) { Label(panel.title, systemImage: panel.symbol) }
                    }
                }
                Section("Settings") {
                    ForEach([MainPanel.menuBar, .general], id: \.self) { panel in
                        NavigationLink(value: panel) { Label(panel.title, systemImage: panel.symbol) }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            page.navigationTitle(controller.activePanel.title)
        }
    }

    @ViewBuilder private var page: some View {
        switch controller.activePanel {
        case .overview: OverviewPage(controller: controller, location: location)
        case .location: LocationPane(model: location)
        case .timeZone: TimeZonePage(controller: controller)
        case .appearance: AppearancePage(controller: controller)
        case .menuBar: MenuBarPage(controller: controller)
        case .general: GeneralPage(controller: controller)
        }
    }
}

// MARK: - Overview

private struct OverviewPage: View {
    @ObservedObject var controller: AppDelegate
    @ObservedObject var location: LocationModel

    var body: some View {
        let now = Date()
        let actual = ZonePreference.actualTimeZone()
        let system = TimeZone.current
        let coordinate = ZoneLocation.resolved(for: actual, at: now)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    ClockCard(role: "Actual Time Zone", symbol: "location.fill", zone: actual, now: now, note: nil, badge: nil)
                    ClockCard(
                        role: "Disguise Time Zone",
                        symbol: "theatermasks.fill",
                        zone: system,
                        now: now,
                        note: relationText(ChinaClock.dayShift(at: now, shown: system, reference: actual)),
                        badge: ChinaClock.lagText(actual: actual, disguise: system, at: now)
                    )
                }
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Label("Appearance Today", systemImage: controller.currentAppearance == .light ? "sun.max.fill" : "moon.fill")
                            .font(.headline)
                        Text(controller.appearanceControl == .automatic ? "Automatic (Sunrise/Sunset)" : "Manual (\(controller.appearanceControl.label))")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(controller.appearanceDescription).font(.callout).foregroundStyle(.secondary)
                    }
                    DayTimelineBar(timeline: SolarDay.timeline(on: now, timeZone: actual, coordinate: coordinate), now: now, zone: actual)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardBackground()
                LocationCard(controller: controller, location: location)
                if let error = controller.settingsError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(24)
            .frame(maxWidth: 780)
            .frame(maxWidth: .infinity)
        }
    }

    private func relationText(_ shift: Int) -> String? {
        switch shift {
        case 0: nil
        case -1: "day before"
        case 1: "day after"
        default: shift < 0 ? "\(-shift) days before" : "\(shift) days after"
        }
    }
}

private struct ClockCard: View {
    let role: String
    let symbol: String
    let zone: TimeZone
    let now: Date
    let note: String?
    let badge: String?

    var body: some View {
        let choice = ZoneCatalog.choice(identifier: zone.identifier, at: now)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(role, systemImage: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let badge { Pill(text: badge, tint: .orange) }
            }
            Text(ChinaClock.timeText(at: now, timeZone: zone))
                .font(.system(size: 46, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .padding(.top, 2)
            Text([ChinaClock.dateText(at: now, timeZone: zone), note].compactMap { $0 }.joined(separator: " · "))
                .font(.body.weight(.medium))
            Text("\(choice.place) · \(choice.offset)")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }
}

private struct LocationCard: View {
    @ObservedObject var controller: AppDelegate
    @ObservedObject var location: LocationModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "mappin.circle.fill")
                .font(.system(size: 28))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .red)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("System Location").font(.headline)
                    if location.busy { Pill(text: "Working", tint: .blue) }
                    else if location.hasError { Pill(text: "Needs Attention", tint: .orange) }
                    else if location.verified { Pill(text: "Verified", tint: .green) }
                }
                if location.hasError {
                    Text(location.message).font(.callout).foregroundStyle(.secondary)
                } else if let point = location.currentLocation {
                    Text(String(format: "%.6f, %.6f", locale: Locale(identifier: "en_US_POSIX"), point.coordinate.latitude, point.coordinate.longitude))
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else {
                    Text("Waiting for a location reading…").font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Open Map") { controller.activePanel = .location }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }
}

private struct Pill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .foregroundStyle(tint)
            .background(tint.opacity(0.15), in: Capsule())
    }
}

/// A 24-hour bar in the actual time zone: light and dark spans, sunrise and sunset above, hours below.
private struct DayTimelineBar: View {
    let timeline: DayTimeline
    let now: Date
    let zone: TimeZone

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geometry in
                ForEach(Array(timeline.marks.enumerated()), id: \.offset) { _, mark in
                    Text("\(mark.appearance == .light ? "Sunrise" : "Sunset") \(ChinaClock.timeText(at: mark.date, timeZone: zone))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .position(x: clamped(geometry.size.width * mark.fraction, width: geometry.size.width, margin: 46),
                                  y: geometry.size.height / 2)
                }
            }
            .frame(height: 16)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    ForEach(Array(timeline.segments.enumerated()), id: \.offset) { _, segment in
                        Rectangle()
                            .fill(segment.appearance == .light ? Color.orange.opacity(0.45) : Color.indigo.opacity(0.5))
                            .frame(width: max(geometry.size.width * (segment.end - segment.start), 0), height: 12)
                            .offset(x: geometry.size.width * segment.start)
                    }
                }
                .frame(width: geometry.size.width, height: 12, alignment: .leading)
                .clipShape(Capsule())
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary)
                        .frame(width: 3, height: 22)
                        .offset(x: geometry.size.width * timeline.fraction(of: now) - 1.5)
                        .help("Now \(ChinaClock.timeText(at: now, timeZone: zone))")
                }
                .frame(height: geometry.size.height)
            }
            .frame(height: 22)
            GeometryReader { geometry in
                ForEach(timeline.ticks, id: \.hour) { tick in
                    Text("\(tick.hour):00")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                        .position(x: clamped(geometry.size.width * tick.fraction, width: geometry.size.width, margin: 16),
                                  y: geometry.size.height / 2)
                }
            }
            .frame(height: 14)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(timeline.marks.map {
            "\($0.appearance == .light ? "Sunrise" : "Sunset") \(ChinaClock.timeText(at: $0.date, timeZone: zone))"
        }.joined(separator: ", "))
    }

    private func clamped(_ x: Double, width: Double, margin: Double) -> Double {
        min(max(x, margin), max(width - margin, margin))
    }
}

// MARK: - Time zones

private struct TimeZonePage: View {
    @ObservedObject var controller: AppDelegate

    var body: some View {
        let now = Date()
        let actual = ZonePreference.actualTimeZone()
        let system = TimeZone.current
        let groups = controller.availableZones
        Form {
            Section {
                ZoneRow(zone: actual, now: now, groups: groups) { controller.changeActualZone($0) }
            } header: {
                Text("Actual Time Zone")
            } footer: {
                Text("The menu bar clock and automatic appearance follow this time zone. The Mac's system time zone and location are not changed.")
            }
            Section {
                ZoneRow(zone: system, now: now, groups: groups) { controller.changeSystemZone($0) }
            } header: {
                Text("Disguise Time Zone")
            } footer: {
                Text("This is the Mac's system time zone, so the system clock changes with it. An administrator password is required after confirming.")
            }
            Section("Comparison") {
                LabeledContent("Actual", value: ChinaClock.zoneLine(at: now, timeZone: actual))
                LabeledContent("Disguise", value: ChinaClock.zoneLine(at: now, timeZone: system))
                LabeledContent("Difference", value: ChinaClock.lagText(actual: actual, disguise: system, at: now).map { "Disguise is \($0)" } ?? "No difference")
            }
        }
        .formStyle(.grouped)
    }
}

private struct ZoneRow: View {
    let zone: TimeZone
    let now: Date
    let groups: [ZoneGroup]
    let onPick: (String) -> Void
    @FlagState private var picking = false

    var body: some View {
        let choice = ZoneCatalog.choice(identifier: zone.identifier, at: now)
        LabeledContent {
            Button {
                picking = true
            } label: {
                Label("Change…", systemImage: "magnifyingglass")
            }
            .popover(isPresented: $picking, arrowEdge: .bottom) {
                ZoneSearchList(selected: zone.identifier, groups: groups) { identifier in
                    picking = false
                    // Let the popover close before the confirmation alert opens.
                    DispatchQueue.main.async { onPick(identifier) }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(choice.place)  \(choice.offset)").font(.body.weight(.medium))
                Text(ZoneCatalog.localizedName(for: zone.identifier) ?? zone.identifier)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct ZoneSearchList: View {
    let selected: String
    let groups: [ZoneGroup]
    let onPick: (String) -> Void
    @TextState private var query = ""

    var body: some View {
        let shown = ZoneCatalog.filter(groups, query: query)
        VStack(spacing: 0) {
            // The popover inherits the grouped form's environment, which would right-align
            // a titled field; hide the label and align the text explicitly.
            TextField("Search time zones", text: $query, prompt: Text("Search cities or zones, e.g. New York, Tokyo"))
                .labelsHidden()
                .multilineTextAlignment(.leading)
                .textFieldStyle(.roundedBorder)
                .padding(12)
            Divider()
            if shown.isEmpty {
                ContentUnavailableView.search(text: query)
                    .frame(maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List {
                        ForEach(shown, id: \.key) { group in
                            Section(group.title) {
                                ForEach(group.zones, id: \.identifier) { zone in
                                    Button {
                                        onPick(zone.identifier)
                                    } label: {
                                        ZoneSearchRow(zone: zone, selected: zone.identifier == selected)
                                    }
                                    .buttonStyle(.plain)
                                    .id(zone.identifier)
                                }
                            }
                        }
                    }
                    .listStyle(.inset)
                    .onAppear { proxy.scrollTo(selected, anchor: .center) }
                }
            }
        }
        .frame(width: 360, height: 440)
    }
}

private struct ZoneSearchRow: View {
    let zone: ZoneChoice
    let selected: Bool

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(zone.place)
                if let local = ZoneCatalog.localizedName(for: zone.identifier) {
                    Text(local).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(zone.offset).font(.callout).monospacedDigit().foregroundStyle(.secondary)
            Image(systemName: "checkmark")
                .foregroundStyle(.tint)
                .opacity(selected ? 1 : 0)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

// MARK: - Appearance

private struct AppearancePage: View {
    @ObservedObject var controller: AppDelegate

    var body: some View {
        let now = Date()
        let actual = ZonePreference.actualTimeZone()
        let coordinate = ZoneLocation.resolved(for: actual, at: now)
        let place = ZoneCatalog.choice(identifier: actual.identifier, at: now).place
        let automatic = controller.appearanceControl == .automatic
        let system = controller.systemAppearance
        let target = controller.currentAppearance
        Form {
            Section {
                Picker("Appearance mode", selection: Binding(
                    get: { controller.appearanceControl },
                    set: { controller.selectAppearanceControl($0) }
                )) {
                    ForEach(AppearanceControl.allCases) { control in Text(control.label).tag(control) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Current", value: system.label)
                if let problem = controller.appearanceError
                    ?? (system == target ? nil : "The system appearance is \(system.label), but your settings call for \(target.label).") {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                LabeledContent("Next switch", value: automatic ? controller.appearanceDescription : "Manual mode does not switch automatically")
            } footer: {
                Text("Automatic mode switches at sunrise and sunset in the actual time zone's city. City coordinates come from the system's zone.tab.")
            }
            Section("Today · \(place)") {
                DayTimelineBar(timeline: SolarDay.timeline(on: now, timeZone: actual, coordinate: coordinate), now: now, zone: actual)
                    .padding(.vertical, 6)
                LabeledContent("City coordinates", value: String(format: "%.2f, %.2f", coordinate.latitude, coordinate.longitude))
            }
            Section {
                LabeledContent {
                    Button("Open Automation Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("System Permission")
                        Text("GeoShift needs permission to control System Events to switch the appearance.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Menu bar

private struct MenuBarPage: View {
    @ObservedObject var controller: AppDelegate

    var body: some View {
        let now = Date()
        let actual = ZonePreference.actualTimeZone()
        let system = TimeZone.current
        let appearance = controller.currentAppearance
        let selected = controller.menuBarStyle
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 14) {
                        Spacer(minLength: 0)
                        Image(systemName: "wifi")
                        Image(systemName: "battery.75percent")
                        MenuBarSample(
                            style: selected,
                            text: ChinaClock.menuBarText(style: selected, at: now, actual: actual, system: system),
                            appearance: appearance
                        )
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.accentColor.opacity(0.7), lineWidth: 1))
                        Text(ChinaClock.zoneLine(at: now, timeZone: system)).monospacedDigit()
                    }
                    .font(.system(size: 13))
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(.bar, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text("GeoShift is highlighted. The system clock (disguise time zone) is on its right.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            } header: {
                Text("Preview")
            }
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    ForEach(MenuBarStyle.allCases) { style in
                        StyleOption(
                            style: style,
                            text: ChinaClock.menuBarText(style: style, at: now, actual: actual, system: system),
                            appearance: appearance,
                            selected: style == selected
                        ) {
                            controller.selectMenuBarStyle(style)
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Style")
            } footer: {
                Text("In the compact style, +1 or −1 means the actual time zone is a day ahead of or behind the system clock. Nothing is shown when the dates match. The full date, weekday, and city are in the first line of the drop-down menu and in the tooltip.")
            }
        }
        .formStyle(.grouped)
    }
}

/// A SwiftUI stand-in for the status item, used for previews only.
private struct MenuBarSample: View {
    let style: MenuBarStyle
    let text: MenuBarText
    let appearance: DayAppearance

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: appearance == .light ? "sun.max" : "moon")
            switch style {
            case .compact, .full:
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(text.time)
                    if let badge = text.dayBadge {
                        Text(badge).font(.system(size: 9, weight: .semibold)).baselineOffset(5)
                    }
                }
            case .twoLine:
                VStack(spacing: -1) {
                    Text(text.caption ?? "").font(.system(size: 9, weight: .medium))
                    Text(text.time).font(.system(size: 11, weight: .semibold))
                }
            case .iconOnly:
                EmptyView()
            }
        }
        .font(.system(size: 13))
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
    }
}

private struct StyleOption: View {
    let style: MenuBarStyle
    let text: MenuBarText
    let appearance: DayAppearance
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                MenuBarSample(style: style, text: text, appearance: appearance)
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .background(.bar, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                HStack(spacing: 6) {
                    Text(style.label).font(.headline)
                    if style == .compact {
                        Text("Default").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                }
                Text(style.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.08) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: selected ? 2 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(style.label), \(style.detail)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - General

private struct GeneralPage: View {
    @ObservedObject var controller: AppDelegate

    var body: some View {
        Form {
            Section {
                Toggle("Launch GeoShift at login", isOn: Binding(
                    get: { controller.loginEnabled },
                    set: { controller.setLoginEnabled($0) }
                ))
            } footer: {
                Text("GeoShift stays in the menu bar after you close the window. Reopen the window from the menu bar or with ⌘O.")
            }
            if let error = controller.settingsError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            Section("About") {
                LabeledContent("Version", value: version)
                LabeledContent("Place search", value: "OpenStreetMap Nominatim")
                Link("OpenStreetMap Copyright and License", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
            }
            Section {
                Button("Quit GeoShift", role: .destructive) { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}
