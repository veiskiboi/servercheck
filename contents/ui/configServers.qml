pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtCore
import org.kde.kirigami as Kirigami

Item {
    id: root

    implicitWidth: 420
    implicitHeight: Math.min(540, col.implicitHeight)

    property string cfg_savedServers: "[]"

    Settings {
        id: sharedSettings
        category: "io.github.veiskiboi.servercheck.minimal"

        property string servers: ""
        property int refreshInterval: 10
        property string checkMethods: "[\"http\"]"
    }

    Settings {
        id: statusSettings
        category: "io.github.veiskiboi.servercheck.status"

        property string results: "{}"
    }

    ListModel {
        id: serverModel
    }

    Timer {
        interval: 1500
        repeat: true
        running: true

        onTriggered: {
            sharedSettings.sync()

            const interval = Math.max(
                1,
                Number(sharedSettings.value("refreshInterval", 10)) || 10
            )
            if (refreshIntervalField.value !== interval && !refreshIntervalField.activeFocus) {
                refreshIntervalField.value = interval
            }

            if (!httpCheckBox.activeFocus && !netcatCheckBox.activeFocus) {
                const list = root.normalizeMethodsList(
                    sharedSettings.value("checkMethods", "[\"http\"]")
                )
                const wantHttp = list.indexOf("http") !== -1
                const wantNetcat = list.indexOf("netcat") !== -1
                if (httpCheckBox.checked !== wantHttp) {
                    httpCheckBox.checked = wantHttp
                }
                if (netcatCheckBox.checked !== wantNetcat) {
                    netcatCheckBox.checked = wantNetcat
                }
            }

            const sharedRaw = sharedSettings.value("servers", "")
            if (sharedRaw !== undefined && String(sharedRaw) !== "") {
                const sharedNorm = root.normalizeServersJson(sharedRaw)
                const currentNorm = root.normalizeServersJson(root.cfg_savedServers)
                if (sharedNorm !== currentNorm || sharedNorm !== root.modelToJson()) {
                    root.setServersJson(sharedNorm, false)
                }
            }

            root.applySharedStatuses()
        }
    }

    function normalizeServersJson(raw) {
        try {
            const parsed = JSON.parse(raw || "[]")

            if (!Array.isArray(parsed))
                return "[]"

            const list = []
            for (const item of parsed) {
                const address = String(item.address || "").trim()
                if (!address)
                    continue
                list.push({
                    address: address,
                    port: Number(item.port || 0)
                })
            }

            return JSON.stringify(list)
        } catch (e) {
            console.error("Failed to parse servers JSON:", e)
            return "[]"
        }
    }

    function normalizeMethodsList(raw) {
        const valid = ["http", "netcat"]
        let parsed = raw

        if (typeof raw === "string") {
            const trimmed = raw.trim()
            if (!trimmed)
                return ["http"]
            try {
                parsed = JSON.parse(trimmed)
            } catch (e) {
                parsed = ["http"]
            }
        }

        if (!Array.isArray(parsed))
            return ["http"]

        const ordered = []
        for (const m of valid) {
            if (parsed.indexOf(m) !== -1 && ordered.indexOf(m) === -1)
                ordered.push(m)
        }

        return ordered
    }

    function saveCheckMethods() {
        const selected = []
        if (httpCheckBox.checked)
            selected.push("http")
        if (netcatCheckBox.checked)
            selected.push("netcat")

        const serialized = JSON.stringify(selected)
        sharedSettings.setValue("checkMethods", serialized)
        sharedSettings.checkMethods = serialized
        sharedSettings.sync()
    }

    function loadCheckMethods() {
        sharedSettings.sync()
        const list = normalizeMethodsList(
            sharedSettings.value("checkMethods", "[\"http\"]")
        )

        httpCheckBox.checked = list.indexOf("http") !== -1
        netcatCheckBox.checked = list.indexOf("netcat") !== -1
    }

    function parseResultsMap(raw) {
        try {
            const parsed = JSON.parse(raw || "{}")

            return parsed &&
                typeof parsed === "object" &&
                !Array.isArray(parsed)
                    ? parsed : {}
        } catch (e) {
            console.error("Failed to parse status results:", e)
            return {}
        }
    }

    function serverKey(address, port) {
        return String(address || "").trim() + ":" + Number(port || 0)
    }

    function modelToJson() {
        const list = []

        for (let i = 0; i < serverModel.count; i++) {
            const item = serverModel.get(i)

            list.push({
                address: String(item.address || ""),
                port: Number(item.port || 0)
            })
        }

        return JSON.stringify(list)
    }

    function getStatusColor(status) {
        if (status === "Online" || status === "Redirect")
            return Kirigami.Theme.positiveTextColor

        if (status === "Offline" || status === "Server error")
            return Kirigami.Theme.negativeTextColor

        return Kirigami.Theme.textColor
    }

    function formatTimestamp(timestamp) {
        const ts = Number(timestamp || 0)
        if (ts <= 0)
            return qsTr("Never")

        return new Date(ts).toLocaleString(
            Qt.locale(), "yyyy-MM-dd HH:mm:ss"
        )
    }

    function applySharedStatuses() {
        statusSettings.sync()

        const map = parseResultsMap(
            statusSettings.value("results", "{}")
        )

        for (let i = 0; i < serverModel.count; i++) {
            const server = serverModel.get(i)
            const res = map[serverKey(server.address, server.port)]

            if (!res)
                continue

            serverModel.setProperty(i, "status", String(res.status || "Unknown"))
            serverModel.setProperty(i, "statusCode", Number(res.statusCode || 0))
            serverModel.setProperty(i, "lastRequest", String(Number(res.lastRequest || 0)))
            serverModel.setProperty(i, "lastStatusUpdate", String(Number(res.lastStatusUpdate || 0)))
        }
    }

    function setServersJson(rawJson, writeShared) {
        const normalized = normalizeServersJson(rawJson)

        root.cfg_savedServers = normalized

        statusSettings.sync()

        const savedResults = parseResultsMap(
            statusSettings.value("results", "{}")
        )

        serverModel.clear()

        const list = JSON.parse(normalized)

        for (const item of list) {
            const address = String(item.address || "")
            const port = Number(item.port || 0)

            const res = savedResults[serverKey(address, port)] || {}

            serverModel.append({
                address: address,
                port: port,
                status: String(res.status || "Unknown"),
                statusCode: Number(res.statusCode || 0),
                lastRequest: String(Number(res.lastRequest || 0)),
                lastStatusUpdate: String(Number(res.lastStatusUpdate || 0))
            })
        }

        if (writeShared) {
            sharedSettings.setValue("servers", normalized)
            sharedSettings.servers = normalized
            sharedSettings.sync()
        }
    }

    function addServer() {
        const address = addressField.text.trim()
        const port = Number(portField.text.trim() || 0)

        if (!address)
            return

        const list = JSON.parse(
            normalizeServersJson(root.cfg_savedServers)
        )

        list.push({
            address: address,
            port: port
        })

        setServersJson(JSON.stringify(list), true)

        addressField.clear()
        portField.clear()
    }

    function removeServer(index) {
        if (index < 0 || index >= serverModel.count)
            return

        serverModel.remove(index)

        setServersJson(modelToJson(), true)
    }

    function updateRefreshInterval(value) {
        const interval = Math.max(1, Number(value) || 10)

        sharedSettings.refreshInterval = interval
        sharedSettings.setValue("refreshInterval", interval)
        sharedSettings.sync()
    }

    Component.onCompleted: {
        sharedSettings.sync()
        statusSettings.sync()

        const sharedRaw = sharedSettings.value("servers", "")
        const sharedNorm = normalizeServersJson(sharedRaw)
        const cfgNorm = normalizeServersJson(root.cfg_savedServers)

        if (sharedRaw !== undefined && String(sharedRaw) !== "") {
            setServersJson(sharedNorm, false)
        } else {
            setServersJson(cfgNorm, true)
        }

        refreshIntervalField.value = Math.max(
            1,
            Number(sharedSettings.value("refreshInterval", 10)) || 10
        )

        loadCheckMethods()

        applySharedStatuses()
    }

    ColumnLayout {
        id: col

        anchors.left: parent.left
        anchors.right: parent.right
        height: parent.height > 0 ? parent.height : implicitHeight

        spacing: Kirigami.Units.smallSpacing

        RowLayout {
            Layout.fillWidth: true

            TextField {
                id: addressField

                Layout.fillWidth: true
                placeholderText: qsTr("Host or URL")
            }

            TextField {
                id: portField

                Layout.preferredWidth: 80
                placeholderText: qsTr("Port")
                inputMethodHints: Qt.ImhDigitsOnly
            }

            Button {
                text: qsTr("Add")
                icon.name: "list-add"

                onClicked: root.addServer()
            }
        }

        RowLayout {
            Layout.fillWidth: true

            Label {
                text: qsTr("Refresh interval")
                Layout.fillWidth: true
            }

            SpinBox {
                id: refreshIntervalField

                from: 1
                to: 3600
                editable: true
                value: 10

                onValueModified: {
                    root.updateRefreshInterval(value)
                }
            }

            Label {
                text: qsTr("seconds")
                color: Kirigami.Theme.disabledTextColor
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.largeSpacing

            Label {
                text: qsTr("Check methods")
                Layout.fillWidth: true
            }

            CheckBox {
                id: httpCheckBox

                text: qsTr("HTTP")
                checked: true

                onToggled: root.saveCheckMethods()
            }

            CheckBox {
                id: netcatCheckBox

                text: qsTr("Netcat")
                checked: false

                onToggled: root.saveCheckMethods()
            }
        }

        RowLayout {
            Layout.fillWidth: true

            Label {
                text: qsTr("Configured servers")
                font.bold: true
                Layout.fillWidth: true
            }

            Button {
                text: qsTr("Refresh")
                icon.name: "view-refresh"

                onClicked: {
                    sharedSettings.sync()

                    const raw = sharedSettings.value(
                        "servers",
                        root.cfg_savedServers
                    )

                    root.setServersJson(raw, false)
                    root.applySharedStatuses()
                }
            }
        }

        ScrollView {
            id: serverScrollView

            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 140
            clip: true

            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

            ListView {
                id: serverListView

                model: serverModel
                clip: true
                spacing: Kirigami.Units.smallSpacing

                delegate: ColumnLayout {
                    id: serverDelegate

                    required property int index
                    required property string address
                    required property int port
                    required property string status
                    required property int statusCode
                    required property string lastRequest
                    required property string lastStatusUpdate

                    readonly property double lastRequestMs: Number(serverDelegate.lastRequest || 0)
                    readonly property double lastStatusUpdateMs: Number(serverDelegate.lastStatusUpdate || 0)

                    width: serverListView.width - (
                        serverScrollView.ScrollBar.vertical.visible
                            ? serverScrollView.ScrollBar.vertical.width
                            : 0
                    )
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true

                        Label {
                            text: serverDelegate.port > 0
                                ? serverDelegate.address + ":" + serverDelegate.port
                                : serverDelegate.address

                            font.bold: true
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                        }

                        Label {
                            text: serverDelegate.status +
                                (serverDelegate.statusCode > 0
                                    ? " (" + serverDelegate.statusCode + ")"
                                    : "")

                            color: root.getStatusColor(serverDelegate.status)
                        }

                        Button {
                            icon.name: "view-refresh"
                            display: AbstractButton.IconOnly

                            onClicked: root.applySharedStatuses()
                        }

                        Button {
                            icon.name: "list-remove"
                            display: AbstractButton.IconOnly

                            onClicked: root.removeServer(serverDelegate.index)
                        }
                    }

                    Label {
                        text: qsTr("Last request: ") +
                            root.formatTimestamp(serverDelegate.lastRequestMs)

                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        color: Kirigami.Theme.disabledTextColor
                    }

                    Label {
                        text: qsTr("Last status update: ") +
                            root.formatTimestamp(serverDelegate.lastStatusUpdateMs)

                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        color: Kirigami.Theme.disabledTextColor
                    }
                }
            }
        }
    }
}