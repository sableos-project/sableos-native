.pragma library
.import "../MessagesLogic.js" as Logic
.import "../Phone.js" as Phone
.import "People.js" as People

// Conversations as Sable's Messages lists them.

// Who a conversation is with: a contact by any of their numbers, else as the
// network names them.
function name(conversation, names) {
    const contact = names[People.numberKey(conversation.contactNumber)];
    return contact && contact.name ? contact.name : Logic.displayName(conversation);
}

// A view's conversations, the pinned first. A search looks through all of
// them, and through the people who have none yet.
function rows(state, names, view, query, isBlocked) {
    const q = String(query || "").trim();
    const has = (ids, c) => ids.indexOf(c.id) >= 0;
    const where = c => isBlocked(c.contactNumber) ? "blocked" : has(state.archivedIds, c) ? "archive" : "chats";
    const list = state.conversations.map(c => ({
        section: "",
        conversation: c,
        name: name(c, names),
        number: c.contactNumber,
        pinned: has(state.pinnedIds, c),
        view: where(c)
    })).filter(r => q === "" ? r.view === view : People.matchesName(r.name, q) || Logic.matches(q, r.name, r.number, r.conversation.lastMessage));
    const out = list.filter(r => r.pinned).concat(list.filter(r => !r.pinned));
    if (q === "")
        return out;
    const known = {};
    state.conversations.forEach(c => known[People.numberKey(c.contactNumber)] = true);
    for (const r of people(state.contacts, q)) {
        if (!known[People.numberKey(r.number)])
            out.push(r);
    }
    return out;
}

// Contacts to write to, one row for each of their numbers.
function people(contacts, query) {
    const out = [];
    for (const c of contacts || []) {
        if (String(query || "").trim() !== "" && !People.matches(c, query))
            continue;
        for (const e of People.numbers(c))
            out.push({
                section: "people",
                contact: c,
                name: c.name || Phone.format(e.value),
                number: e.value,
                kind: Phone.kindName(e.type)
            });
    }
    return out.sort((a, b) => a.name.localeCompare(b.name));
}

// "10:42", "Mon" within the week, then "14 Dec".
function when(at, now, locale) {
    if (!at)
        return "";
    const d = new Date(at);
    if (d.toDateString() === now.toDateString())
        return d.toLocaleTimeString(locale, 1);
    const midnight = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 6);
    return d < now && d >= midnight ? d.toLocaleDateString(locale, "ddd") : d.toLocaleDateString(locale, d.getFullYear() === now.getFullYear() ? "MMM d" : "MMM d, yyyy");
}

// The links in a message, to open from its menu.
function links(text) {
    return (String(text || "").match(/\bhttps?:\/\/[^\s<>"]+/gi) || []).map(l => l.replace(/[.,;:!?)\]]+$/, "")).filter((l, i, all) => all.indexOf(l) === i);
}
