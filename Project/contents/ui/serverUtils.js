function parseJson(value, fallback) {
    try {
        if (typeof value !== "string" || !value.trim())
            return fallback;
        return JSON.parse(value);
    } catch (error) {
        console.error("Could not parse JSON:", error);
        return fallback;
    }
}

function serverKey(address, port) {
    return String(address).trim() + ":" + Number(port || 0);
}

function buildRequestUrl(address, port) {
    let input = String(address || "").trim();
    if (!input)
        return "";

    if (!/^https?:\/\//i.test(input))
        input = "http://" + input;

    const match = input.match(/^(https?):\/\/([^/?#]+)(.*)$/i);
    if (!match)
        return "";

    const scheme = match[1].toLowerCase();
    let authority = match[2];
    const path = match[3] || "/";

    const hasExplicitPort = authority.startsWith("[")
        ? /\]:\d+$/.test(authority)
        : /:\d+$/.test(authority);

    const numericPort = Number(port || 0);
    if (numericPort > 0 && !hasExplicitPort)
        authority += ":" + numericPort;

    return scheme + "://" + authority + path;
}

function getStatusCategory(statusCode) {
    const code = Number(statusCode || 0);

    if (code >= 200 && code < 300)
        return "Online";
    if (code >= 300 && code < 400)
        return "Redirect";
    if (code >= 400 && code < 500)
        return "Client error";
    if (code >= 500 && code < 600)
        return "Server error";

    return "Offline";
}