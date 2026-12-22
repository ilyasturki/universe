.pragma library

// A game's options wherever △ opens them, and the page each leads to.
var PAGES = {
    info: "pages/SoftwareInfoPage.qml",
    trophies: "pages/AchievementsPage.qml",
    settings: "pages/GameSettingsPage.qml",
    gallery: "pages/MediaGalleryPage.qml",
    journal: "pages/NewsPage.qml",
    log: "pages/PlayLogPage.qml",
    data: "pages/DataPage.qml",
    artwork: "pages/ArtworkPage.qml"
};

function options(game, playing) {
    var items = playing ? [
        { label: "Resume", act: "resume" },
        { label: "Quit Game", act: "close" }
    ] : [
        { label: "Start", act: "play" }
    ];
    if (game.updateAction)
        items.push({ label: "Update", act: "update" });
    items.push(
        { label: game.favorite ? "Remove from Favorites" : "Add to Favorites", act: "favourite", gap: true },
        { label: "Game Settings", act: "settings" },
        { label: "Saved Data Utility", act: "data" },
        { label: "Play Log", act: "log" },
        { label: "Journal", act: "journal" },
        { label: "Pictures and Videos", act: "gallery" }
    );
    if (game.achievementsTotal > 0 || game.achievementsNoted)
        items.push({ label: "Trophies", act: "trophies" });
    items.push(
        { label: "Artwork", act: "artwork" },
        { label: "Search on…", act: "search" },
        { label: "Remove from Library", act: "remove", gap: true },
        { label: "Information", act: "info" }
    );
    return items;
}
