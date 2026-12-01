var DEFAULT_REFRESH_INTERVAL = 10

function normalizeRefreshInterval(value) {
    const interval = Number(value)

    if (!Number.isFinite(interval) || interval < 1)
        return DEFAULT_REFRESH_INTERVAL

    return Math.max(1, Math.floor(interval))
}

//JSON parsing

function parseJson(value, fallback) {
    try {
        if (typeof value !== "string" || !value.trim())
            return fallback

        return JSON.parse(value)
    } catch (error) {
        console.error("Could not parse JSON:", error)
        return fallback
    }
}

function serverKey(address, port) {
    return String(address || "").trim() + ":" + Number(port || 0)
}

function normalizeServersJson(raw) {
    const parsed = parseJson(raw || "[]", [])

    if (!Array.isArray(parsed))
        return "[]"

    const list = []

    for (const item of parsed) {
        if (!item || typeof item !== "object")
            continue

        const address = String(item.address || "").trim()

        if (!address)
            continue

        list.push({
            address: address,
            port: Number(item.port || 0)
        })
    }

    return JSON.stringify(list)
}

function normalizeMethodsList(raw) {
    let parsed = raw

    if (typeof raw === "string") {
        const trimmed = raw.trim()

        if (!trimmed)
            return []

        try {
            parsed = JSON.parse(trimmed)
        } catch (error) {
            console.error("Invalid checkMethods setting:", error)
            return []
        }
    }

    if (!Array.isArray(parsed))
        return []

    const valid = ["http", "netcat"]
    const result = []

    for (const method of valid) {
        if (parsed.indexOf(method) !== -1)
            result.push(method)
    }

    return result
}

function parseResultsMap(raw) {
    const parsed = parseJson(raw || "{}", {})

    return parsed &&
        typeof parsed === "object" &&
        !Array.isArray(parsed)
        ? parsed
        : {}
}

//Http procedure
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

//Netcat procedure
function extractHostname(address) {
    let host = String(address || "").trim()

    host = host.replace(/^https?:\/\//i, "")
    host = host.split("/")[0].split("?")[0].split("#")[0]

    if (host.startsWith("[")) {
        const endBracket = host.indexOf("]")

        return endBracket !== -1
            ? host.slice(1, endBracket)
            : host
    }

    return host.split(":")[0]
}

function resolvePort(address, port) {
    const explicit = Number(port || 0)

    if (explicit > 0 && explicit <= 65535)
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

    if (!safeHost)
        return ""

    return "nc -zv -w 2 " + safeHost + " " + targetPort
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
