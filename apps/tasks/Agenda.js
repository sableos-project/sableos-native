.pragma library

// Tasks by day, their dates in words, and dates out of typed words.

function pad(n) {
    return String(n).padStart(2, "0");
}

function iso(date) {
    return date.getFullYear() + "-" + pad(date.getMonth() + 1) + "-" + pad(date.getDate());
}

function day(text) {
    const p = text.split("-").map(Number);
    return new Date(p[0], p[1] - 1, p[2]);
}

function plus(date, days) {
    return new Date(date.getFullYear(), date.getMonth(), date.getDate() + days);
}

function days(from, to) {
    return Math.round((day(iso(to)) - day(iso(from))) / 86400000);
}

function dateText(due, today) {
    const date = day(due);
    const n = days(today, date);
    if (n === 0)
        return qsTr("Today");
    if (n === 1)
        return qsTr("Tomorrow");
    if (n === -1)
        return qsTr("Yesterday");
    if (n > 1 && n < 7)
        return date.toLocaleDateString(Qt.locale(), "dddd");
    return date.toLocaleDateString(Qt.locale(), date.getFullYear() === today.getFullYear() ? "ddd d MMM" : "d MMM yyyy");
}

function timeText(time) {
    if (!time)
        return "";
    const p = time.split(":").map(Number);
    return new Date(2000, 0, 1, p[0], p[1]).toLocaleTimeString(Qt.locale(), Qt.locale().timeFormat(1));
}

const REPEATS = [["none", qsTr("Does not repeat")], ["daily", qsTr("Every day")], ["weekdays", qsTr("Every weekday")], ["weekly", qsTr("Every week")], ["monthly", qsTr("Every month")], ["yearly", qsTr("Every year")]];

function repeatText(repeat) {
    const found = REPEATS.find(r => r[0] === repeat);
    return found ? found[1] : REPEATS[0][1];
}

function detail(task, today) {
    const parts = [];
    if (task.due && days(today, day(task.due)) !== 0)
        parts.push(dateText(task.due, today));
    if (task.time)
        parts.push(timeText(task.time));
    if (task.repeat && task.repeat !== "none")
        parts.push(repeatText(task.repeat));
    if (task.note)
        parts.push(task.note.replace(/\s+/g, " "));
    return parts.join(", ");
}

function section(task, today) {
    if (!task.due)
        return qsTr("Any time");
    const n = days(today, day(task.due));
    if (n < 0)
        return qsTr("Overdue");
    if (n === 0)
        return qsTr("Today");
    if (n === 1)
        return qsTr("Tomorrow");
    if (n < 7)
        return qsTr("This week");
    return qsTr("Later");
}

// The open tasks by day, those with a time first, or the ticked ones, the
// newest first: [{ section, task }].
function rows(tasks, today, done) {
    if (done)
        return tasks.filter(t => t.done).sort((a, b) => b.done - a.done || b.id - a.id).map(task => ({
                    section: qsTr("Done %1").arg(dateText(iso(new Date(task.done * 1000)), today).replace(/^(Today|Yesterday)$/, w => w.toLowerCase())),
                    task: task
                }));
    const key = t => (t.due || "9999-99-99") + " " + (t.time || "99:99") + (t.important ? " 0" : " 1");
    return tasks.filter(t => !t.done).sort((a, b) => key(a) < key(b) ? -1 : key(a) > key(b) ? 1 : a.id - b.id).map(task => ({
                section: section(task, today),
                task: task
            }));
}

const WEEKDAYS = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"];

// "Call mum tomorrow 6pm" as a task: a day or a time at the end of the words
// becomes its due day and time.
function typed(text, now) {
    let words = text.trim().split(/\s+/);
    let due = "";
    let time = "";
    for (let found = true; found && words.length > 1; ) {
        found = false;
        const last = words[words.length - 1].toLowerCase();
        const at = /^(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm)$|^(\d{1,2}):(\d{2})$/.exec(last);
        if (!time && at) {
            let hour = Number(at[1] || at[4]);
            const minute = Number(at[2] || at[5] || 0);
            const twelve = !!at[3];
            if (minute < 60 && (twelve ? hour >= 1 && hour <= 12 : hour < 24)) {
                if (twelve)
                    hour = hour % 12 + (at[3] === "pm" ? 12 : 0);
                time = pad(hour) + ":" + pad(minute);
                found = true;
            }
        } else if (!due) {
            const weekday = WEEKDAYS.indexOf(last);
            if (last === "today") {
                due = iso(now);
                found = true;
            } else if (last === "tomorrow") {
                due = iso(plus(now, 1));
                found = true;
            } else if (weekday >= 0) {
                due = iso(plus(now, (weekday - now.getDay() + 6) % 7 + 1));
                found = true;
            }
        }
        if (found) {
            words.pop();
            if (words.length > 1 && /^(at|on|by)$/i.test(words[words.length - 1]))
                words.pop();
        }
    }
    // A time on its own is the next one: today's, or tomorrow's once past.
    if (time && !due)
        due = iso(time > pad(now.getHours()) + ":" + pad(now.getMinutes()) ? now : plus(now, 1));
    return blank({
        title: words.join(" "),
        due: due || null,
        time: time || null
    });
}

function blank(change) {
    return Object.assign({
        id: 0,
        title: "",
        note: "",
        due: null,
        time: null,
        repeat: "none",
        important: false,
        done: null
    }, change || {});
}
