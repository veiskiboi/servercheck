
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtCore
import org.kde.kirigami as Kirigami

Item {
    id: root

    implicitWidth: 420
    implicitHeight: col.implicitHeight

    property string cfg_savedServers: "[]"

    Settings {
        id: sharedSettings
        category: "io.github.veiskiboi.servercheck.minimal"

        property string servers: ""
        property int refreshInterval: 10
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
            root.applySharedStatuses()
        }
    }

    function normalizeServersJson(raw) {
        try {
            const parsed = JSON.parse(raw || "[]")
            return Array.isArray(parsed) ? JSON.stringify(parsed) : "[]"
        } catch (e) {
            console.error("Failed to parse servers JSON:", e)
            return "[]"
        }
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
        if (timestamp <= 0)
            return qsTr("Never")

        return new Date(timestamp).toLocaleString(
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

            serverModel.setProperty(i, "status", res.status || "Unknown")
            serverModel.setProperty(i, "statusCode", Number(res.statusCode || 0))
            serverModel.setProperty(i, "lastRequest", Number(res.lastRequest || 0))
            serverModel.setProperty(i, "lastStatusUpdate", Number(res.lastStatusUpdate || 0))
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
                status: res.status || "Unknown",
                statusCode: Number(res.statusCode || 0),
                lastRequest: Number(res.lastRequest || 0),
                lastStatusUpdate: Number(res.lastStatusUpdate || 0)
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

        applySharedStatuses()
    }

    ColumnLayout {
        id: col

        anchors.left: parent.left
        anchors.right: parent.right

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

        Repeater {
            model: serverModel

            delegate: ColumnLayout {
                id: serverDelegate

                required property int index
                required property string address
                required property int port
                required property string status
                required property int statusCode
                required property double lastRequest
                required property double lastStatusUpdate

                Layout.fillWidth: true
                spacing: 2

                RowLayout {
                    Layout.fillWidth: true

                    Label {
                        text: serverDelegate.port > 0
                            ? serverDelegate.address + ":" + serverDelegate.port
                            : serverDelegate.address

                        font.bold: true
                        Layout.fillWidth: true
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
                        root.formatTimestamp(serverDelegate.lastRequest)

                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    color: Kirigami.Theme.disabledTextColor
                }

                Label {
                    text: qsTr("Last status update: ") +
                        root.formatTimestamp(serverDelegate.lastStatusUpdate)

                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    color: Kirigami.Theme.disabledTextColor
                }
            }
        }
    }
}
