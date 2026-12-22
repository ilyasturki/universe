.pragma library
.import "Months.js" as Months

// Theme Settings' wave. The first choice of each is the console's own.
var choices = [
    { key: "ps3Wave", prop: "waveStyle", label: "Wave", values: ["original", "classic"], labels: ["Original", "Classic"], detail: "Classic is the wave before the sparkles." },
    { key: "ps3Colour", prop: "waveColour", label: "Color", values: Months.names.map(function (_, i) { return i; }), labels: Months.names, detail: "Original follows the month and the hour." },
    { key: "ps3Brightness", prop: "waveBrightness", label: "Brightness", values: [0, 1, 2, 3, 4, 5], labels: ["Normal", "-1", "-2", "-3", "-4", "-5"], detail: "" },
    { key: "ps3DayNight", prop: "waveDayNight", label: "Day and Night", values: ["console", "clock", "day", "night"], labels: ["As the console", "By the clock", "Always day", "Always night"], detail: "" },
    { key: "ps3Speed", prop: "waveSpeed", label: "Speed", values: [1, 0.5, 2], labels: ["Normal", "Slow", "Fast"], detail: "" },
    { key: "ps3Amount", prop: "waveAmount", label: "Amount", values: [1, 0.6, 1.5], labels: ["Normal", "Faint", "Full"], detail: "" }
];
var switches = [
    { key: "ps3Sparkles", prop: "waveSparkles", label: "Sparkles", normal: true, detail: "" },
    { key: "ps3WaveStill", prop: "waveStill", label: "Still Wave", normal: false, detail: "One frame, without motion." }
];
