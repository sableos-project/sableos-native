.pragma library

// Saved SSH hosts: { name, host, user, port }.

function read(json) {
    try {
        const list = JSON.parse(json || "[]");
        return Array.isArray(list) ? list.filter(h => problem(h) === "") : [];
    } catch (e) {
        return [];
    }
}

// Why `h` cannot be kept, "" if it can. What passes goes into a command, so
// nothing a shell or ssh reads as anything but a name does.
function problem(h) {
    if (!/^[A-Za-z0-9_\[][A-Za-z0-9._:%\[\]-]*$/.test(h.host || ""))
        return qsTr("The address is a name such as server.example or a number such as 192.168.1.20.");
    if (h.user && !/^[A-Za-z0-9_][A-Za-z0-9._-]*$/.test(h.user))
        return qsTr("The user is a name without spaces.");
    if (!/^\d{1,5}$/.test(String(h.port || 22)) || Number(h.port || 22) < 1 || Number(h.port || 22) > 65535)
        return qsTr("The port is a number, mostly 22.");
    return "";
}

// "me@server:2222" as a host.
function parse(text) {
    const m = /^(?:([^@\s]+)@)?([^@\s:]+)(?::(\d+))?$/.exec(text.trim());
    return m ? {
        name: "",
        user: m[1] || "",
        host: m[2],
        port: Number(m[3] || 22)
    } : null;
}

function address(h) {
    return (h.user ? h.user + "@" : "") + h.host;
}

function label(h) {
    return h.name || h.host;
}

function detail(h) {
    return address(h) + (h.port && h.port !== 22 ? ", " + qsTr("port %1").arg(h.port) : "");
}

function _port(h) {
    return h.port && h.port !== 22 ? " -p " + h.port : "";
}

function connect(h) {
    return "ssh" + _port(h) + " " + address(h);
}

// Makes the phone a key if it has none, and gives the host the public half.
function trust(h) {
    return "[ -f ~/.ssh/id_ed25519 ] || ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519; ssh-copy-id" + _port(h) + " " + address(h);
}
