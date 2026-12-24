.pragma library
.import "../CalendarLogic.js" as Logic

// The days, weeks and hours of SableOS's calendar views.

function plus(date, days) {
    return new Date(date.getFullYear(), date.getMonth(), date.getDate() + days, 12);
}

// The same day of another month, or that month's last day.
function plusMonths(date, months) {
    const first = new Date(date.getFullYear(), date.getMonth() + months, 1, 12);
    const last = new Date(first.getFullYear(), first.getMonth() + 1, 0, 12).getDate();
    first.setDate(Math.min(date.getDate(), last));
    return first;
}

function same(a, b) {
    return Logic.dateKey(a) === Logic.dateKey(b);
}

// `firstDay` is the locale's first day of the week, 0 for Sunday.
function weekStart(date, firstDay) {
    return plus(date, -((date.getDay() - firstDay + 7) % 7));
}

// The days shown for a month: whole weeks.
function monthDays(date, firstDay) {
    const first = weekStart(new Date(date.getFullYear(), date.getMonth(), 1, 12), firstDay);
    const last = new Date(date.getFullYear(), date.getMonth() + 1, 0, 12);
    const days = [];
    for (let d = first; d <= last || days.length % 7 !== 0; d = plus(d, 1))
        days.push(d);
    return days;
}

// The lists `make` gives for each of `list`, as one.
function flat(list, make) {
    return [].concat(...list.map(make));
}

// How much of a day's ring its events fill.
function ring(events) {
    let minutes = 0;
    for (const e of events)
        minutes += e.allDay ? 480 : Math.max(30, e.endTime ? Logic.duration(e.time, e.endTime) : 60);
    return events.length === 0 ? 0 : Math.max(0.12, Math.min(1, minutes / 480));
}

// The part of the day `key` an event takes, in minutes from midnight.
function span(event, key) {
    const start = Logic.parseTime(event.time);
    const from = start.hour * 60 + start.minute;
    const length = event.endTime ? Logic.duration(event.time, event.endTime) || 30 : 60;
    if (event.endDate > event.date) {
        const end = Logic.parseTime(event.endTime);
        return {
            from: key === event.date ? from : 0,
            to: key >= event.endDate ? end.hour * 60 + end.minute : 1440
        };
    }
    return {
        from: from,
        to: Math.min(1440, from + length)
    };
}

// A day's timed events, those at the same time side by side: each with its
// `lane` of `lanes`.
function blocks(events, key) {
    const all = events.filter(e => !e.allDay).map(e => Object.assign({
        event: e
    }, span(e, key))).sort((a, b) => a.from - b.from || b.to - a.to);
    let group = [], ends = [], until = -1;
    const close = () => {
        for (const b of group)
            b.lanes = ends.length;
        group = [];
        ends = [];
    };
    for (const b of all) {
        if (b.from >= until)
            close();
        let lane = ends.findIndex(end => end <= b.from);
        if (lane < 0)
            lane = ends.length;
        ends[lane] = b.to;
        b.lane = lane;
        group.push(b);
        until = Math.max(until, b.to);
    }
    close();
    return all;
}

// The events of `days` days from `from`, a repeating one on each of its days.
function agenda(events, from, days) {
    const list = [];
    for (let i = 0; i < days; ++i) {
        const day = plus(from, i);
        const key = Logic.dateKey(day);
        for (const event of Logic.eventsOn(events, day))
            list.push({
                day: key,
                event: event
            });
    }
    return list;
}

//: Month and day, as Qt.formatDate writes them, e.g. December 22
function dayText(date) {
    return Qt.formatDate(date, qsTr("MMMM d"));
}

function countText(count) {
    return count === 1 ? qsTr("1 event") : qsTr("%1 events").arg(count);
}

// "0930" or "930" as hour and minute, or null.
function typedTime(digits) {
    const hour = Number(digits.slice(0, -2)), minute = Number(digits.slice(-2));
    return digits.length >= 3 && hour < 24 && minute < 60 ? {
        hour: hour,
        minute: minute
    } : null;
}
