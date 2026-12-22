.pragma library
.import "../../core/Format.js" as Format

// The cross's columns: each entry is what XColumn draws, its `act` what Cross does (theme.qml's run()).

function users(api, count) {
    var out = [{ key: "power", icon: "power", title: "Turn Off System", act: "power" }];
    if (api.lock.available)
        out.push({ key: "lock", icon: "lock", title: "Lock", act: "lock" });
    out.push({ key: "player", icon: "user", title: "Player", desc: Format.plural(api.allGames.count, "game", "games"), act: "stats", first: true });
    return out;
}

function picture(game) {
    var a = game.assets;
    return String(a.banner) !== "" ? a.banner : String(a.background) !== "" ? a.background : a.boxFront;
}

function hours(seconds) {
    if (!seconds || seconds <= 0)
        return "";
    if (seconds < 3600)
        return Math.max(1, Math.round(seconds / 60)) + " min";
    return Math.round(seconds / 3600) + " h";
}

function played(game, playingId) {
    if (game.id === playingId)
        return "Playing now";
    if (game.installing)
        return "Installing…";
    var when = game.lastPlayed && !isNaN(game.lastPlayed.getTime()) ? Format.lastPlayed(game.lastPlayed) : "";
    var time = hours(game.playTime);
    return [when, time].filter(function (t) {
        return t !== "";
    }).join("   ");
}

function gameEntry(game, playingId) {
    return { key: "game:" + game.id, id: game.id, gameId: game.id, icon: "pad", picture: picture(game), wide: true, title: game.title, desc: played(game, playingId), bar: game.installing ? 0.5 : undefined };
}

function game(games, playingId, total) {
    var out = [
        { key: "trophies", icon: "cup", title: "Trophy Collection", act: "trophies" },
        { key: "stats", icon: "chart", title: "Statistics", act: "stats" },
        { key: "library", icon: "folder", title: "All Games", desc: Format.plural(total, "game", "games"), act: "library" }
    ];
    if (games.length === 0)
        out.push({ key: "add", icon: "plus", title: "Add a game", desc: "A game file or a ROM folder on this machine", act: "add", first: true }, { key: "sources", icon: "cloud", title: "Add a store", desc: "Steam, GOG, Epic Games or itch.io", act: "section", section: "sources" });
    return out.concat(games.map(function (g, i) {
        var e = gameEntry(g, playingId);
        e.first = i === 0;
        return e;
    }));
}

function media(api, rows, kind) {
    var video = kind === "recording";
    var out = [{ key: "all", icon: video ? "film" : "camera", title: video ? "All Videos" : "All Pictures", act: "gallery", tab: kind, first: true }];
    var shown = rows.filter(function (r) {
        return r.kind === kind;
    }).slice(0, 30);
    return out.concat(shown.map(function (r) {
        var still = video || !r.thumb ? "" : api.screens.thumbs.url(r.thumb);
        return { key: r.key, icon: video ? "film" : "camera", get picture() { return video ? (api.screens.media.imageVersion, api.screens.media.image(r.session)) : still !== "" ? still : r.url; }, wide: true, title: r.gameTitle, desc: r.dateText + (r.durationText ? "   " + r.durationText : ""), act: "media", media: r };
    }));
}

function network(api) {
    return [
        { key: "store", icon: "bag", title: "Store", desc: "Your stores' catalogues", act: "store", first: true },
        { key: "downloads", icon: "down", title: "Downloads", act: "downloads" },
        { key: "add", icon: "plus", title: "Add a game", desc: "A game file or a ROM folder on this machine", act: "add" },
        { key: "journal", icon: "book", title: "Journal", act: "journal" },
        { key: "sources", icon: "cloud", title: "Add a store", desc: "Steam, GOG, Epic Games or itch.io", act: "section", section: "sources" }
    ];
}
