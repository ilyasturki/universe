.pragma library

// A group's rows from `divider` on are its advanced ones, each folded card under a heading of its own (`dividers`).
function ruleAt(g, k) {
    if (g.dividers !== undefined && g.dividers.length > 0) {
        var d = g.dividers.filter(function(d) { return d.at === k; })[0];
        return d ? d.label : "";
    }
    return g.divider !== undefined && g.divider >= 0 && k === g.divider ? "Advanced" : "";
}

// A group's title opens a sub-section (`part`); an Advanced rule is a caption inside one.
function grouped(groups, rows, make) {
    var out = [];
    groups.forEach(function(g) {
        if (g.title)
            out.push({ heading: true, part: true, label: g.title, display: g.meta || "", changed: g.changed === true });
        g.rows.forEach(function(i, k) {
            var rule = ruleAt(g, k);
            if (rule !== "")
                out.push({ heading: true, label: rule, display: "" });
            var r = make(rows[i], i, g);
            if (r.key === "advanced")
                r.icon = "settings";
            out.push(r);
        });
    });
    return out;
}

// The rows cut at their sub-section headings: [{ label, detail, changed, rows }]; rows ahead of the first heading go under `first`.
function parts(model, first) {
    var out = [];
    model.forEach(function(r) {
        if (r.heading && r.part) {
            out.push({ label: r.label, detail: r.display || "", changed: r.changed === true, rows: [] });
            return;
        }
        if (out.length === 0)
            out.push({ label: first, detail: "", changed: false, rows: [] });
        out[out.length - 1].rows.push(r);
    });
    return out.length > 0 ? out : [{ label: first, detail: "", changed: false, rows: [] }];
}

// A map's add row: one sheet asks the name and the value together.
// `all` (allGames below) on a game's map that reaches other games: the pair typed, then which games it is for.
function addEntry(shell, row, apply, all) {
    shell.promptPair({ title: row.label.replace(/…$/, ""), labels: row.fields }, function(name, value) {
        if (name === null)
            return;
        if (!all) {
            apply(name, value);
            return;
        }
        shell.pick({ title: name, choices: [all.here, all.label], index: 0, alt: all.label }, function(i, toAll) {
            if (i >= 0)
                (toAll || i === 1 ? all.apply : apply)(name, value);
        });
    });
}

// A game row's way to all the games it reaches: "All Nintendo Wii games", or in title case where the look writes so.
function allGames(row, apply, titled) {
    if (!row || !row.reach)
        return null;
    var words = ("All " + row.reach).split(" ").map(function(w) {
        return !titled || w === "and" ? w : w.charAt(0).toUpperCase() + w.slice(1);
    });
    return { label: words.join(" "), here: titled ? "This Game" : "This game", apply: apply };
}

// A row's value changed the way its type asks: a list, the keyboard, a folder. `place`: where
// the list opens, as the look's `pick` takes it; `closed` is called as it goes; `all` as in `addEntry`.
function edit(shell, row, apply, all, place, closed) {
    var choices = row.choices || [];
    var alt = all ? all.label : "";
    var settle = function(v) {
        if (v === null)
            return;
        if (!all) {
            apply(v);
            return;
        }
        shell.pick({ title: row.label, choices: [all.here, alt], index: 0, alt: alt, at: place.at }, function(i, toAll) {
            if (i >= 0)
                (toAll || i === 1 ? all.apply : apply)(v);
        });
    };
    if (row.type === "enum" || ((row.type === "int" || row.type === "string") && choices.length > 0)) {
        var opts = choices.map(String);
        if (row.type !== "enum")
            opts.push("Type a value…");
        shell.pick(Object.assign({ title: row.label, choices: opts, icons: row.icons || [], index: opts.indexOf(String(row.value)), alt: alt }, place), function(i, toAll) {
            if (closed)
                closed();
            if (i < 0)
                return;
            if (i < choices.length) {
                shell.play("select");
                (toAll ? all.apply : apply)(choices[i]);
                return;
            }
            shell.prompt({ title: row.label, value: row.value, numeric: row.type === "int", secret: row.secret === true, max: row.type === "int" ? 64 : 4000 }, function(v) {
                if (v !== null && toAll)
                    all.apply(v);
                else
                    settle(v);
            });
        });
    } else if (row.type === "path")
        shell.browse({ title: row.label, path: row.value, files: /(_path|_file|file|exe)$/.test(String(row.key || "")) }, settle);
    else
        shell.prompt({ title: row.label, value: row.value, numeric: row.type === "int", secret: row.secret === true, max: row.type === "int" ? 64 : 4000 }, settle);
}

// The first row after `index` that is not a heading, else the first row folded under an Advanced heading above:
// where the cursor goes once the Advanced row opens.
function firstAfter(model, index) {
    for (var i = index + 1; i < model.length; i++)
        if (!model[i].heading)
            return i;
    for (i = 1; i < model.length; i++)
        if (model[i - 1].heading && model[i - 1].label === "Advanced" && !model[i].heading)
            return i;
    return index;
}

// The row whose form index is `formIndex`, or -1.
function rowOf(model, formIndex) {
    for (var i = 0; i < model.length; i++)
        if (model[i].form === formIndex)
            return i;
    return -1;
}
