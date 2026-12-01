pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtCore
import org.kde.plasma.plasmoid
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasma5support as Plasma5Support

PlasmoidItem {
    id: root

    property string currentServersJson: "[]"
    property string currentCheckMethodsJson: "[\"http\"]"
    property bool isOffline: false
    property int refreshIntervalSeconds: 10
    property double nextRefreshAt: 0
    property var pendingNetcatCallbacks: ({})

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

    Plasma5Support.DataSource {
        id: executableSource
        engine: "executable"
        connectedSources: []

        onNewData: function(sourceName, data) {
            const exitCode = Number(data["exit code"] !== undefined ? data["exit code"] : -1)
            disconnectSource(sourceName)

            const callbacks = root.pendingNetcatCallbacks[sourceName] || []
            delete root.pendingNetcatCallbacks[sourceName]

            for (const cb of callbacks) {
                cb(exitCode === 0)
            }
        }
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

    function extractHostname(address) {
        let host = String(address || "").trim()
        host = host.replace(/^https?:\/\//i, "")
        host = host.split("/")[0].split("?")[0].split("#")[0]
        if (host.startsWith("[")) {
            const endBracket = host.indexOf("]")
            return endBracket !== -1 ? host.slice(1, endBracket) : host
        }
        return host.split(":")[0]
    }

    function resolvePort(address, port) {
        const explicit = Number(port || 0)
        if (explicit > 0)
            return explicit
        if (/^https:\/\//i.test(String(address || "").trim()))
            return 443
        return 80
    }

    function buildNetcatCommand(address, port) {
        const host = extractHostname(address)
        const targetPort = resolvePort(address, port)
        if (!host || targetPort <= 0)
            return ""
        const safeHost = host.replace(/[^a-zA-Z0-9._:-]/g, "")
        return "nc -zv -w 2 " + safeHost + " " + targetPort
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
        statusSettings.sync()
        const existing = parseResultsMap(statusSettings.value("results", "{}"))
        const results = {}

        for (let i = 0; i < serverModel.count; i++) {
            const server = serverModel.get(i)
            const key = serverKey(server.address, server.port)
            const prev = existing[key] || {}

            const localReq = Number(server.lastRequest || 0)
            const localUpd = Number(server.lastStatusUpdate || 0)
            const prevReq = Number(prev.lastRequest || 0)
            const prevUpd = Number(prev.lastStatusUpdate || 0)

            if (localUpd >= prevUpd && localReq >= prevReq) {
                results[key] = {
                    status: server.status,
                    statusCode: Number(server.statusCode || 0),
                    lastRequest: localReq,
                    lastStatusUpdate: localUpd
                }
            } else {
                results[key] = {
                    status: String(prev.status || server.status || "Unknown"),
                    statusCode: Number(prev.statusCode !== undefined ? prev.statusCode : (server.statusCode || 0)),
                    lastRequest: Math.max(localReq, prevReq),
                    lastStatusUpdate: Math.max(localUpd, prevUpd)
                }
            }
        }

        const json = JSON.stringify(results)

        statusSettings.setValue("results", json)
        statusSettings.results = json
        statusSettings.sync()
    }

    function syncStatusesFromShared() {
        statusSettings.sync()
        const savedResults = parseResultsMap(statusSettings.value("results", "{}"))
        let changed = false

        for (let i = 0; i < serverModel.count; i++) {
            const server = serverModel.get(i)
            const entry = savedResults[serverKey(server.address, server.port)]
            if (!entry)
                continue

            const remoteReq = Number(entry.lastRequest || 0)
            const remoteUpd = Number(entry.lastStatusUpdate || 0)
            const localReq = Number(server.lastRequest || 0)
            const localUpd = Number(server.lastStatusUpdate || 0)

            if (remoteUpd > localUpd || remoteReq > localReq) {
                serverModel.setProperty(i, "status", String(entry.status || server.status || "Unknown"))
                serverModel.setProperty(i, "statusCode", Number(entry.statusCode || 0))
                serverModel.setProperty(i, "lastRequest", String(Math.max(localReq, remoteReq)))
                serverModel.setProperty(i, "lastStatusUpdate", String(Math.max(localUpd, remoteUpd)))
                changed = true
            }
        }

        if (changed) {
            updateOfflineStatus()
        }
    }

    function updateServerResult(address, port, result, persist) {
        const targetPort = Number(port || 0)

        for (let i = 0; i < serverModel.count; i++) {
            const server = serverModel.get(i)

            if (server.address === address &&
                Number(server.port) === targetPort) {

                serverModel.setProperty(i, "status", String(result.status || "Unknown"))
                serverModel.setProperty(i, "statusCode", Number(result.statusCode || 0))
                serverModel.setProperty(i, "lastRequest", String(Number(result.lastRequest || 0)))
                serverModel.setProperty(i, "lastStatusUpdate", String(Number(result.lastStatusUpdate || 0)))

                break
            }
        }

        updateOfflineStatus()

        if (persist) {
            publishServerStatuses()
        }
    }

    function runNetcatCheck(address, port, callback) {
        const cmd = buildNetcatCommand(address, port)
        if (!cmd) {
            callback(false)
            return
        }

        if (!root.pendingNetcatCallbacks[cmd]) {
            root.pendingNetcatCallbacks[cmd] = []
        }
        root.pendingNetcatCallbacks[cmd].push(callback)

        if (executableSource.connectedSources.indexOf(cmd) === -1) {
            executableSource.connectSource(cmd)
        }
    }

    function checkServerNetcatOnly(address, port, onFinished) {
        const targetPort = Number(port || 0)

        let previous = {}

        for (let i = 0; i < serverModel.count; i++) {
            const server = serverModel.get(i)

            if (server.address === address &&
                Number(server.port) === targetPort) {

                previous = {
                    status: server.status,
                    statusCode: server.statusCode,
                    lastRequest: Number(server.lastRequest || 0),
                    lastStatusUpdate: Number(server.lastStatusUpdate || 0)
                }

                break
            }
        }

        const result = {
            status: previous.status || "Unknown",
            statusCode: 0,
            lastRequest: Date.now(),
            lastStatusUpdate: Number(previous.lastStatusUpdate || 0)
        }

        updateServerResult(address, targetPort, result, false)

        runNetcatCheck(address, targetPort, function(ok) {
            result.statusCode = 0
            result.status = ok ? "Online" : "Offline"
            result.lastStatusUpdate = Date.now()
            updateServerResult(address, targetPort, result, true)

            if (onFinished)
                onFinished()
        })
    }

    function checkServer(address, port, onFinished) {
        const targetPort = Number(port || 0)
        const methods = normalizeMethodsList(root.currentCheckMethodsJson)
        const useHttp = methods.indexOf("http") !== -1
        const useNetcat = methods.indexOf("netcat") !== -1

        let previous = {}

        for (let i = 0; i < serverModel.count; i++) {
            const server = serverModel.get(i)

            if (server.address === address &&
                Number(server.port) === targetPort) {

                previous = {
                    status: server.status,
                    statusCode: server.statusCode,
                    lastRequest: Number(server.lastRequest || 0),
                    lastStatusUpdate: Number(server.lastStatusUpdate || 0)
                }

                break
            }
        }

        const result = {
            status: previous.status || "Unknown",
            statusCode: 0,
            lastRequest: Date.now(),
            lastStatusUpdate: Number(previous.lastStatusUpdate || 0)
        }

        updateServerResult(address, targetPort, result, false)

        function complete(statusText, code) {
            result.statusCode = Number(code || 0)
            result.status = statusText
            result.lastStatusUpdate = Date.now()
            updateServerResult(address, targetPort, result, true)

            if (onFinished)
                onFinished()
        }

        function tryNetcat() {
            if (!useNetcat) {
                complete("Offline", 0)
                return
            }

            runNetcatCheck(address, targetPort, function(ok) {
                complete(ok ? "Online" : "Offline", 0)
            })
        }

        if (useHttp) {
            const url = buildRequestUrl(address, targetPort)

            if (!url) {
                if (useNetcat) {
                    tryNetcat()
                } else {
                    complete("Offline", 0)
                }
                return
            }

            const request = new XMLHttpRequest()
            let finished = false

            request.timeout = 5000

            function finishHttp() {
                if (finished)
                    return

                finished = true

                const code = Number(request.status || 0)

                if (code === 200) {
                    complete("Online", 200)
                } else if (code !== 0) {
                    if (useNetcat) {
                        tryNetcat()
                    } else {
                        complete(getStatusCategory(code), code)
                    }
                } else if (useNetcat) {
                    tryNetcat()
                } else {
                    complete("Offline", 0)
                }
            }

            request.onreadystatechange = function() {
                if (request.readyState === XMLHttpRequest.DONE)
                    finishHttp()
            }

            request.onerror = finishHttp
            request.ontimeout = finishHttp
            request.onabort = finishHttp

            try {
                request.open("GET", url, true)
                request.send()
            } catch (error) {
                console.error("Request failed:", error)
                finishHttp()
            }
        } else {
            tryNetcat()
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
                status: String(result.status || "Unknown"),
                statusCode: Number(result.statusCode || 0),
                lastRequest: String(Number(result.lastRequest || 0)),
                lastStatusUpdate: String(Number(result.lastStatusUpdate || 0))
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

        const rawMethods = sharedSettings.value("checkMethods", "[\"http\"]")
        const normalizedMethods = JSON.stringify(normalizeMethodsList(rawMethods))
        let methodsChanged = false

        if (normalizedMethods !== root.currentCheckMethodsJson) {
            root.currentCheckMethodsJson = normalizedMethods
            methodsChanged = true
        }

        const sharedRaw = sharedSettings.value("servers", "")
        const cfgRaw = Plasmoid.configuration.savedServers

        const raw = sharedRaw !== undefined && String(sharedRaw) !== ""
            ? String(sharedRaw)
            : String(cfgRaw || "")

        const normalized = normalizeServersJson(raw)
        let serversChanged = false

        if (normalized !== root.currentServersJson) {
            applyServersJson(normalized, false)
            serversChanged = true
        } else {
            syncStatusesFromShared()
        }

        if (methodsChanged || serversChanged || Date.now() >= root.nextRefreshAt) {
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
            sharedSettings.sync()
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
        sharedSettings.sync()
        statusSettings.sync()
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
                        root.pollSharedSettings()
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
                    required property string lastRequest
                    required property string lastStatusUpdate

                    readonly property double lastRequestMs: Number(serverDelegate.lastRequest || 0)
                    readonly property double lastStatusUpdateMs: Number(serverDelegate.lastStatusUpdate || 0)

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
                            icon.name: "network-connect"
                            display: AbstractButton.IconOnly
                            ToolTip.visible: hovered
                            ToolTip.text: qsTr("Run Netcat check")

                            onClicked: root.checkServerNetcatOnly(
                                serverDelegate.address,
                                serverDelegate.port
                            )
                        }

                        Button {
                            icon.name: "view-refresh"
                            display: AbstractButton.IconOnly
                            ToolTip.visible: hovered
                            ToolTip.text: qsTr("Refresh check")

                            onClicked: root.checkServer(
                                serverDelegate.address,
                                serverDelegate.port
                            )
                        }

                        Button {
                            icon.name: "list-remove"
                            display: AbstractButton.IconOnly
                            ToolTip.visible: hovered
                            ToolTip.text: qsTr("Remove server")

                            onClicked: root.removeServerAt(serverDelegate.index)
                        }
                    }

                    Label {
                        text: qsTr("Last request: ") +
                            (serverDelegate.lastRequestMs > 0
                                ? new Date(serverDelegate.lastRequestMs).toLocaleString(
                                    Qt.locale(), "yyyy-MM-dd HH:mm:ss")
                                : qsTr("Never"))

                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        color: Kirigami.Theme.disabledTextColor
                    }

                    Label {
                        text: qsTr("Last status update: ") +
                            (serverDelegate.lastStatusUpdateMs > 0
                                ? new Date(serverDelegate.lastStatusUpdateMs).toLocaleString(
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