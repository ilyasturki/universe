from PySide6.QtCore import QObject, Slot

from .sources import qr_matrix


class Links(QObject):
    """A game's "Search on…" sites, and a link opened where the session can, else drawn as a QR code."""

    def __init__(self, client, parent=None):
        super().__init__(parent)
        self._client = client

    @Slot(str, result="QVariant")
    def sites(self, ident):
        return self._client.searchLinks(ident)

    @Slot(str, result=str)
    def open(self, url):
        """Where it opened: "browser", "steam", or "none" when nothing here shows it (the page then draws its QR code)."""
        return self._client.openUrl(url)["via"]

    @Slot(str, result="QVariant")
    def matrix(self, url):
        return qr_matrix(url) if url else []
