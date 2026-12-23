.pragma library
.import "../Phone.js" as Phone
.import "People.js" as People

// Which contacts are one person, and that person put together. For files that
// are imported and for the address book itself.

// A name to compare: no accents, capitals or signs, and "Chen, Maya" as
// "maya chen".
function plain(name) {
    return People.orderedName(name, false).normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/['’]/g, "").replace(/[\s.,()"_\-\/]+/g, " ").trim();
}

function words(name) {
    return plain(name).split(" ").filter(w => w !== "");
}

// Whether two names could be one person's: "Maya" and "Maya Chen", or a
// number or address that stands for a name.
function agree(a, b) {
    const nameless = n => /^[\d\s+*#()\-]*$/.test(n) || n.indexOf("@") > 0;
    if (nameless(a) || nameless(b))
        return true;
    const [few, many] = [words(a), words(b)].sort((x, y) => x.length - y.length);
    return few.every(w => many.includes(w));
}

function keys(contact) {
    // Short codes are shared by many.
    const numbers = People.numbers(contact).map(e => People.numberKey(e.value)).filter(k => k.length >= 7);
    return numbers.concat(People.emails(contact).map(e => e.value.trim().toLowerCase()));
}

function union(lists, keyOf) {
    const out = [];
    const at = {};
    for (const e of [].concat(...lists)) {
        const key = keyOf(e.value);
        if (key === "")
            continue;
        if (at[key] === undefined) {
            at[key] = out.length;
            out.push({
                type: e.type,
                value: e.value.trim()
            });
        } else if (e.value.trim().charAt(0) === "+" && out[at[key]].value.charAt(0) !== "+") {
            // The same number, with its country.
            out[at[key]].value = e.value.trim();
        }
    }
    return out;
}

// `people` as one, the first the one that stays. Nothing is dropped: another
// name or company goes to the note.
function merged(people) {
    const text = key => people.map(p => String(p[key] || "").trim()).filter(t => t !== "");
    const names = text("name");
    const name = names.reduce((best, n) => (words(n).length > words(best).length && /[^\d\s+*#()\-]/.test(n)) || !/[^\d\s+*#()\-]/.test(best) ? n : best, names[0] || "");
    const companies = text("organization");
    const notes = text("note");
    const extra = names.filter(n => !agree(n, name)).map(n => qsTr("Also: %1").arg(n)).concat(companies.slice(1).filter(c => c !== companies[0]).map(c => qsTr("Company: %1").arg(c)));
    const lines = [];
    for (const line of notes.concat(extra)) {
        if (!lines.some(l => l.indexOf(line) >= 0))
            lines.push(line);
    }
    return {
        name: name,
        phones: union(people.map(p => People.numbers(p)), v => People.numberKey(v) || v.trim()),
        emails: union(people.map(p => People.emails(p)), v => v.trim().toLowerCase()),
        organization: companies[0] || "",
        note: lines.join("\n"),
        favorite: people.some(p => p.favorite)
    };
}

function size(person) {
    return People.numbers(person).length + People.emails(person).length;
}

// An index of people by name and by number and address. A name of one word
// ("Maya") is not enough to tell two people are one.
function lookup() {
    const byName = {};
    const byKey = {};
    return {
        add: person => {
            const name = plain(person.name);
            if (words(person.name).length > 1 && !byName[name])
                byName[name] = person;
            for (const k of keys(person))
                (byKey[k] = byKey[k] || []).push(person);
        },
        find: person => {
            for (const k of keys(person)) {
                const same = (byKey[k] || []).find(p => agree(p.name, person.name));
                if (same)
                    return same;
            }
            return byName[plain(person.name)] || null;
        }
    };
}

// What an import does with each person: "new", "more" for a contact that
// gains something, "known" for one that gains nothing.
// [{ kind, name, data, contact, numbers }]
function importPlan(people, contacts) {
    // The file's own duplicates first.
    const own = lookup();
    const list = [];
    for (const person of people) {
        const entry = own.find(person);
        if (entry)
            Object.assign(entry, merged([entry, person]));
        else
            list.push(Object.assign({}, person));
        own.add(entry || list[list.length - 1]);
    }
    const book = lookup();
    contacts.forEach(c => book.add(c));
    const gains = {};
    const out = [];
    for (const person of list) {
        const contact = book.find(person);
        if (!contact) {
            out.push({
                kind: "new",
                name: person.name,
                data: merged([person]),
                contact: null,
                added: size(person)
            });
            continue;
        }
        // Two people of the file for one contact: the second adds to both.
        const before = gains[contact.id] || contact;
        const data = merged([before, person]);
        if (/[^\d\s+*#()\-]/.test(before.name))
            data.name = before.name;
        const added = size(data) - size(before);
        const more = added > 0 || ["organization", "note"].some(k => data[k] !== String(before[k] || "").trim());
        // The contact keeps its name, unless it had only a number for one.
        gains[contact.id] = data;
        out.push({
            kind: more ? "more" : "known",
            name: contact.name,
            data: data,
            contact: contact,
            added: added
        });
    }
    const rank = ["new", "more", "known"];
    return out.sort((a, b) => rank.indexOf(a.kind) - rank.indexOf(b.kind) || a.name.localeCompare(b.name));
}

// Contacts that look like one person: [{ people, sure, data }]. The first of
// `people` stays. Not sure: only a number or address in common, or only a
// name of one word.
function duplicates(contacts) {
    const parent = {};
    const root = id => {
        while (parent[id] !== id)
            id = parent[id] = parent[parent[id]];
        return id;
    };
    const join = (a, b) => parent[root(a.id)] = root(b.id);
    const byName = {};
    const byKey = {};
    for (const c of contacts) {
        parent[c.id] = c.id;
        const name = plain(c.name);
        if (name !== "")
            (byName[name] = byName[name] || []).push(c);
        for (const k of new Set(keys(c)))
            (byKey[k] = byKey[k] || []).push(c);
    }
    const maybe = [];
    for (const name in byName) {
        const same = byName[name];
        if (same.length < 2)
            continue;
        if (words(name).length > 1)
            same.slice(1).forEach(c => join(same[0], c));
        else
            maybe.push(same);
    }
    for (const key in byKey) {
        const share = byKey[key];
        if (share.length < 2)
            continue;
        share.forEach((a, i) => share.slice(i + 1).forEach(b => {
                if (agree(a.name, b.name))
                    join(a, b);
            }));
        maybe.push(share);
    }
    const groups = {};
    for (const c of contacts)
        (groups[root(c.id)] = groups[root(c.id)] || []).push(c);
    const taken = {};
    const out = [];
    const add = (people, sure) => {
        // Each contact in one group; the rest shows once these are merged.
        if (people.length < 2 || people.some(c => taken[c.id]))
            return;
        people.forEach(c => taken[c.id] = true);
        const kept = people.slice().sort((a, b) => (b.favorite ? 1 : 0) - (a.favorite ? 1 : 0) || size(b) - size(a) || a.id - b.id);
        out.push({
            people: kept,
            sure: sure,
            data: merged(kept)
        });
    };
    Object.values(groups).forEach(g => add(g, true));
    maybe.forEach(g => add(g, false));
    return out.sort((a, b) => (b.sure ? 1 : 0) - (a.sure ? 1 : 0) || a.data.name.localeCompare(b.data.name));
}
