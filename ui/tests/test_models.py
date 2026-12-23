from uitest import record, until

from universe_ui.models import (
    Game,
    GameAnchor,
    HomeRowGames,
    LibraryGames,
    RecentFirstGames,
    RecentGames,
    SearchGames,
    SortedGames,
    sort_title,
)


def titles(proxy):
    return [proxy.get(i).title for i in range(proxy.count)]


def test_sort_title_drops_leading_article(app):
    assert sort_title("The Witcher 3") == "Witcher 3"
    assert sort_title("A Hat in Time") == "Hat in Time"
    assert sort_title("An Untitled Story") == "Untitled Story"
    assert sort_title("Theatrhythm") == "Theatrhythm"
    assert sort_title("The") == "The"
    assert Game({"title": "The Witcher 3"}, None).sortTitle == "Witcher 3"
    assert Game({"title": "The Witcher 3", "sort_title": "Witcher"}, None).sortTitle == "Witcher"


def test_library_excludes_hidden_and_groups_by_source(api):
    games = api.allGames
    assert games.count == 8
    assert games.byId("cyberpunk-2077") is None
    collections = api.collections
    assert [collections.get(i).name for i in range(collections.count)] == ["Nintendo Switch", "Nintendo Wii", "Windows"]
    assert [collections.get(i).shortName for i in range(collections.count)] == ["switch", "wii", "windows"]
    assert [collections.get(i).games.count for i in range(collections.count)] == [1, 1, 6]
    assert games.byId("dishonored").collections.get(0).shortName == "windows"


def test_recent_games(api):
    recent = RecentGames()
    recent.setSourceModel(api.allGames)
    assert recent.count == 7
    assert titles(recent)[:3] == ["The Technomancer", "Batman: Arkham Origins", "Mini Metro"], "a game just added sits among the played by its arrival"
    assert "Mirror's Edge" not in titles(recent), "never played, no date added"
    recent.playingId = api.allGames.byId("mirrors-edge").id
    assert titles(recent)[:2] == ["Mirror's Edge", "The Technomancer"] and recent.count == 8
    recent.playingId = "dead-cells"
    assert titles(recent)[:3] == ["Dead Cells", "Mirror's Edge", "The Technomancer"] and recent.count == 8, "an ended game stays ahead"
    reordered = record(recent.layoutChanged)
    recent.playingId = ""
    assert titles(recent)[0] == "Dead Cells" and not reordered, "a session's end changes no layout, which a view takes for a reset"


def test_anchor_follows_the_game_across_a_reorder(api):
    recent = RecentGames()
    recent.setSourceModel(api.allGames)
    anchor = GameAnchor()
    anchor.model = recent
    moves = []

    def follow(index):
        moves.append(index)
        anchor.index = index

    anchor.moved.connect(follow)
    anchor.index = 3
    assert anchor.game.id == "dead-cells"
    anchor.hold("mirrors-edge")
    assert moves == [] and anchor.game.id == "dead-cells", "not in the rows yet: held until it shows up"
    recent.playingId = "mirrors-edge"
    until(lambda: moves == [0])
    assert anchor.game.id == "mirrors-edge"
    anchor.hold("dead-cells")
    assert moves == [0, 4] and anchor.game.id == "dead-cells"
    recent.playingId = "control"
    until(lambda: moves == [0, 4, 5])
    assert anchor.game.id == "dead-cells"
    anchor.hold("no-such-game")
    anchor.index = 3
    recent.playingId = "lego-batman"
    until(lambda: moves == [0, 4, 5, 4], "the cursor's move re-holds")
    assert anchor.game.id == "batman-arkham-origins", "the cursor's move re-holds"
    library = LibraryGames()
    library.setSourceModel(api.allGames)
    anchor.model = library
    anchor.index = 0
    assert anchor.game.id == "the-technomancer"
    library.setSourceModel(api.collections.get(0).games)
    until(lambda: anchor.game is library.get(0), "a reset is another list: the row stands")
    assert moves == [0, 4, 5, 4, 6]


def test_sorted(api):
    by_release = SortedGames()
    by_release.setSourceModel(api.allGames)
    by_release.sortRoleName = "releaseYear"
    by_release.descending = True
    assert by_release.get(0).title == "Control"
    assert titles(by_release)[-2:] == ["LEGO Batman: The Videogame", "Mirror's Edge"], "a tie reads A to Z"


