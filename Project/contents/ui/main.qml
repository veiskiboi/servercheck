pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtCore
import org.kde.plasma.plasmoid
import org.kde.kirigami as Kirigami

PlasmoidItem {
    id: root

    property string currentServersJson: "[]"
    property bool isOffline: false
    property int refreshIntervalSeconds: 10
    property double nextRefreshAt: 0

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
        interval: 1000
        repeat: true
        running: true

        onTriggered: root.pollSharedSettings()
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
            return parsed && typeof parsed === "object" && !Array.isArray(parsed)
                ? parsed : {}
        } catch (e) {
            console.error("Failed to parse status results:", e)
            return {}
        }
    }

    function serverKey(address, port) {
        return String(address || "").trim() + ":" + Number(port || 0)
    }

    function buildRequestUrl(address, port) {
        let input = String(address || "").trim()

        if (!input)
            return ""

        if (!/^https?:\/\//i.test(input))
            input = "http://" + input

        const match = input.match(/^(https?):\/\/([^/?#]+)(.*)$/i)

        if (!match)
            return ""

        const scheme = match[1].toLowerCase()
        let authority = match[2]
        const path = match[3] || "/"

        const hasExplicitPort = authority.startsWith("[")
            ? /\]:\d+$/.test(authority)
            : /:\d+$/.test(authority)

        const numericPort = Number(port || 0)

        if (numericPort > 0 && !hasExplicitPort)
            authority += ":" + numericPort

        return scheme + "://" + authority + path
    }

    function getStatusCategory(statusCode) {
        const code = Number(statusCode || 0)

        if (code >= 200 && code < 300)
            return "Online"

        if (code >= 300 && code < 400)
            return "Redirect"

        if (code >= 400 && code < 500)
            return "Client error"

        if (code >= 500 && code < 600)
            return "Server error"

        return "Offline"
    }

    function getStatusColor(status) {
        if (status === "Online" || status === "Redirect")
            return Kirigami.Theme.positiveTextColor

        if (status === "Offline" || status === "Server error")
            return Kirigami.Theme.negativeTextColor

        return Kirigami.Theme.textColor
    }

    function updateOfflineStatus() {
        let offline = false

        for (let i = 0; i < serverModel.count; i++) {
            const status = serverModel.get(i).status

            if (status === "Offline" || status === "Server error") {
                offline = true
                break
            }
        }

        root.isOffline = offline
    }

    function publishServerStatuses() {
        const results = {}

        for (let i = 0; i < serverModel.count; i++) {
            const server = serverModel.get(i)

            results[serverKey(server.address, server.port)] = {
                status: server.status,
                statusCode: server.statusCode,
                lastRequest: server.lastRequest,
                lastStatusUpdate: server.lastStatusUpdate
            }
        }

        const json = JSON.stringify(results)

        statusSettings.setValue("results", json)
        statusSettings.results = json
        statusSettings.sync()
    }

    function updateServerResult(address, port, result) {
        const targetPort = Number(port || 0)

        for (let i = 0; i < serverModel.count; i++) {
            const server = serverModel.get(i)

            if (server.address === address &&
                Number(server.port) === targetPort) {

                serverModel.setProperty(i, "status", result.status)
                serverModel.setProperty(i, "statusCode", Number(result.statusCode || 0))
                serverModel.setProperty(i, "lastRequest", Number(result.lastRequest || 0))
                serverModel.setProperty(i, "lastStatusUpdate", Number(result.lastStatusUpdate || 0))

                break
            }
        }

        updateOfflineStatus()
        publishServerStatuses()
    }

    function checkServer(address, port, onFinished) {
        const targetPort = Number(port || 0)
        const url = buildRequestUrl(address, targetPort)

        if (!url) {
            if (onFinished)
                onFinished()

            return
        }

        let previous = {}

        for (let i = 0; i < serverModel.count; i++) {
            const server = serverModel.get(i)

            if (server.address === address &&
                Number(server.port) === targetPort) {

                previous = {
                    status: server.status,
                    statusCode: server.statusCode,
                    lastRequest: server.lastRequest,
                    lastStatusUpdate: server.lastStatusUpdate
                }

                break
            }
        }

        const result = {
            status: previous.status || "Unknown",
            statusCode: Number(previous.statusCode || 0),
            lastRequest: Date.now(),
            lastStatusUpdate: Number(previous.lastStatusUpdate || 0)
        }

        updateServerResult(address, targetPort, result)

        const request = new XMLHttpRequest()
        let finished = false

        request.timeout = 5000

        function finish() {
            if (finished)
                return

            finished = true

            const code = Number(request.status || 0)

            result.statusCode = code
            result.status = getStatusCategory(code)
            result.lastStatusUpdate = Date.now()

            updateServerResult(address, targetPort, result)

            if (onFinished)
                onFinished()
        }

        request.onreadystatechange = function() {
            if (request.readyState === XMLHttpRequest.DONE)
                finish()
        }

        request.onerror = finish
        request.ontimeout = finish
        request.onabort = finish

        try {
            request.open("GET", url, true)
            request.send()
        } catch (error) {
            console.error("Request failed:", error)
            finish()
        }
    }

    function checkServers() {
        for (let i = 0; i < serverModel.count; i++) {
            const item = serverModel.get(i)
            checkServer(item.address, item.port)
        }
    }

    function applyServersJson(rawJson, updateConfig) {
        const normalized = normalizeServersJson(rawJson)

        if (normalized === root.currentServersJson &&
            normalized === modelToJson()) {
            return
        }

        root.currentServersJson = normalized

        statusSettings.sync()

        const savedResults = parseResultsMap(
            statusSettings.value("results", "{}")
        )

        serverModel.clear()

        const list = JSON.parse(normalized)

        for (const item of list) {
            const address = String(item.address || "")
            const port = Number(item.port || 0)
            const result = savedResults[serverKey(address, port)] || {}

            serverModel.append({
                address: address,
                port: port,
                status: result.status || "Unknown",
                statusCode: Number(result.statusCode || 0),
                lastRequest: Number(result.lastRequest || 0),
                lastStatusUpdate: Number(result.lastStatusUpdate || 0)
            })
        }

        updateOfflineStatus()

        if (updateConfig &&
            Plasmoid.configuration.savedServers !== normalized) {
            Plasmoid.configuration.savedServers = normalized
        }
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

    function pollSharedSettings() {
        sharedSettings.sync()

        const interval = Math.max(
            1,
            Number(sharedSettings.value("refreshInterval", 10)) || 10
        )

        root.refreshIntervalSeconds = interval

        const sharedRaw = sharedSettings.value("servers", "")
        const cfgRaw = Plasmoid.configuration.savedServers

        const raw = sharedRaw !== undefined && String(sharedRaw) !== ""
            ? sharedRaw
            : cfgRaw

        const normalized = normalizeServersJson(raw)

        if (normalized !== root.currentServersJson) {
            applyServersJson(normalized, false)
        }

        if (Date.now() >= root.nextRefreshAt) {
            root.nextRefreshAt = Date.now() + interval * 1000
            checkServers()
        }
    }

    function removeServerAt(index) {
        if (index < 0 || index >= serverModel.count)
            return

        serverModel.remove(index)

        const json = modelToJson()

        sharedSettings.setValue("servers", json)
        sharedSettings.servers = json
        sharedSettings.sync()

        root.applyServersJson(json, true)
        publishServerStatuses()
    }

    Connections {
        target: Plasmoid.configuration

        function onSavedServersChanged() {
            const cfgJson = root.normalizeServersJson(
                Plasmoid.configuration.savedServers
            )

            root.applyServersJson(cfgJson, false)

            sharedSettings.setValue("servers", cfgJson)
            sharedSettings.servers = cfgJson
            sharedSettings.sync()
        }
    }

    Component.onCompleted: {
        root.nextRefreshAt = 0
        root.pollSharedSettings()
    }

    compactRepresentation: Item {
        Layout.minimumWidth: Kirigami.Units.iconSizes.small
        Layout.minimumHeight: Kirigami.Units.iconSizes.small
        Layout.preferredWidth: Kirigami.Units.iconSizes.medium
        Layout.preferredHeight: Kirigami.Units.iconSizes.medium

        Kirigami.Icon {
            anchors.fill: parent
            source: "network-server"
        }

        Kirigami.Icon {
            visible: root.isOffline
            anchors.centerIn: parent
            width: Kirigami.Units.iconSizes.small
            height: Kirigami.Units.iconSizes.small
            source: "dialog-error"
        }

        MouseArea {
            anchors.fill: parent
            onClicked: root.expanded = !root.expanded
        }
    }

    fullRepresentation: Item {
        Layout.minimumWidth: 340
        Layout.minimumHeight: 240

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.smallSpacing

            RowLayout {
                Layout.fillWidth: true

                Label {
                    text: qsTr("Servers")
                    font.bold: true
                    Layout.fillWidth: true
                }

                Button {
                    text: qsTr("Refresh")
                    icon.name: "view-refresh"

                    onClicked: {
                        root.nextRefreshAt = Date.now() +
                            root.refreshIntervalSeconds * 1000

                        root.checkServers()
                    }
                }

                Button {
                    text: qsTr("Configure")
                    icon.name: "configure"

                    onClicked: Plasmoid.internalAction("configure").trigger()
                }
            }

            ListView {
                Layout.fillWidth: true
                Layout.fillHeight: true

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
                    required property double lastRequest
                    required property double lastStatusUpdate

                    width: ListView.view.width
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

                            onClicked: root.checkServer(
                                serverDelegate.address,
                                serverDelegate.port
                            )
                        }

                        Button {
                            icon.name: "list-remove"
                            display: AbstractButton.IconOnly

                            onClicked: root.removeServerAt(serverDelegate.index)
                        }
                    }

                    Label {
                        text: qsTr("Last request: ") +
                            (serverDelegate.lastRequest > 0
                                ? new Date(serverDelegate.lastRequest).toLocaleString(
                                    Qt.locale(), "yyyy-MM-dd HH:mm:ss")
                                : qsTr("Never"))

                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        color: Kirigami.Theme.disabledTextColor
                    }

                    Label {
                        text: qsTr("Last status update: ") +
                            (serverDelegate.lastStatusUpdate > 0
                                ? new Date(serverDelegate.lastStatusUpdate).toLocaleString(
                                    Qt.locale(), "yyyy-MM-dd HH:mm:ss")
                                : qsTr("Never"))

                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        color: Kirigami.Theme.disabledTextColor
                    }
                }
            }
        }
    }
}