import QtQml
import QtQml.Models

ListModel {
    id: root

    function addServer(address, port) {
        if (!address)
            return

        // Prevent duplicates.
        for (let i = 0; i < count; ++i) {
            const server = get(i)

            if (server.address === address &&
                server.port === port) {
                return
            }
        }

        append({
            address: address,
            port: port,
            status: "Unknown",
            statusCode: 0,
            lastRequest: 0,
            lastStatusUpdate: 0
        })
    }

    function removeServer(index) {
        if (index >= 0 && index < count)
            remove(index)
    }

    function updateStatus(index, status, statusCode) {
        if (index < 0 || index >= count)
            return

        setProperty(index, "status", status)
        setProperty(index, "statusCode", statusCode)
        setProperty(index, "lastStatusUpdate", Date.now())
    }
}