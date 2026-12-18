/*
    SPDX-FileCopyrightText: 2026 Teramips
    SPDX-License-Identifier: GPL-2.0-or-later
*/
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PC3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.plasma.plasma5support as P5Support
import org.kde.plasma.workspace.dbus as DBus
import org.kde.kirigami as Kirigami

PlasmoidItem {
    id: root

    readonly property var cfg: Plasmoid.configuration
    readonly property string backend: {
        const p = decodeURIComponent(Qt.resolvedUrl("../code/ddcbright.sh").toString().replace(/^file:\/\//, ""))
        return "bash '" + p.replace(/'/g, "'\\''") + "'"
    }

    // Two backends:
    //  "kde": Plasma's own power manager (PowerDevil, org.kde.ScreenBrightness). Preferred.
    //         Its brightness value is the *normal* level: idle dimming is applied on top as a
    //         separate ratio, so a dimmed screen still reads (and gets set) as its normal level,
    //         and PowerDevil restores the right value when it undims.
    //  "ddc": ddcutil directly, for systems where PowerDevil doesn't manage the monitor.
    readonly property string sbService: "org.kde.ScreenBrightness"
    readonly property string sbPath: "/org/kde/ScreenBrightness"
    readonly property string clientContext: "com.teramips.ddcbrightness"

    // detecting | ok | none | nocmd | perm
    property string status: "detecting"
    property string mode: ""        // kde | ddc
    property int level: -1          // percentage shown in the panel (first monitor)
    property int lastLevel: 50      // for middle-click toggle
    property int wheelAccum: 0
    property int scanId: 0
    property var pending: ({})      // ddc: bus -> raw value waiting to be sent
    property var busy: ({})         // ddc: bus -> true while a set is running
    // kde mode fast path: display key -> { bus, max } for monitors ddcutil can also reach.
    // PowerDevil debounces DDC writes (~0.5-1 s); we write the same value straight away and
    // still tell PowerDevil, so both agree and dimming/undim keep working.
    property var direct: ({})

    ListModel { id: monitors }      // { key, bus, name, serial, pct, max }

    readonly property var presetList: String(cfg.presets).split(",")
        .map(s => parseInt(s)).filter(n => !isNaN(n) && n >= 0 && n <= 100)

    readonly property string iconName: status !== "ok" || level < 0 ? "video-display"
        : level < 50 ? "brightness-low" : "brightness-high"

    Plasmoid.icon: iconName
    Plasmoid.status: status === "detecting" || status === "ok"
        ? PlasmaCore.Types.ActiveStatus : PlasmaCore.Types.PassiveStatus
    toolTipMainText: i18n("Monitor Brightness")
    toolTipSubText: {
        if (status === "detecting") return i18n("Looking for monitors…")
        if (status !== "ok") return messageFor(status).title
        let lines = []
        for (let i = 0; i < monitors.count; i++) {
            const m = monitors.get(i)
            lines.push(m.name + ": " + (m.pct < 0 ? "…" : m.pct + "%"))
        }
        return lines.join("\n")
    }
    preferredRepresentation: (Plasmoid.formFactor === PlasmaCore.Types.Horizontal || Plasmoid.formFactor === PlasmaCore.Types.Vertical) ? compactRepresentation : fullRepresentation

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18n("Rescan Monitors")
            icon.name: "view-refresh"
            onTriggered: root.rescan()
        }
    ]

    // ---------------- logic ----------------
    function messageFor(s) {
        switch (s) {
        case "nocmd": return { title: i18n("ddcutil is not installed"),
                               body: i18n("Install the “ddcutil” package from your distribution, then rescan.") }
        case "perm":  return { title: i18n("No access to the monitor bus"),
                               body: i18n("Your user cannot open /dev/i2c-*. Add yourself to the “i2c” group (sudo usermod -aG i2c $USER) and log in again.") }
        default:      return { title: i18n("No DDC/CI monitor found"),
                               body: i18n("Make sure DDC/CI is enabled in the monitor’s on-screen menu. Laptop panels and most TVs do not support it.") }
        }
    }

    function run(args) { exec.connectSource(backend + " " + args) }

    function prettyLabel(label) {
        // "Dell Inc. Dell U4919DW" -> "Dell U4919DW"
        const m = String(label).match(/^(\S+)\b.*?\s(\1\b.*)$/)
        return m ? m[2] : String(label)
    }

    function rescan() {
        status = "detecting"
        const id = ++scanId
        DBus.SessionBus.asyncCall({ service: sbService, path: sbPath, iface: "org.freedesktop.DBus.Properties",
                                    member: "Get", arguments: [sbService, "DisplaysDBusNames"] },
            (reply) => { if (id === scanId) kdeDisplays(id, reply.value || []) },
            () => { if (id === scanId) ddcScan() })
    }
    function kdeDisplays(id, names) {
        if (names.length === 0) { ddcScan(); return }
        let found = []
        let left = names.length
        for (const n of names) {
            DBus.SessionBus.asyncCall({ service: sbService, path: sbPath + "/" + n, iface: "org.freedesktop.DBus.Properties",
                                        member: "GetAll", arguments: [sbService + ".Display"] },
                (reply) => {
                    const p = reply.value || {}
                    const v = (x) => (x && x.value !== undefined) ? x.value : x
                    const max = Number(v(p.MaxBrightness)) || 0
                    if (max > 0) found.push({ key: n, bus: "", serial: "", max: max,
                        name: v(p.IsInternal) ? i18n("Built-in display") : prettyLabel(v(p.Label) || n),
                        pct: Math.round(Number(v(p.Brightness)) * 100 / max), internal: !!v(p.IsInternal) })
                    if (--left === 0) kdeDone(id, names, found)
                },
                () => { if (--left === 0) kdeDone(id, names, found) })
        }
    }
    function kdeDone(id, names, found) {
        if (id !== scanId) return
        if (found.length === 0) { ddcScan(); return }
        found.sort((a, b) => (a.internal - b.internal) || (names.indexOf(a.key) - names.indexOf(b.key)))
        monitors.clear()
        for (const m of found) monitors.append({ key: m.key, bus: m.bus, name: m.name, serial: m.serial, pct: m.pct, max: m.max })
        mode = "kde"
        status = "ok"
        syncLevel()
        direct = {}
        if (found.some(m => !m.internal)) run("list")   // map displays to i2c buses for the fast path
    }
    function ddcScan() {
        mode = "ddc"
        run("list")
    }

    function refreshAll() {
        if (mode !== "ddc") return
        for (let i = 0; i < monitors.count; i++) {
            const bus = monitors.get(i).bus
            if (!busy[bus] && pending[bus] === undefined) run("get " + bus)
        }
    }
    function indexOfKey(key) {
        for (let i = 0; i < monitors.count; i++) if (monitors.get(i).key === key) return i
        return -1
    }
    function syncLevel() {
        level = monitors.count > 0 ? monitors.get(0).pct : -1
    }

    function setMonitor(i, pct) {
        const m = monitors.get(i)
        if (!m) return
        pct = Math.max(0, Math.min(100, Math.round(pct)))
        monitors.setProperty(i, "pct", pct)
        if (i === 0) syncLevel()
        const raw = Math.round(pct * m.max / 100)
        if (mode === "kde") {
            // flag 1 = don't show the on-screen indicator; PowerDevil coalesces DDC writes itself
            DBus.SessionBus.asyncCall({ service: sbService, path: sbPath + "/" + m.key, iface: sbService + ".Display",
                                        member: "SetBrightnessWithContext",
                                        arguments: [new DBus.int32(raw), new DBus.uint32(1), new DBus.string(clientContext)] },
                () => {}, () => root.rescan())
            const d = direct[m.key]
            if (d && d.max > 0) {
                pending[d.bus] = Math.round(pct * d.max / 100)
                flush(d.bus)
            }
        } else {
            pending[m.bus] = raw
            flush(m.bus)
        }
    }
    function setPanel(pct) {
        if (monitors.count === 0) return
        if (cfg.panelControlsAll) for (let i = 0; i < monitors.count; i++) setMonitor(i, pct)
        else setMonitor(0, pct)
    }
    function step(delta) {
        if (level >= 0) setPanel(level + delta)
    }
    function toggleMiddle() {
        if (level < 0) return
        if (level !== cfg.middleClickValue) { lastLevel = level; setPanel(cfg.middleClickValue) }
        else setPanel(lastLevel)
    }
    // ddcutil results while PowerDevil is the main backend: build/use the fast path
    function kdeExec(cmd, bus, out) {
        if (cmd === "list") {
            if (out.startsWith("ERR")) return
            const lines = out.split("\n").filter(l => l.includes("|"))
            const ext = []
            for (let i = 0; i < monitors.count; i++) if (monitors.get(i).name !== i18n("Built-in display")) ext.push(i)
            const norm = (x) => String(x).toLowerCase().replace(/[^a-z0-9]/g, "")
            for (const line of lines) {
                const [b, id] = line.split("|")
                const model = norm((id || "").split(":")[1] || "")
                let hit = ext.find(i => model && (norm(monitors.get(i).name).includes(model) || model.includes(norm(monitors.get(i).name))))
                if (hit === undefined && lines.length === 1 && ext.length === 1) hit = ext[0]
                if (hit === undefined) continue
                const key = monitors.get(hit).key
                if (Object.values(direct).some(d => d.bus === b)) continue
                direct[key] = { bus: b, max: 0 }
                run("get " + b)   // learn the monitor's own VCP max before using it
            }
        } else if (cmd === "get") {
            const key = Object.keys(direct).find(k => direct[k].bus === bus)
            if (!key) return
            const max = Number(out.split(" ")[1])
            if (out.startsWith("ERR") || !(max > 0)) delete direct[key]
            else direct[key].max = max
        } else if (cmd === "set") {
            delete busy[bus]
            if (out.startsWith("ERR")) {   // give up on the fast path for this bus; PowerDevil still applies it
                for (const k of Object.keys(direct)) if (direct[k].bus === bus) delete direct[k]
                delete pending[bus]
                return
            }
            flush(bus)
        }
    }
    function flush(bus) {
        if (busy[bus] || pending[bus] === undefined) return
        busy[bus] = true
        const v = pending[bus]
        delete pending[bus]
        run("set " + bus + " " + v)
    }

    // PowerDevil: live updates from any source (keyboard keys, its own applet, this widget, undim)
    DBus.SignalWatcher {
        service: root.sbService
        path: root.sbPath
        iface: root.sbService
        function dbusBrightnessChanged(name, value, sourceClient, sourceContext) {
            // arguments arrive as DBus value wrappers: unwrap before comparing
            if (root.mode !== "kde" || String(sourceContext) === root.clientContext) return  // own echo: already shown
            const i = root.indexOfKey(String(name))
            if (i < 0) return
            const pct = Math.round(Number(value) * 100 / monitors.get(i).max)
            monitors.setProperty(i, "pct", pct)
            if (i === 0) root.syncLevel()
        }
        function dbusBrightnessRangeChanged() { root.rescan() }
        function dbusDisplayAdded() { root.rescan() }
        function dbusDisplayRemoved() { root.rescan() }
    }

    // PowerDevil started after us (e.g. at login): switch over to it
    DBus.DBusServiceWatcher {
        busType: DBus.BusType.Session
        watchedService: root.sbService
        onRegisteredChanged: if (registered && root.mode !== "kde") root.rescan()
    }

    P5Support.DataSource {
        id: exec
        engine: "executable"
        connectedSources: []
        onNewData: (source, data) => {
            disconnectSource(source)
            const out = String(data["stdout"] || "").trim()
            const args = source.slice(root.backend.length + 1).split(" ")
            const cmd = args[0], bus = args[1]
            if (root.mode === "kde") { root.kdeExec(cmd, bus, out); return }
            if (root.mode !== "ddc") return

            if (cmd === "list") {
                if (out.startsWith("ERR")) {
                    monitors.clear(); root.status = out.split(" ")[1] || "none"; root.syncLevel()
                    return
                }
                monitors.clear()
                for (const line of out.split("\n")) {
                    const [b, id] = line.split("|")
                    if (!b) continue
                    const parts = (id || "").split(":")
                    monitors.append({ key: "bus" + b, bus: b, name: parts[1] || parts[0] || ("Bus " + b),
                                      serial: parts[2] || "", pct: -1, max: 100 })
                }
                root.status = monitors.count > 0 ? "ok" : "none"
                root.syncLevel()
                root.refreshAll()
            } else if (cmd === "get") {
                const i = root.indexOfKey("bus" + bus)
                if (i < 0) return
                if (out.startsWith("ERR") || !out) { root.rescan(); return }  // monitor gone / bus changed
                if (root.busy[bus] || root.pending[bus] !== undefined) return
                const [cur, max] = out.split(" ").map(Number)
                if (max > 0) {
                    monitors.setProperty(i, "max", max)
                    monitors.setProperty(i, "pct", Math.round(cur * 100 / max))
                    if (i === 0) root.syncLevel()
                }
            } else if (cmd === "set") {
                delete root.busy[bus]
                if (out.startsWith("ERR")) { root.rescan(); return }
                root.flush(bus)
            }
        }
    }

    Component.onCompleted: rescan()

    // Monitor asleep / i2c not ready at login: keep retrying until one answers.
    Timer {
        interval: 30000
        running: root.status !== "ok" && root.status !== "detecting" && root.status !== "nocmd"
        repeat: true
        onTriggered: root.rescan()
    }

    // ddc mode only: pick up changes made with the monitor's own buttons
    Timer {
        interval: Math.max(10, root.cfg.refreshInterval) * 1000
        running: root.mode === "ddc" && root.cfg.refreshInterval > 0 && root.status === "ok"
        repeat: true
        onTriggered: root.refreshAll()
    }

    // ---------------- panel ----------------
    compactRepresentation: MouseArea {
        id: compact
        readonly property bool vertical: Plasmoid.formFactor === PlasmaCore.Types.Vertical
        readonly property bool wide: !vertical && root.status === "ok"
        Layout.minimumWidth: vertical ? -1 : row.implicitWidth + Kirigami.Units.smallSpacing * 2
        Layout.preferredWidth: Layout.minimumWidth
        Layout.minimumHeight: vertical ? row.implicitHeight : -1
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        hoverEnabled: true
        onClicked: (mouse) => {
            if (mouse.button === Qt.MiddleButton) root.toggleMiddle()
            else root.expanded = !root.expanded
        }
        onWheel: (wheel) => {
            root.wheelAccum += wheel.angleDelta.y || wheel.angleDelta.x
            while (root.wheelAccum >= 120) { root.step(root.cfg.stepSize); root.wheelAccum -= 120 }
            while (root.wheelAccum <= -120) { root.step(-root.cfg.stepSize); root.wheelAccum += 120 }
        }

        GridLayout {
            id: row
            anchors.centerIn: parent
            flow: compact.vertical ? GridLayout.TopToBottom : GridLayout.LeftToRight
            columnSpacing: Kirigami.Units.smallSpacing
            rowSpacing: 0

            Kirigami.Icon {
                source: root.iconName
                active: compact.containsMouse
                Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                Layout.preferredHeight: Layout.preferredWidth
                Layout.alignment: Qt.AlignCenter
            }
            PC3.Slider {
                visible: compact.wide && root.cfg.showSlider
                Layout.preferredWidth: Kirigami.Units.gridUnit * root.cfg.sliderWidth
                Layout.alignment: Qt.AlignVCenter
                from: 0; to: 100; stepSize: 1
                value: Math.max(0, root.level)
                enabled: root.level >= 0
                onMoved: root.setPanel(value)
            }
            PC3.Label {
                visible: root.status === "ok" && (root.cfg.showPercent || compact.vertical)
                text: root.level < 0 ? "…" : root.level + "%"
                Layout.minimumWidth: compact.vertical ? -1 : metrics.width
                horizontalAlignment: compact.vertical ? Text.AlignHCenter : Text.AlignRight
                Layout.alignment: Qt.AlignCenter
                font.features: { "tnum": 1 }
                font.pixelSize: compact.vertical ? Kirigami.Theme.smallFont.pixelSize : Kirigami.Theme.defaultFont.pixelSize
                TextMetrics { id: metrics; text: "100%" }
            }
        }
    }

    // ---------------- popup ----------------
    fullRepresentation: PlasmaExtras.Representation {
        Layout.minimumWidth: Kirigami.Units.gridUnit * 18
        Layout.preferredHeight: content.implicitHeight + header.implicitHeight + Kirigami.Units.largeSpacing * 2
        collapseMarginsHint: true

        header: PlasmaExtras.PlasmoidHeading {
            RowLayout {
                anchors.fill: parent
                Kirigami.Heading {
                    Layout.fillWidth: true
                    leftPadding: Kirigami.Units.smallSpacing
                    level: 1
                    text: i18n("Monitor Brightness")
                    elide: Text.ElideRight
                }
                PC3.ToolButton {
                    icon.name: "view-refresh"
                    enabled: root.status !== "detecting"
                    onClicked: root.rescan()
                    PC3.ToolTip { text: i18n("Rescan monitors") }
                }
            }
        }

        ColumnLayout {
            id: content
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Kirigami.Units.largeSpacing
            spacing: Kirigami.Units.largeSpacing

            PlasmaExtras.PlaceholderMessage {
                visible: root.status !== "ok"
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignCenter
                iconName: root.status === "detecting" ? "view-refresh" : "video-display"
                text: root.status === "detecting" ? i18n("Looking for monitors…") : root.messageFor(root.status).title
                explanation: root.status === "detecting" ? "" : root.messageFor(root.status).body
            }

            Repeater {
                model: root.status === "ok" ? monitors : null
                delegate: ColumnLayout {
                    id: mon
                    required property int index
                    required property string name
                    required property string serial
                    required property int pct
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.smallSpacing

                    RowLayout {
                        Layout.fillWidth: true
                        Kirigami.Icon {
                            source: pct < 0 ? "video-display" : pct < 50 ? "brightness-low" : "brightness-high"
                            Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                            Layout.preferredHeight: Layout.preferredWidth
                        }
                        PC3.Label {
                            Layout.fillWidth: true
                            text: name
                            elide: Text.ElideRight
                            font.weight: Font.DemiBold
                        }
                        PC3.Label {
                            text: pct < 0 ? "…" : pct + "%"
                            font.features: { "tnum": 1 }
                        }
                    }
                    PC3.Slider {
                        Layout.fillWidth: true
                        from: 0; to: 100; stepSize: 1
                        value: Math.max(0, pct)
                        enabled: pct >= 0
                        onMoved: root.setMonitor(index, value)
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        visible: root.presetList.length > 0
                        Repeater {
                            model: root.presetList
                            PC3.Button {
                                required property int modelData
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                text: modelData + "%"
                                down: mon.pct === modelData
                                onClicked: root.setMonitor(mon.index, modelData)
                            }
                        }
                    }
                }
            }

            PC3.Label {
                visible: root.status === "ok"
                Layout.fillWidth: true
                text: i18n("Scroll on the panel: ±%1%  ·  Middle-click: %2%", root.cfg.stepSize, root.cfg.middleClickValue)
                opacity: 0.6
                font: Kirigami.Theme.smallFont
                wrapMode: Text.Wrap
            }
        }
    }
}
