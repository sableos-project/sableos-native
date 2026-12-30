.pragma library

// What a QR code in view is for: { kind, about, open } or null for none.
// `about` is what the person reads; nothing opens before they press it.
//   open.url                     another app's link
//   open.app, .route, .params    one of the phone's apps
// Without `open` there is only its text to copy. Wi-Fi codes are not here:
// Platform.WifiCode reads them.
function read(text) {
    text = String(text || "").trim();
    if (text === "" || /^WIFI:/i.test(text))
        return null;
    return link(text) || number(text) || message(text) || mail(text) || person(text) || place(text) || {
        kind: "text",
        about: short(text)
    };
}

function short(text) {
    text = plain(text);
    return text.length > 40 ? text.slice(0, 39) + "\u2026" : text;
}

// On one line, without the characters that hide or turn text round.
function plain(text) {
    return text.replace(/[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2060-\u2069\ufeff]+/g, " ").replace(/ +/g, " ").trim();
}

function decoded(text) {
    try {
        return decodeURIComponent(text);
    } catch (e) {
        return text;
    }
}

// The site a link really goes to: after a name before an @, and a
// backslash ends it as a slash does.
function host(url) {
    const found = /^https?:\/\/([^\/\\?#]+)/i.exec(url);
    if (!found)
        return "";
    return found[1].slice(found[1].lastIndexOf("@") + 1).replace(/:\d*$/, "").toLowerCase();
}

function link(text) {
    const site = host(text);
    // A site in letters that can pass for others is not opened by a press.
    if (site === "" || !/^[a-z0-9.\-\[\]:]+$/.test(site) || /\s/.test(text))
        return null;
    return {
        kind: "link",
        about: site.replace(/^www\./, ""),
        open: {
            url: text
        }
    };
}

function phoneNumber(text) {
    const n = decoded(text).trim();
    return /^\+?[\d\s().\-*#]+$/.test(n) && /\d/.test(n) ? n.replace(/[\s().\-]/g, "") : "";
}

function number(text) {
    const n = /^tel:/i.test(text) ? phoneNumber(text.slice(4).split(";")[0]) : "";
    return n === "" ? null : {
        kind: "number",
        about: n,
        open: {
            app: "phone",
            route: "/call",
            params: {
                number: n
            }
        }
    };
}

// SMSTO:number:text and sms:number?body=text.
function message(text) {
    const found = /^(?:sms|smsto|mmsto|mms):([^:?;]*)([\s\S]*)$/i.exec(text);
    const n = found ? phoneNumber(found[1]) : "";
    if (n === "")
        return null;
    const query = /[?&]body=([^&]*)/i.exec(found[2]);
    return {
        kind: "message",
        about: n,
        open: {
            app: "messages",
            route: "conversation",
            params: {
                number: n,
                body: query ? decoded(query[1]) : found[2].startsWith(":") ? found[2].slice(1) : ""
            }
        }
    };
}

function mail(text) {
    let to = "";
    let url = text;
    if (/^mailto:/i.test(text)) {
        to = decoded(text.slice(7).split("?")[0]);
    } else if (/^MATMSG:/i.test(text)) {
        const f = fields(text.slice(7));
        to = f.TO || "";
        url = "mailto:" + encodeURIComponent(to).replace(/%40/g, "@") + "?subject=" + encodeURIComponent(f.SUB || "") + "&body=" + encodeURIComponent(f.BODY || "");
    }
    return !/^[^\s@]+@[^\s@]+$/.test(to) ? null : {
        kind: "mail",
        about: short(to),
        open: {
            url: url
        }
    };
}

// KEY:value; one after another, with a backslash before a ; in a value.
function fields(text) {
    const out = {};
    for (const part of text.match(/(?:\\[\s\S]|[^;\\])+/g) || []) {
        const at = part.indexOf(":");
        const key = part.slice(0, at).trim().toUpperCase();
        if (at > 0 && !(key in out))
            out[key] = part.slice(at + 1).replace(/\\(.)/g, "$1");
    }
    return out;
}

function person(text) {
    let name = "";
    let phone = "";
    let email = "";
    if (/^MECARD:/i.test(text)) {
        const f = fields(text.slice(7));
        // Family name first, with a comma after it.
        name = (f.N || "").split(",").reverse().join(" ").trim();
        phone = f.TEL || "";
        email = f.EMAIL || "";
    } else if (/^BEGIN:VCARD/i.test(text)) {
        const lines = text.replace(/\r?\n[ \t]/g, "").split(/\r?\n/);
        const value = key => {
            const found = lines.find(l => new RegExp("^(?:[\\w-]+\\.)?" + key + "[;:]", "i").test(l));
            return found ? found.slice(found.indexOf(":") + 1).replace(/^tel:/i, "").replace(/\\(.)/g, "$1").trim() : "";
        };
        name = value("FN") || value("N").split(";").slice(0, 2).reverse().join(" ").trim();
        phone = value("TEL");
        email = value("EMAIL");
    }
    phone = phoneNumber(phone);
    if (phone === "" && email === "")
        return null;
    return {
        kind: "person",
        about: short(name || phone || email),
        open: {
            app: "phone",
            route: "/contact/save",
            params: {
                name: plain(name),
                number: phone,
                email: email
            }
        }
    };
}

function place(text) {
    return !/^geo:-?\d/i.test(text) ? null : {
        kind: "place",
        about: "",
        open: {
            url: text
        }
    };
}
