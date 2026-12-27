.pragma library

// The photos and videos by day, newest first, cut into rows of `columns`:
// {day, items} a heading, then {cells, from} rows, `from` the index in all of
// them of a row's first.
function rows(items, columns) {
    const out = [];
    let day = null, heading = null;
    items.forEach((item, i) => {
        const date = new Date(item.timestamp || 0);
        const key = date.getFullYear() * 10000 + date.getMonth() * 100 + date.getDate();
        if (day !== key) {
            day = key;
            heading = {
                heading: true,
                date: date,
                ids: []
            };
            out.push(heading);
        }
        heading.ids.push(item.id);
        const last = out[out.length - 1];
        if (last.cells && last.cells.length < columns)
            last.cells.push(item);
        else
            out.push({
                cells: [item],
                from: i
            });
    });
    return out;
}
