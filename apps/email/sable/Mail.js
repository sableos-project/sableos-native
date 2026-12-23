.pragma library
.import "../MailLogic.js" as Logic

// "Maya Chen" and "maya@example.com" of "Maya Chen <maya@example.com>".
function person(text) {
    const m = /^\s*"?(.*?)"?\s*<([^<>]+)>\s*$/.exec(String(text || ""));
    const address = m ? m[2].trim() : String(text || "").trim();
    return {
        name: m && m[1] ? m[1] : address,
        address: address
    };
}

function initials(name) {
    return String(name || "").replace(/@.*/, "").split(/[\s._-]+/).filter(w => /^[^\W\d]/.test(w)).slice(0, 2).map(w => w[0].toUpperCase()).join("") || "@";
}

// "to you", "to you and 3 others", "to Sam Okafor and 1 other".
function addressees(message, own) {
    const all = (message.to || []).concat(message.cc || []).map(person);
    if (all.length === 0)
        return "";
    const mine = all.some(p => p.address.toLowerCase() === String(own || "").toLowerCase());
    const first = mine ? qsTr("you") : all[0].name;
    const rest = all.length - 1;
    return rest === 0 ? qsTr("to %1").arg(first) : rest === 1 ? qsTr("to %1 and 1 other").arg(first) : qsTr("to %1 and %2 others").arg(first).arg(rest);
}

function quoted(message, dateText) {
    const who = person(message.from).name;
    const said = dateText ? qsTr("On %1, %2 wrote:").arg(dateText).arg(who) : qsTr("%1 wrote:").arg(who);
    return "\n\n" + said + "\n" + Logic.quote(message.bodyPlain);
}

function reply(message, dateText) {
    return {
        defaultTo: message.from || "",
        defaultSubject: Logic.prefixed("Re", message.subject),
        defaultBody: quoted(message, dateText)
    };
}

// To the sender and everyone else it went to, but not to oneself. One's own
// mail goes to those it was for.
function replyAll(message, dateText, own) {
    const seen = {};
    seen[String(own || "").toLowerCase()] = true;
    const others = list => (list || []).filter(t => {
        const a = person(t).address.toLowerCase();
        if (a === "" || seen[a])
            return false;
        return seen[a] = true;
    });
    const to = others([message.from].concat(message.to));
    const cc = others(message.cc);
    return Object.assign(reply(message, dateText), {
        defaultTo: to.join(", ") || message.from || "",
        defaultCc: cc.join(", ")
    });
}

const folderIcons = {
    inbox: "inbox",
    drafts: "edit",
    sent: "send",
    outbox: "send",
    junk: "alert",
    trash: "delete",
    archive: "archive"
};

function folderIcon(kind) {
    return folderIcons[kind] || "folder";
}

function size(bytes) {
    return bytes >= 1048576 ? qsTr("%1 MB").arg((bytes / 1048576).toFixed(1)) : qsTr("%1 KB").arg(Math.max(1, Math.round(bytes / 1024)));
}

// The kinds of incoming server, as the mail service numbers them: 10 more
// for POP3, 20 more for POP3 that deletes on the server too.
function incoming(encryption, pop, deletes) {
    return encryption + (pop ? deletes ? 20 : 10 : 0);
}

function incomingPort(encryption, pop) {
    return pop ? encryption === 1 ? 995 : 110 : Logic.imapPorts[encryption];
}

// The server names most providers use, to start from.
function guess(email, pop) {
    const domain = (String(email).split("@")[1] || "").trim().toLowerCase();
    return domain === "" ? null : {
        incoming: (pop ? "pop." : "imap.") + domain,
        outgoing: "smtp." + domain
    };
}
