pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtCore
import org.kde.plasma.plasmoid
import org.kde.plasma.plasma5support as Plasma5Support
import org.kde.kirigami as Kirigami
import "serverUtils.js" as Utils
import "."

PlasmoidItem {
    id: root

    DatamodelServer {
        id: serverModel
    }

    Settings {
        id: sharedSettings
        category: "io.github.veiskiboi.servercheck.minimal"

        property string servers: "[]"
        property string checkMethods: "[\"http\"]"
    }

    Settings {
        id: statusSettings
        category: "io.github.veiskiboi.servercheck.status"
    }

    property bool settingsReady: false
    property string lastLoadedServers: ""

    property int activeRefreshInterval: Utils.DEFAULT_REFRESH_INTERVAL

    // Sequential check queue
    property var checkQueue: []
    property bool checking: false
    property bool refreshPending: false

    // Netcat callback storage
    property var pendingNetcatCallbacks: ({})

    // Used exclusively by the compact offline indicator.
    property var netcatResults: ({})
    property bool isOffline: false

    Plasma5Support.DataSource {
        id: executableSource

        engine: "executable"
        connectedSources: []

        onNewData: function(sourceName, data) {
            const exitCode = Number(data["exit code"])
            const callbacks = root.pendingNetcatCallbacks[sourceName] || []

            delete root.pendingNetcatCallbacks[sourceName]

            disconnectSource(sourceName)

            const success = exitCode === 0

            console.log(
                "Netcat finished:",
                sourceName,
                "Exit code:",
                exitCode,
                "Success:",
                success
            )

            for (const callback of callbacks)
                callback(success)
        }
    }

    function syncRefreshInterval() {
        sharedSettings.sync()

        const interval = Utils.normalizeRefreshInterval(
            sharedSettings.value(
                "refreshInterval",
                Utils.DEFAULT_REFRESH_INTERVAL
            )
        )

        if (root.activeRefreshInterval === interval)
            return false

        root.activeRefreshInterval = interval

        console.log("Refresh interval updated:", interval, "seconds")

        if (root.settingsReady)
            refreshTimer.restart()

        return true
    }

    function loadServers(forceReload) {
        sharedSettings.sync()

        const rawServers = Utils.normalizeServersJson(
            sharedSettings.value("servers", "[]")
        )

        if (!forceReload && rawServers === root.lastLoadedServers)
            return false

        let servers

        try {
            servers = JSON.parse(rawServers)
        } catch (error) {
            console.error("Could not load servers:", error)
            return false
        }

        root.lastLoadedServers = rawServers

        serverModel.clear()

        for (const server of servers) {
            serverModel.addServer(
                String(server.address || ""),
                Number(server.port || 0)
            )
        }

        root.applySharedStatuses()

        console.log("Server configuration loaded. Count:", serverModel.count)

        return true
    }

    function syncConfiguredServers() {
        return root.loadServers(false)
    }

    function getCheckMethods() {
        sharedSettings.sync()

        return Utils.normalizeMethodsList(
            sharedSettings.value("checkMethods", "[\"http\"]")
        )
    }

    // Compact offline indicator logic only.
    function updateOfflineIndicator() {
        const methods = root.getCheckMethods()

        const useHttp = methods.indexOf("http") !== -1
        const useNetcat = methods.indexOf("netcat") !== -1

        if (!useHttp && !useNetcat) {
            root.isOffline = false
            return
        }

        let offline = false

        for (let i = 0; i < serverModel.count; i++) {
            const server = serverModel.get(i)

            const key = Utils.serverKey(
                server.address,
                server.port
            )

            const statusCode = Number(server.statusCode || 0)

            // An actual HTTP response always takes priority.
            if (useHttp && statusCode > 0) {
                if (Utils.getStatusCategory(statusCode) !== "Online") {
                    offline = true
                    break
                }

                // HTTP confirms this server is online.
                continue
            }

            // No HTTP response: fall back to Netcat.
            if (useNetcat) {
                const netcatKnown =
                    root.netcatResults[key] !== undefined

                // Wait for Netcat to finish.
                if (!netcatKnown)
                    continue

                if (root.netcatResults[key] === false) {
                    offline = true
                    break
                }

                // Netcat confirms this server is reachable.
                continue
            }

            // HTTP only, but no HTTP response.
            if (useHttp && server.status !== "Unknown") {
                offline = true
                break
            }
        }

        root.isOffline = offline
    }
    function applySharedStatuses() {
        statusSettings.sync()

        const results = Utils.parseResultsMap(
            statusSettings.value("results", "{}")
        )

        for (let i = 0; i < serverModel.count; i++) {
            const server = serverModel.get(i)

            const key = Utils.serverKey(
                server.address,
                server.port
            )

            const result = results[key]

            if (!result)
                continue

            serverModel.setProperty(
                i,
                "status",
                String(result.status || "Unknown")
            )

            serverModel.setProperty(
                i,
                "statusCode",
                Number(result.statusCode || 0)
            )

            serverModel.setProperty(
                i,
                "lastRequest",
                Number(result.lastRequest || 0)
            )

            serverModel.setProperty(
                i,
                "lastStatusUpdate",
                Number(result.lastStatusUpdate || 0)
            )
        }

        root.updateOfflineIndicator()
    }

    function updateModelStatus(address, port, result) {
        const targetKey = Utils.serverKey(address, port)

        for (let i = 0; i < serverModel.count; i++) {
            const server = serverModel.get(i)

            const key = Utils.serverKey(
                server.address,
                server.port
            )

            if (key !== targetKey)
                continue

            serverModel.setProperty(i, "status", result.status)
            serverModel.setProperty(i, "statusCode", result.statusCode)
            serverModel.setProperty(i, "lastRequest", result.lastRequest)
            serverModel.setProperty(
                i,
                "lastStatusUpdate",
                result.lastStatusUpdate
            )

            root.updateOfflineIndicator()

            return
        }
    }

    function saveServerResult(
        address,
        port,
        status,
        statusCode,
        started
    ) {
        statusSettings.sync()

        const results = Utils.parseResultsMap(
            statusSettings.value("results", "{}")
        )

        const result = {
            status: status,
            statusCode: statusCode,
            lastRequest: started,
            lastStatusUpdate: Date.now()
        }

        results[Utils.serverKey(address, port)] = result

        statusSettings.setValue("results", JSON.stringify(results))
        statusSettings.sync()

        root.updateModelStatus(address, port, result)
    }

    function runNetcatCheck(address, port, callback) {
        const cmd = Utils.buildNetcatCommand(address, port)

        if (!cmd) {
            console.error("Could not build Netcat command:", address, port)

            if (callback)
                callback(false)

            return
        }

        if (!root.pendingNetcatCallbacks[cmd])
            root.pendingNetcatCallbacks[cmd] = []

        root.pendingNetcatCallbacks[cmd].push(function(success) {
            root.netcatResults[
                Utils.serverKey(address, port)
            ] = success

            root.updateOfflineIndicator()

            if (callback)
                callback(success)
        })

        if (executableSource.connectedSources.indexOf(cmd) === -1) {
            console.log("Starting Netcat:", cmd)
            executableSource.connectSource(cmd)
        }
    }

    function checkServerNetcatOnly(address, port, onFinished) {
        const started = Date.now()

        root.runNetcatCheck(address, port, function(ok) {
            root.saveServerResult(
                address,
                port,
                ok ? "Online" : "Offline",
                0,
                started
            )

            console.log(
                "Netcat checked:",
                address,
                port,
                ok ? "Online" : "Offline"
            )

            if (onFinished)
                onFinished()
        })
    }

    function checkServer(address, port, onFinished, tcpReachable) {
        const url = Utils.buildRequestUrl(address, port)
        const started = Date.now()

        if (!url) {
            const status = tcpReachable ? "Online" : "Offline"

            root.saveServerResult(
                address,
                port,
                status,
                0,
                started
            )

            if (onFinished)
                onFinished()

            return
        }

        const xhr = new XMLHttpRequest()
        let finished = false

        function finishRequest() {
            if (finished)
                return

            finished = true

            const statusCode = Number(xhr.status || 0)

            let status

            if (statusCode > 0) {
                status = Utils.getStatusCategory(statusCode)
            } else {
                status = tcpReachable ? "Online" : "Offline"
            }

            root.saveServerResult(
                address,
                port,
                status,
                statusCode,
                started
            )

            console.log(
                "HTTP checked:",
                address,
                port,
                status,
                statusCode
            )

            if (onFinished)
                onFinished()
        }

        xhr.onreadystatechange = function() {
            if (xhr.readyState === XMLHttpRequest.DONE)
                finishRequest()
        }

        xhr.onerror = finishRequest
        xhr.ontimeout = finishRequest
        xhr.onabort = finishRequest

        try {
            xhr.open("GET", url, true)
            xhr.timeout = 5000
            xhr.send()
        } catch (error) {
            console.error("HTTP check failed:", address, error)
            finishRequest()
        }
    }

    function checkServerWithMethods(address, port, onFinished) {
        const methods = root.getCheckMethods()

        const useHttp = methods.indexOf("http") !== -1
        const useNetcat = methods.indexOf("netcat") !== -1

        // Neither method enabled: do absolutely nothing.
        if (!useHttp && !useNetcat) {
            console.log(
                "No check methods enabled. Skipping:",
                address,
                port
            )

            if (onFinished)
                onFinished()

            return
        }

        if (useHttp && useNetcat) {
            root.runNetcatCheck(address, port, function(tcpReachable) {
                root.checkServer(
                    address,
                    port,
                    onFinished,
                    tcpReachable
                )
            })

            return
        }

        if (useNetcat) {
            root.checkServerNetcatOnly(address, port, onFinished)
            return
        }

        root.checkServer(address, port, onFinished, false)
    }

    //Fetching server information in sync

    function checkAllServers() {
        root.syncRefreshInterval()
        root.syncConfiguredServers()

        root.startCheckQueue()
    }

    function startCheckQueue() {
        if (root.checking) {
            root.refreshPending = true
            return
        }

        root.checkQueue = []

        for (let i = 0; i < serverModel.count; i++) {
            const server = serverModel.get(i)

            root.checkQueue.push({
                address: server.address,
                port: server.port
            })
        }

        root.refreshPending = false
        root.checking = true

        console.log(
            "Starting server checks. Queue size:",
            root.checkQueue.length
        )

        root.processNextCheck()
    }

    function processNextCheck() {
        if (!root.checking)
            return

        if (root.checkQueue.length === 0) {
            root.checking = false

            console.log("Server check queue completed.")

            if (root.refreshPending) {
                root.refreshPending = false

                Qt.callLater(function() {
                    root.startCheckQueue()
                })
            }

            return
        }

        const server = root.checkQueue.shift()

        root.checkServerWithMethods(
            server.address,
            server.port,
            function() {
                Qt.callLater(function() {
                    root.processNextCheck()
                })
            }
        )
    }

    function getStatusColor(status) {
        if (status === "Online" || status === "Redirect")
            return Kirigami.Theme.positiveTextColor

        if (status === "Offline" ||
            status === "Server error" ||
            status === "Client error")
            return Kirigami.Theme.negativeTextColor

        return Kirigami.Theme.textColor
    }

    function formatTimestamp(timestamp) {
        const value = Number(timestamp || 0)

        if (value <= 0)
            return qsTr("Never")

        return new Date(value).toLocaleString(
            Qt.locale(),
            "yyyy-MM-dd HH:mm:ss"
        )
    }

    Timer {
        id: settingsSyncTimer

        interval: 1000
        repeat: true
        running: root.settingsReady

        onTriggered: {
            root.syncRefreshInterval()

            const changed = root.syncConfiguredServers()

            if (changed) {
                console.log(
                    "Configuration changed. Checking updated server list."
                )

                root.startCheckQueue()
            }
        }
    }

    Timer {
        id: refreshTimer

        interval: root.activeRefreshInterval * 1000
        repeat: true
        running: root.settingsReady

        onTriggered: root.checkAllServers()
    }

    Component.onCompleted: {
        sharedSettings.sync()
        statusSettings.sync()

        root.syncRefreshInterval()
        root.loadServers(true)

        root.settingsReady = true

        root.startCheckQueue()
    }

    compactRepresentation: Item {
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

            onClicked: {
                root.expanded = !root.expanded
            }
        }
    }

    fullRepresentation: Item {
        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Kirigami.Units.smallSpacing

            spacing: Kirigami.Units.smallSpacing

            RowLayout {
                Layout.fillWidth: true

                Label {
                    text: qsTr("Servers")
                    Layout.fillWidth: true
                }

                Button {
                    text: root.checking
                        ? qsTr("Checking...")
                        : qsTr("Refresh")

                    icon.name: "view-refresh"
                    enabled: !root.checking

                    onClicked: root.checkAllServers()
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
                                ? serverDelegate.address + ":" +
                                  serverDelegate.port
                                : serverDelegate.address

                            Layout.fillWidth: true
                            elide: Text.ElideRight
                        }

                        Label {
                            text: serverDelegate.status +
                                (serverDelegate.statusCode > 0
                                    ? " (" + serverDelegate.statusCode + ")"
                                    : "")

                            color: root.getStatusColor(
                                serverDelegate.status
                            )
                        }
                    }

                    Label {
                        text: qsTr("Last request: ") +
                            root.formatTimestamp(
                                serverDelegate.lastRequest
                            )

                        font.pointSize:
                            Kirigami.Theme.smallFont.pointSize

                        color: Kirigami.Theme.disabledTextColor
                    }

                    Label {
                        text: qsTr("Last status update: ") +
                            root.formatTimestamp(
                                serverDelegate.lastStatusUpdate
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