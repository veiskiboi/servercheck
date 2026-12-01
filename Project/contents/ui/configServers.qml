pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtCore
import org.kde.kirigami as Kirigami
import "serverUtils.js" as Utils

Item {
    id: root

    implicitWidth: 420
    implicitHeight: Math.min(540, col.implicitHeight)

    property string cfg_savedServers: "[]"
    property bool settingsReady: false

    Settings {
        id: sharedSettings
        category: "io.github.veiskiboi.servercheck.minimal"

        property string servers: "[]"
        property int refreshInterval: Utils.DEFAULT_REFRESH_INTERVAL
        property string checkMethods: "[\"http\"]"
    }

    Settings {
        id: statusSettings
        category: "io.github.veiskiboi.servercheck.status"
    }

    ListModel {
        id: serverModel
    }

    function currentSelectedMethods() {
        const selected = []

        if (httpCheckBox.checked)
            selected.push("http")

        if (netcatCheckBox.checked)
            selected.push("netcat")

        return selected
    }

    function saveCheckMethods() {
        if (!root.settingsReady)
            return

        const serialized = JSON.stringify(
            root.currentSelectedMethods()
        )

        sharedSettings.checkMethods = serialized
        sharedSettings.setValue("checkMethods", serialized)
        sharedSettings.sync()
    }

    function loadCheckMethods() {
        const raw = sharedSettings.value(
            "checkMethods",
            "[\"http\"]"
        )

        const methods = Utils.normalizeMethodsList(raw)

        httpCheckBox.checked = methods.indexOf("http") !== -1
        netcatCheckBox.checked = methods.indexOf("netcat") !== -1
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

    function setServersJson(rawJson, writeShared) {
        const normalized = Utils.normalizeServersJson(
            rawJson || "[]"
        )

        root.cfg_savedServers = normalized

        statusSettings.sync()

        const savedResults = Utils.parseResultsMap(
            statusSettings.value("results", "{}")
        )

        serverModel.clear()

        const list = JSON.parse(normalized)

        for (const item of list) {
            const address = String(item.address || "")
            const port = Number(item.port || 0)

            const res = savedResults[
                Utils.serverKey(address, port)
            ] || {}

            serverModel.append({
                address: address,
                port: port,
                status: String(res.status || "Unknown"),
                statusCode: Number(res.statusCode || 0),
                lastRequest: String(Number(res.lastRequest || 0)),
                lastStatusUpdate: String(
                    Number(res.lastStatusUpdate || 0)
                )
            })
        }

        if (writeShared) {
            sharedSettings.servers = normalized
            sharedSettings.setValue("servers", normalized)
            sharedSettings.sync()

            console.log("Server list saved:", normalized)
        }
    }

    function addServer() {
        const address = addressField.text.trim()
        const port = parseInt(portField.text.trim(), 10) || 0

        if (!address)
            return

        const list = JSON.parse(root.modelToJson())

        for (const server of list) {
            if (server.address === address &&
                server.port === port) {
                console.log("Server already exists:", address, port)
                return
            }
        }

        list.push({
            address: address,
            port: port
        })

        root.setServersJson(JSON.stringify(list), true)

        addressField.clear()
        portField.clear()
    }

    function removeServer(index) {
        if (index < 0 || index >= serverModel.count)
            return

        serverModel.remove(index)

        root.setServersJson(root.modelToJson(), true)
    }

    function updateRefreshInterval(value) {
        if (!root.settingsReady)
            return

        const interval = Utils.normalizeRefreshInterval(value)

        sharedSettings.refreshInterval = interval
        sharedSettings.setValue("refreshInterval", interval)
        sharedSettings.sync()

        console.log("Refresh interval saved:", interval)
    }

    function loadRefreshInterval() {
        sharedSettings.sync()

        return Utils.normalizeRefreshInterval(
            sharedSettings.value(
                "refreshInterval",
                Utils.DEFAULT_REFRESH_INTERVAL
            )
        )
    }

    //Status colors
    function getStatusColor(status) {
        if (status === "Online" || status === "Redirect")
            return Kirigami.Theme.positiveTextColor

        if (status === "Offline" ||
            status === "Server error" ||
            status === "Client error")
            return Kirigami.Theme.negativeTextColor

        return Kirigami.Theme.textColor
    }

    //Time formatting
    function formatTimestamp(timestamp) {
        const ts = Number(timestamp || 0)

        if (ts <= 0)
            return qsTr("Never")

        return new Date(ts).toLocaleString(
            Qt.locale(),
            "yyyy-MM-dd HH:mm:ss"
        )
    }

    function applySharedStatuses() {
        statusSettings.sync()

        const map = Utils.parseResultsMap(
            statusSettings.value("results", "{}")
        )

        for (let i = 0; i < serverModel.count; i++) {
            const server = serverModel.get(i)

            const key = Utils.serverKey(
                server.address,
                server.port
            )

            const res = map[key]

            serverModel.setProperty(
                i,
                "status",
                res ? String(res.status || "Unknown") : "Unknown"
            )

            serverModel.setProperty(
                i,
                "statusCode",
                res ? Number(res.statusCode || 0) : 0
            )

            serverModel.setProperty(
                i,
                "lastRequest",
                res ? String(Number(res.lastRequest || 0)) : "0"
            )

            serverModel.setProperty(
                i,
                "lastStatusUpdate",
                res ? String(Number(res.lastStatusUpdate || 0)) : "0"
            )
        }
    }

    //Status clock
    Timer {
        interval: 1500
        repeat: true
        running: root.settingsReady

        onTriggered: root.applySharedStatuses()
    }


    Component.onCompleted: {
        sharedSettings.sync()
        statusSettings.sync()

        const sharedRaw = sharedSettings.value(
            "servers",
            "[]"
        )

        root.setServersJson(sharedRaw, false)

        refreshIntervalField.value = root.loadRefreshInterval()

        root.loadCheckMethods()

        root.settingsReady = true

        root.applySharedStatuses()
    }

    //Layout of configuration page
    ColumnLayout {
        id: col

        anchors.left: parent.left
        anchors.right: parent.right

        height: parent.height > 0
            ? parent.height
            : implicitHeight

        spacing: Kirigami.Units.smallSpacing

        //Add server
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

        //Display refresh interval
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
                value: Utils.DEFAULT_REFRESH_INTERVAL

                onValueModified: {
                    root.updateRefreshInterval(value)
                }
            }

            Label {
                text: qsTr("seconds")
                color: Kirigami.Theme.disabledTextColor
            }
        }

        //Display check methods
        RowLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.largeSpacing

            Label {
                text: qsTr("Check methods")
                Layout.fillWidth: true
            }

            Label {
                visible: !httpCheckBox.checked && !netcatCheckBox.checked
                text: qsTr("No methods selected, scan paused")
                color: Kirigami.Theme.negativeTextColor
                font.pointSize: Kirigami.Theme.smallFont.pointSize
            }

            CheckBox {
                id: httpCheckBox

                text: qsTr("HTTP")
                checked: true

                onClicked: root.saveCheckMethods()
            }

            CheckBox {
                id: netcatCheckBox

                text: qsTr("Netcat")
                checked: false

                onClicked: root.saveCheckMethods()
            }
        }

        //Display servers layout
        RowLayout {
            Layout.fillWidth: true

            Label {
                text: qsTr("Configured servers")
                font.bold: true
                Layout.fillWidth: true
            }

            Button {
                text: qsTr("Refresh statuses")
                icon.name: "view-refresh"

                onClicked: root.applySharedStatuses()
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

                    readonly property double lastRequestMs:
                        Number(serverDelegate.lastRequest || 0)

                    readonly property double lastStatusUpdateMs:
                        Number(serverDelegate.lastStatusUpdate || 0)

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
                                ? serverDelegate.address + ":" +
                                  serverDelegate.port
                                : serverDelegate.address

                            font.bold: true
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                        }

                        Label {
                            text: serverDelegate.status +
                                (serverDelegate.statusCode > 0
                                    ? " (" +
                                      serverDelegate.statusCode + ")"
                                    : "")

                            color: root.getStatusColor(
                                serverDelegate.status
                            )
                        }

                        Button {
                            icon.name: "view-refresh"
                            display: AbstractButton.IconOnly

                            onClicked: root.applySharedStatuses()
                        }

                        Button {
                            icon.name: "list-remove"
                            display: AbstractButton.IconOnly

                            onClicked: root.removeServer(
                                serverDelegate.index
                            )
                        }
                    }

                    Label {
                        text: qsTr("Last request: ") +
                            root.formatTimestamp(
                                serverDelegate.lastRequestMs
                            )

                        font.pointSize:
                            Kirigami.Theme.smallFont.pointSize

                        color: Kirigami.Theme.disabledTextColor
                    }

                    Label {
                        text: qsTr("Last status update: ") +
                            root.formatTimestamp(
                                serverDelegate.lastStatusUpdateMs
                            )

                        font.pointSize:
                            Kirigami.Theme.smallFont.pointSize

                        color: Kirigami.Theme.disabledTextColor
                    }
                }
            }
        }
    }
}
