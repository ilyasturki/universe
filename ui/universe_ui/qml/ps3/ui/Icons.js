.pragma library

// The cross's icons on a 100-unit box, filled; a path with `odd` cuts its inner shapes out.
var paths = {
    "user": { d: "M29 30a21 21 0 1 0 42 0a21 21 0 1 0 -42 0zM8 94c0-27 19-39 42-39s42 12 42 39z" },
    "users": { d: "M18 34a16 16 0 1 0 32 0a16 16 0 1 0 -32 0zM4 86c0-21 13-31 30-31s30 10 30 31zM60 28a13 13 0 1 0 26 0a13 13 0 1 0 -26 0zM68 80c0-16-4-26-11-31c4-2 10-4 16-4c14 0 25 9 25 27v8z" },
    "tools": { size: 0.92, d: "M34 22c0-9 5-13 12-13h8c7 0 12 4 12 13v6h-9v-7c0-3-2-4-4-4h-6c-2 0-4 1-4 4v7h-9zM8 34c0-4 3-7 7-7h70c4 0 7 3 7 7v17H62v-6h-9v6h-6v-6h-9v6H8zM8 57h30v6h9v-6h6v6h9v-6h30v26c0 4-3 7-7 7H15c-4 0-7-3-7-7z" },
    "camera": { odd: true, d: "M30 26l7-12h26l7 12h16c5 0 8 3 8 8v46c0 5-3 8-8 8H14c-5 0-8-3-8-8V34c0-5 3-8 8-8zM30 55a20 20 0 1 0 40 0a20 20 0 1 0 -40 0zM39 55a11 11 0 1 0 22 0a11 11 0 1 0 -22 0z" },
    "film": { odd: true, d: "M2 18h96v64H2zM6 24v9h9v-9zM6 41v8h9v-8zM6 57v8h9v-8zM6 73v5h9v-5zM85 24v9h9v-9zM85 41v8h9v-8zM85 57v8h9v-8zM85 73v5h9v-5zM22 26v21h56V26zM22 54v20h56V54z" },
    "pad": { d: "M27 17c9 0 11 6 18 6h10c7 0 9-6 18-6 17 0 25 36 25 55 0 14-7 18-13 13-8-7-13-20-23-20H38c-10 0-15 13-23 20-6 5-13 1-13-13 0-19 8-55 25-55z" },
    "bag": { odd: true, d: "M32 30v-6c0-24 36-24 36 0v6h16l6 60c0 4-3 6-7 6H17c-4 0-7-2-7-6l6-60zM40 30h20v-6c0-13-20-13-20 0z" },
    "globe": { odd: true, size: 0.76, d: "M4 50a46 46 0 1 0 92 0a46 46 0 1 0 -92 0zM46 13c-8 5-13 14-15 23H17c6-12 17-20 29-23zM54 13c12 3 23 11 29 23H69c-2-9-7-18-15-23zM50 14c6 5 10 13 12 22H38c2-9 6-17 12-22zM14 44h16c-1 6-1 8 0 14H14c-1-5-1-9 0-14zM38 44h24c1 5 1 9 0 14H38c-1-5-1-9 0-14zM70 44h16c1 5 1 9 0 14H70c1-6 1-8 0-14zM17 66h14c2 9 7 17 15 22-12-3-23-11-29-22zM38 66h24c-2 9-6 16-12 21-6-5-10-12-12-21zM69 66h14c-6 11-17 19-29 22 8-5 13-13 15-22z" },
    "news": { odd: true, d: "M8 14h70v66c0 3 2 6 5 6H16c-5 0-8-3-8-8zM82 28h10v52c0 3-2 6-5 6s-5-3-5-6zM18 26v16h50V26zM18 50v7h22v-7zM46 50v7h22v-7zM18 64v7h22v-7zM46 64v7h22v-7z" },
    "folder": { d: "M6 22c0-5 3-8 8-8h22c4 0 6 2 8 5l3 5h39c5 0 8 3 8 8v48c0 5-3 8-8 8H14c-5 0-8-3-8-8z" },
    "cup": { odd: true, d: "M27 8h46v7h19c2 22-9 33-23 34-3 6-8 10-13 12v14h13l5 7v10H26V82l5-7h13V61c-5-2-10-6-13-12C17 48 6 37 8 15h19zM15 22c0 10 5 17 12 19-1-5-1-11-1-19zM74 22c0 8 0 14-1 19 7-2 12-9 12-19z" },
    "medal": { odd: true, d: "M22 4h20l10 22-13 6zM78 4H58L48 26l13 6zM22 62a28 28 0 1 0 56 0a28 28 0 1 0 -56 0zM50 45l5 11 12 1-9 8 3 12-11-6-11 6 3-12-9-8 12-1z" },
    "chart": { d: "M10 56h20v36H10zM40 30h20v62H40zM70 10h20v82H70z" },
    "search": { odd: true, d: "M42 6a36 36 0 0 1 29 57l23 23-10 10-23-23A36 36 0 1 1 42 6zM19 42a23 23 0 1 0 46 0a23 23 0 1 0 -46 0z" },
    "wrench": { d: "M94 25L77 42l-16-3-3-16L75 6C60 0 43 9 41 26c-1 5 0 10 1 14L9 73c-6 6-6 13 0 18s13 5 18 0l33-33c18 6 37-6 36-24 0-3-1-6-2-9z" },
    "power": { d: "M44 6h12v46H44zM31 14l6 11a29 29 0 1 0 26 0l6-11a42 42 0 1 1-38 0z" },
    "down": { d: "M38 8h24v36h20L50 78 18 44h20zM12 82h76v12H12z" },
    "lock": { odd: true, d: "M28 44V30c0-30 44-30 44 0v14h8v48H20V44zM40 44h20V30c0-14-20-14-20 0zM46 71a8 8 0 1 1 8 0v10h-8z" },
    "clip": { odd: true, d: "M6 20h88v60H6zM38 34v32l28-16z" },
    "play": { d: "M20 8l70 42-70 42z" },
    "pause": { d: "M24 12h18v76H24zM58 12h18v76H58z" },
    "stop": { d: "M18 18h64v64H18z" },
    "info": { odd: true, d: "M5 50a45 45 0 1 0 90 0a45 45 0 1 0 -90 0zM43 41h14v35H43zM41 25a9 9 0 1 0 18 0a9 9 0 1 0 -18 0z" },
    "disk": { odd: true, d: "M14 14h72l8 46v26H6V60zM7 64v16h86V64zM70 72a5 5 0 1 0 10 0a5 5 0 1 0 -10 0z" },
    "wifi": { d: "M50 88L36 72c8-8 20-8 28 0zM22 57c16-15 40-15 56 0l-9 10c-11-10-27-10-38 0zM6 39c25-24 63-24 88 0l-9 10c-20-19-50-19-70 0z" },
    "cable": { d: "M30 8h10v14h20V8h10v14h8v24c0 14-10 24-22 26v20H44V72C32 70 22 60 22 46V22h8z" },
    "bluetooth": { d: "M45 4l30 24-19 22 19 22-30 24V60L28 76l-8-8 21-18-21-18 8-8 17 16zM54 22v18l8-9zM54 60v18l8-9z" },
    "sliders": { d: "M8 20h40v-8h12v8h32v10H60v8H48v-8H8zM8 45h14v-8h12v8h58v10H34v8H22v-8H8zM8 70h46v-8h12v8h26v10H66v8H54v-8H8z" },
    "mute": { d: "M8 34h18L50 12v76L26 66H8zM60 38l6-6 11 12 11-12 6 6-11 12 11 12-6 6-11-12-11 12-6-6 11-12z" },
    "sound": { d: "M8 34h18L50 12v76L26 66H8zM60 33c10 9 10 25 0 34l-6-7c6-6 6-14 0-20zM70 20c18 16 18 44 0 60l-6-7c13-12 13-34 0-46z" },
    "screen": { odd: true, d: "M4 14h92v60H4zM11 21v46h78V21zM34 80h32v8H34z" },
    "palette": { odd: true, d: "M50 6c26 0 46 17 46 40 0 12-9 20-20 18l-9-2c-7-1-11 4-9 11l2 7c2 9-4 14-12 14C24 94 4 74 4 50S24 6 50 6zM18 46a8 8 0 1 0 16 0a8 8 0 1 0 -16 0zM34 24a8 8 0 1 0 16 0a8 8 0 1 0 -16 0zM60 26a8 8 0 1 0 16 0a8 8 0 1 0 -16 0z" },
    "wave": { d: "M4 62c14-24 28-30 46-18s28 8 46-18v16C82 66 66 70 48 58S20 52 4 78z" },
    "clock": { odd: true, d: "M4 50a46 46 0 1 0 92 0a46 46 0 1 0 -92 0zM12 50a38 38 0 1 0 76 0a38 38 0 1 0 -76 0zM45 24h10v24l18 10-5 9-23-13z" },
    "book": { odd: true, d: "M50 18c-12-9-28-10-44-5v66c16-5 32-4 44 5 12-9 28-10 44-5V13c-16-5-32-4-44 5zM46 26v47c-9-4-20-6-32-4V21c12-2 23 0 32 5zM54 26c9-5 20-7 32-5v48c-12-2-23 0-32 4z" },
    "bell": { d: "M50 6c5 0 8 3 8 8 14 4 20 15 20 30v18l10 14H12l10-14V44c0-15 6-26 20-30 0-5 3-8 8-8zM38 82h24a12 12 0 0 1-24 0z" },
    "puzzle": { d: "M12 30h22c-6-12 0-20 10-20s16 8 10 20h22v22c12-6 20 0 20 10s-8 16-20 10v20H12V72c12 6 20 0 20-10s-8-16-20-10z" },
    "chip": { odd: true, d: "M24 24h52v52H24zM36 36v28h28V36zM32 6h8v14h-8zM60 6h8v14h-8zM32 80h8v14h-8zM60 80h8v14h-8zM6 32h14v8H6zM6 60h14v8H6zM80 32h14v8H80zM80 60h14v8H80z" },
    "cloud": { d: "M26 80c-12 0-22-9-22-20s8-19 18-20c2-14 14-24 28-24 13 0 24 8 28 20 11 0 18 10 18 21 0 13-10 23-22 23z" },
    "plus": { d: "M41 10h18v31h31v18H59v31H41V59H10V41h31z" },
    "refresh": { d: "M50 10c14 0 26 7 33 18l9-6-2 30-27-12 9-6c-5-7-13-11-22-11-15 0-27 12-27 27s12 27 27 27c9 0 17-4 22-11l11 8c-7 10-20 16-33 16-22 0-40-18-40-40s18-40 40-40z" },
    "trash": { d: "M34 6h32v10h22v10H12V16h22zM18 32h64l-5 62H23zM36 42l2 42h7l-1-42zM57 42l-1 42h7l2-42z" },
    "link": { d: "M40 62l-6-6 22-22 6 6zM30 46l8 8-10 10c-6 6 2 14 8 8l10-10 8 8-10 10c-18 16-40-6-24-24zM54 36l-8-8 10-10c18-16 40 6 24 24L70 52l-8-8 10-10c6-6-2-14-8-8z" },
    "heart": { d: "M50 90C18 68 6 52 6 34c0-13 10-23 23-23 9 0 17 5 21 13 4-8 12-13 21-13 13 0 23 10 23 23 0 18-12 34-44 56z" },
    "eyeoff": { d: "M14 8l78 78-7 7-15-15c-6 2-13 4-20 4C25 82 10 66 2 50c4-9 10-17 18-23L7 15zM50 18c25 0 40 16 48 32-3 7-8 14-14 19L68 53a18 18 0 0 0-21-21L35 20c5-1 10-2 15-2z" },
    "shot": { odd: true, d: "M6 24h20V10h48v14h20v66H6zM30 56a20 20 0 1 0 40 0a20 20 0 1 0 -40 0z" },
    "keyboard": { odd: true, d: "M4 24h92v52H4zM12 34v8h8v-8zM26 34v8h8v-8zM40 34v8h8v-8zM54 34v8h8v-8zM68 34v8h20v-8zM12 48v8h14v-8zM32 48v8h8v-8zM46 48v8h8v-8zM60 48v8h8v-8zM74 48v8h14v-8zM26 62v8h48v-8z" },
    "star": { d: "M50 6l13 28 31 4-23 21 6 31-27-15-27 15 6-31L6 38l31-4z" },
    "list": { d: "M10 18h14v12H10zM32 18h58v12H32zM10 44h14v12H10zM32 44h58v12H32zM10 70h14v12H10zM32 70h58v12H32z" },
    "check": { d: "M8 52l14-14 18 18 40-40 14 14-54 54z" },
    "back": { d: "M62 8L20 50l42 42 12-12-30-30 30-30z" },
    "caret": { d: "M80 8L12 50l68 42z" }
};

// What the kit and the core name their glyphs, in the cross's own.
var aliases = {
    "gear": "tools", "settings": "tools", "gamepad": "pad", "controller": "pad", "trophy": "cup", "store": "bag", "library": "folder",
    "capture": "shot", "screenshot": "shot", "video": "clip", "recording": "clip", "photo": "camera", "download": "down", "storage": "disk",
    "network": "globe", "account": "user", "runner": "chip", "source": "cloud", "module": "puzzle", "session": "clock", "journal": "book",
    "ring": "power", "restart": "refresh", "exit": "back", "eye-off": "eyeoff", "favourite": "heart", "update": "down", "uninstall": "trash",
    "bolt": "info", "display": "screen", "audio": "sound", "appearance": "palette", "themes": "palette", "stats": "chart", "add": "plus"
};

function of(name) {
    return paths[name] || paths[aliases[name]] || null;
}