def test_the_home_row_leads_with_the_recent_games_then_the_newest_releases(api):
    recent = RecentGames()
    recent.setSourceModel(api.allGames)
    row = HomeRowGames()
    row.setSourceModel(api.allGames)
    assert titles(row)[: recent.count] == titles(recent) and row.count == api.allGames.count
    by_release = SortedGames()
    by_release.setSourceModel(api.allGames)
    by_release.sortRoleName = "releaseYear"
    by_release.descending = True
    assert titles(row)[recent.count :] == [t for t in titles(by_release) if t not in titles(recent)], "the rest follow by release, A to Z in a year"
    row.limit = 3
    assert titles(row) == titles(recent)[:3]
    row.limit = recent.count + 1
    assert titles(row) == [*titles(recent), "Mirror's Edge"], "the newest release not played fills what is left"
    row.limit = 12
    assert row.count == api.allGames.count


def test_the_library_holds_every_game_in_homes_order_the_never_played_last_by_title(api, fake):
    recent = RecentGames()
    recent.setSourceModel(api.allGames)
    shelf = RecentFirstGames()
    shelf.setSourceModel(api.allGames)
    assert shelf.count == api.allGames.count
    assert titles(shelf)[: recent.count] == titles(recent)
    assert titles(shelf)[recent.count :] == ["Mirror's Edge"]
    shelf.playingId = "mirrors-edge"
    assert titles(shelf)[0] == "Mirror's Edge"
    api.allGames.byId("control").favorite = True
    assert fake.game("control")["favorite"] is True
    assert titles(shelf)[: recent.count + 1] == ["Mirror's Edge", *titles(recent)], "a heart leaves the order as it was"


def test_search(api):
    matches = SearchGames()
    matches.setSourceModel(api.allGames)
    matches.query = "METRO"
    assert titles(matches) == ["Mini Metro"]
    matches.query = ""
    assert matches.count == 8


def test_library_sort_modes(api):
    library = LibraryGames()
    library.setSourceModel(api.allGames)
    library.sortMode = 0
    assert set(titles(library)[-2:]) == {"Mirror's Edge", "Batman: Arkham Origins"}
    assert library.get(0).title == "The Technomancer"
    library.sortMode = 1
    assert titles(library) == sorted(titles(library), key=lambda t: sort_title(t).casefold())
    library.sortMode = 2
    assert library.get(0).title == "The Technomancer"


def test_a_game_that_changes_moves_alone_in_a_sorted_list(api, fake):
    shelf = SortedGames()
    shelf.setSourceModel(api.allGames)
    shelf.sortRoleName = "title"
    order = titles(shelf)
    told = {name: record(getattr(shelf, name)) for name in ("modelReset", "layoutChanged", "rowsRemoved", "rowsInserted", "dataChanged")}
    fake.libraryChanged.emit(["control"])
    assert not any(told.values()), "read again and nothing new: no view is told"
    api.allGames.byId("control").favorite = True
    assert [name for name, seen in told.items() if seen] == ["dataChanged"] and titles(shelf) == order
    fake.set("control", "hidden", "true")
    fake.libraryChanged.emit(["control"])
    assert "Control" not in titles(shelf) and shelf.count == len(order) - 1
    fake.set("control", "hidden", "false")
    fake.libraryChanged.emit(["control"])
    assert titles(shelf) == order


def test_the_groups_follow_the_games_and_tell_only_a_change(api, fake):
    groups = {g["key"]: g for g in api.gameGroups}
    assert groups["favourites"]["count"] == len(api.gamesOf("favourites")) == sum(g.favorite for g in api.allGames.games())
    for collection in api.collections.objects():
        key = f"platform:{collection.id}"
        assert api.gamesOf(key) == collection.games.games() and groups[key]["games"] == api.gamesOf(key)[:4]
    assert api.gamesOf("no-such-group") == []
    told = record(api.gameGroupsChanged)
    fake.libraryChanged.emit(["control"])
    assert not told
    control = api.allGames.byId("control")
    assert not control.favorite
    control.favorite = True
    assert told and control in api.gamesOf("favourites")
