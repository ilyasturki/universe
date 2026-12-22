.pragma library

// Settings' sections in order: the Settings column of the cross, and what the searches index. `page`: a section that is one page.
var list = [
    { id: "search", label: "Search Settings", icon: "search", detail: "Finds any setting by name" },
    { id: "sources", label: "Store Settings", icon: "cloud", detail: "Accounts and game sources" },
    { id: "updates", label: "System Update", icon: "refresh", detail: "Universe, its components and your games" },
    { id: "controllers", label: "Accessory Settings", icon: "pad", page: "pages/ControllersPage.qml", detail: "Controllers and their buttons" },
    { id: "launch", label: "Game Settings", icon: "pad", detail: "How every game is started" },
    { id: "runners", label: "Emulator Settings", icon: "chip", detail: "Emulators and Proton" },
    { id: "modules", label: "Feature Settings", icon: "puzzle", detail: "Recording, journal and more" },
    { id: "artwork", label: "Artwork Settings", icon: "camera", detail: "Covers and backgrounds" },
    { id: "themes", label: "Theme Settings", icon: "wave", detail: "Look, wave and colour" },
    { id: "accessibility", label: "Accessibility Settings", icon: "user", detail: "Text, contrast and motion" },
    { id: "network", label: "Network Settings", icon: "globe", detail: "Wi-Fi and connection test" },
    { id: "bluetooth", label: "Bluetooth Accessories", icon: "bluetooth", detail: "Pairs headsets and controllers" },
    { id: "sound", label: "Sound Settings", icon: "sound", detail: "Audio output and volume" },
    { id: "performance", label: "Power Settings", icon: "info", detail: "Brightness, refresh, power limit and fan" },
    { id: "storage", label: "Storage Settings", icon: "disk", page: "pages/StoragePage.qml", detail: "Space taken by your games" },
    { id: "security", label: "Security Settings", icon: "lock", detail: "PIN" },
    { id: "doctor", label: "System Check", icon: "check", detail: "Finds what stops a game from running" },
    { id: "about", label: "System Information", icon: "info", detail: "Version and credits" }
];

var aliases = { components: "runners" };

// The sections `api.system` leaves: under Steam's Game Mode sound is Steam's, Performance needs a control, Network and
// Bluetooth need a Wi-Fi card and an adapter.
function shown(system) {
    return list.filter(function (s) {
        return !(s.id === "sound" && system.steam) && !(s.id === "performance" && system.controls.length === 0) && !(s.id === "network" && !system.network) && !(s.id === "bluetooth" && !system.bluetooth);
    });
}

function entries(system) {
    return shown(system).map(function (s) {
        return { key: s.id, icon: s.icon, badge: s.id === "search" ? "" : "wrench", title: s.label, desc: s.detail, act: "section", section: s.id, page: s.page || "", first: s.id === "themes" };
    });
}

function forSearch(system) {
    return shown(system).map(function (s) {
        return { id: s.id, label: s.label, icon: s.icon };
    });
}
