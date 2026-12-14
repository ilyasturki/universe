.pragma library

// The text sizes a look offers, as `api.theme.textSizes` names them.
var sizes = [
    { id: "normal", label: "Normal" },
    { id: "large", label: "Large" },
    { id: "larger", label: "Larger" }
];

function labels() {
    return sizes.map(function (s) {
        return s.label;
    });
}

function sizeLabel(id) {
    return (sizes.filter(function (s) {
        return s.id === id;
    })[0] || sizes[0]).label;
}

function sizeId(label) {
    return (sizes.filter(function (s) {
        return s.label === label;
    })[0] || sizes[0]).id;
}

var TEXT_DETAIL = "How big the text is on every screen of this look.";
var CONTRAST_DETAIL = "Brighter text and stronger edges for every screen of this look.";
