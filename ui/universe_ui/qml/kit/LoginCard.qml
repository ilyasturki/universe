import QtQuick

// A source's sign-in link as a QR code, the URL and the flow's status, shown while `api.screens.login` runs for `source`; or an
// add-on's source and picture. The look draws them: `addonPicture`, the code while `coded`, and `scanLine` while `scans`.
Item {
    id: card
    objectName: "loginCard"

    property string source: ""
    // An add-on's { url, picture }, shown in place of the sign-in.
    property var link: null
    readonly property var login: api.screens.login
    readonly property string url: link ? link.url : login.url
    readonly property string picture: link ? link.picture : ""
    readonly property bool coded: url !== ""
    readonly property bool scans: coded || !link
    readonly property string scanText: link ? "Scan to read its source on your phone" : "Scan to sign in on your phone"
    property real qrSize: 0

    visible: link ? coded || picture !== "" : source !== "" && login.source === source && (coded || login.status !== "")

    Accessible.role: Accessible.Pane
    Accessible.name: link ? (coded ? "Source link" : "Picture") : "Sign-in link"
    Accessible.description: [link ? "" : login.status, url].filter(Boolean).join(". ")

    // A picture as tall as the code, never wider than what the code and a line of text as wide leave of the card.
    function pictureWidth(pad) {
        return picture === "" ? 0 : Math.max(0, Math.min(Math.round(qrSize * 16 / 9), width - pad * 2 - (coded ? 2 * (qrSize + pad) : 0)));
    }
}
