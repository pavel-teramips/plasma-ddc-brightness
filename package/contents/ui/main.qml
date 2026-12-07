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
import org.kde.kirigami as Kirigami

PlasmoidItem {
    id: root

    readonly property var cfg: Plasmoid.configuration
    readonly property string backend: {
        const p = decodeURIComponent(Qt.resolvedUrl("../code/ddcbright.sh").toString().replace(/^file:\/\//, ""))
        return "bash '" + p.replace(/'/g, "'\\''") + "'"
    }

    // detecting | ok | none | nocmd | perm
    property string status: "detecting"
    property int level: -1          // percentage shown in the panel (first monitor)
    property int lastLevel: 50      // for middle-click toggle
    property int wheelAccum: 0
    property var pending: ({})      // bus -> raw value waiting to be sent
    property var busy: ({})         // bus -> true while a set is running

    ListModel { id: monitors }      // { bus, name, serial, pct, max }

    readonly property var presetList: String(cfg.presets).split(",")
        .map(s => parseInt(s)).filter(n => !isNaN(n) && n >= 0 && n <= 100)

    readonly property string iconName: status !== "ok" || level < 0 ? "video-display"
        : level < 34 ? "brightness-low"
        : level < 67 ? "brightness-medium" : "brightness-high"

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

    function rescan() {
        status = "detecting"
        run("list")
    }
    function refreshAll() {
        for (let i = 0; i < monitors.count; i++) {
            const bus = monitors.get(i).bus
            if (!busy[bus] && pending[bus] === undefined) run("get " + bus)
        }
    }
    function indexOfBus(bus) {
        for (let i = 0; i < monitors.count; i++) if (monitors.get(i).bus === bus) return i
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
        pending[m.bus] = Math.round(pct * m.max / 100)
        flush(m.bus)
        if (i === 0) syncLevel()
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
    function flush(bus) {
        if (busy[bus] || pending[bus] === undefined) return
        busy[bus] = true
        const v = pending[bus]
        delete pending[bus]
        run("set " + bus + " " + v)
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
                    monitors.append({ bus: b, name: parts[1] || parts[0] || ("Bus " + b),
                                      serial: parts[2] || "", pct: -1, max: 100 })
                }
                root.status = monitors.count > 0 ? "ok" : "none"
                root.syncLevel()
                root.refreshAll()
            } else if (cmd === "get") {
                const i = root.indexOfBus(bus)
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

    Timer {
        interval: Math.max(10, root.cfg.refreshInterval) * 1000
        running: root.cfg.refreshInterval > 0 && root.status === "ok"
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
                            source: pct < 0 ? "video-display" : pct < 34 ? "brightness-low" : pct < 67 ? "brightness-medium" : "brightness-high"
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
