.pragma library

// The grid as saved: one entry per slot, null for an empty one.
// An entry is { game: id }, { app: id } or { folder: name, color: index, items: [entry or null] }.

var PER_PAGE = 15;

function keyOf(entry) {
    return !entry ? "" : entry.game !== undefined ? "game:" + entry.game : entry.app !== undefined ? "app:" + entry.app : "";
}

// `saved` without what left the library, each newcomer in the first free slot; apps of a first grid close its first page.
function reconcile(saved, gameIds, appIds) {
    var known = {};
    gameIds.forEach(function (id) {
        known["game:" + id] = true;
    });
    appIds.forEach(function (id) {
        known["app:" + id] = true;
    });
    var placed = {};
    function keep(entry) {
        if (!entry)
            return null;
        if (entry.folder !== undefined)
            return {
                folder: entry.folder,
                color: entry.color || 0,
                items: trim((entry.items || []).map(keep))
            };
        var key = keyOf(entry);
        if (!known[key] || placed[key])
            return null;
        placed[key] = true;
        return entry;
    }
    var fresh = !saved || saved.length === 0;
    var slots = (saved || []).map(keep);
    var games = gameIds.filter(function (id) {
        return !placed["game:" + id];
    }).map(function (id) {
        return {
            game: id
        };
    });
    var apps = appIds.filter(function (id) {
        return !placed["app:" + id];
    }).map(function (id) {
        return {
            app: id
        };
    });
    if (fresh) {
        var before = Math.min(games.length, PER_PAGE - apps.length);
        return trim(games.slice(0, before).concat(apps, games.slice(before)));
    }
    var free = 0;
    games.concat(apps).forEach(function (entry) {
        while (slots[free])
            free++;
        slots[free] = entry;
    });
    return trim(slots);
}

// Without the empty slots at the end, holes filled with null.
function trim(slots) {
    var end = slots.length;
    while (end > 0 && !slots[end - 1])
        end--;
    var out = [];
    for (var i = 0; i < end; i++)
        out.push(slots[i] || null);
    return out;
}

// What was at `from` and at `to` change places.
function swap(slots, from, to) {
    var out = slots.slice();
    var held = out[from] || null;
    out[from] = out[to] || null;
    out[to] = held;
    return trim(out);
}

// The icon at `from` into the folder at `to`; unchanged when that is no folder or the icon is one.
function file(slots, from, to) {
    var icon = slots[from], folder = slots[to];
    if (!icon || icon.folder !== undefined || !folder || folder.folder === undefined)
        return slots;
    var items = folder.items.slice();
    var free = 0;
    while (items[free])
        free++;
    items[free] = icon;
    var out = slots.slice();
    out[from] = null;
    out[to] = {
        folder: folder.folder,
        color: folder.color,
        items: trim(items)
    };
    return trim(out);
}

// The icon at `at` of the folder at `folderAt` back on the grid, in the first free slot.
function unfile(slots, folderAt, at) {
    var folder = slots[folderAt];
    if (!folder || folder.folder === undefined || !folder.items[at])
        return slots;
    var items = folder.items.slice();
    var icon = items[at];
    items[at] = null;
    var out = slots.slice();
    out[folderAt] = {
        folder: folder.folder,
        color: folder.color,
        items: trim(items)
    };
    var free = 0;
    while (out[free])
        free++;
    out[free] = icon;
    return trim(out);
}

function withFolder(slots, at, name, color) {
    var out = slots.slice();
    out[at] = {
        folder: name,
        color: color,
        items: []
    };
    return trim(out);
}

// A folder's icons go back on the grid, its own slot first.
function withoutFolder(slots, at) {
    var folder = slots[at];
    if (!folder || folder.folder === undefined)
        return slots;
    var out = slots.slice();
    out[at] = null;
    var free = at;
    folder.items.forEach(function (icon) {
        if (!icon)
            return;
        while (out[free])
            free++;
        out[free] = icon;
    });
    return trim(out);
}
