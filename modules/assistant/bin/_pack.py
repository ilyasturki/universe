import os
import re
from datetime import datetime

from hook import read_json

HISTORY_TURNS = 6
LINK_RE = re.compile(r"\[([^\]]+)\]\(https?://[^)\s]*\)")
PLATFORMS = {"windows": "PC", "linux": "PC"}


def day(stamp):
    return str(stamp or "")[:16].replace("T", " ")


def hours(seconds):
    minutes = int(seconds or 0) // 60
    return f"{minutes // 60} h {minutes % 60:02d}" if minutes >= 60 else f"{minutes} min"


def plain(text):
    return LINK_RE.sub(r"\1", str(text or ""))


def about_game(game):
    facts: list[str] = [str(game["year"])] if game.get("year") else []
    platform = str(game.get("platform") or "")
    facts += [str(PLATFORMS.get(platform, platform))] if platform else []
    facts += [", ".join(game["genres"])] if game.get("genres") else []
    facts += [f"by {', '.join(game['developers'])}"] if game.get("developers") else []
    return f"Game: {game.get('title') or game.get('id')}" + (f" ({'; '.join(facts)})" if facts else "")


def about_play(play):
    count = int(play.get("sessions") or 0)
    line = f"Played {hours(play.get('total_s'))}" + (f" over {count} session{'s' * (count > 1)}" if count else "")
    if play.get("first_played"):
        line += f", first on {day(play['first_played'])}, last on {day(play.get('last_played'))}"
    if play.get("session_started_at"):
        line += f". The session running now began {hours(play.get('session_s'))} ago"
    return line + "."


def about_memory(memory):
    entities = memory.get("entities") or {}
    lines = [plain(memory.get("synopsis"))]
    lines += [f"{name.capitalize()}: {', '.join(entities[name])}" for name in ("characters", "places", "bosses") if entities.get(name)]
    return "What the play journal remembers of this playthrough:\n" + "\n".join(x for x in lines if x)


def about_journal(entries):
    blocks = [
        f"{day(e.get('started_at'))}: {e.get('title') or ''}\n{plain(e.get('text'))}" + (f"\nNext: {e['next_up']}" if e.get("next_up") else "") for e in entries
    ]
    return "The last sessions in the play journal, oldest first:\n\n" + "\n\n".join(blocks)


def about_achievements(a):
    def row(x, extra=""):
        return f"- {x.get('name')}" + (f": {x['description']}" if x.get("description") else "") + extra

    lines = [f"Achievements: {a.get('unlocked')} of {a.get('total')}."]
    if a.get("earned"):
        lines += ["Last earned:", *(row(x, f" ({day(x.get('unlocked_at'))})") for x in a["earned"])]
    if a.get("next"):
        lines += ["Still locked, the most common first:", *(row(x) for x in a["next"])]
    return "\n".join(lines)


def about_saves(saves):
    blocks = [
        f"{os.path.basename(s['path'])}, written {day(s.get('modified_at'))}" + (", its start only" if s.get("cut") else "") + f":\n```\n{s['text']}\n```"
        for s in saves
    ]
    return "The game's save, as it is on the disk:\n\n" + "\n\n".join(blocks)


def about_unread_save(save):
    return (
        f"The game's last save, {os.path.basename(save['path'])}, written {day(save.get('modified_at'))}, is in a form that cannot be read here."
        " When the player asks for a level, a count or an item and you take it from the journal, say in a few words that it comes from there."
        " For any other question, where to go next included, leave the save, the journal and how old they are out of the answer."
    )


def about_history(turns):
    return "Asked earlier in this session:\n\n" + "\n\n".join(f"Q: {t['question']}\nA: {t['answer']}" for t in turns[-HISTORY_TURNS:])


def journal_memory(game_id):
    root = os.path.dirname(os.environ.get("MODULE_DATA_DIR", "").rstrip("/"))
    memory = read_json(os.path.join(root, "journal", "memory", f"{game_id}.json")) if root else None
    return memory if isinstance(memory, dict) else None


def build(pack, picture, web_search):
    """The text sent, and which parts it holds. A part the pack lacks is left out."""
    parts = [
        ("game", pack.get("game"), about_game),
        ("play", pack.get("play"), about_play),
        ("memory", journal_memory((pack.get("game") or {}).get("id")), about_memory),
        ("journal", pack.get("journal"), about_journal),
        ("achievements", pack.get("achievements"), about_achievements),
        ("save", pack.get("saves"), about_saves),
        ("history", pack.get("history"), about_history),
    ]
    held = [(name, tell(value)) for name, value, tell in parts if value]
    blocks = [f"It is {datetime.now().strftime('%Y-%m-%d %H:%M')}. What Universe, the player's game library, knows:", *(text for _, text in held)]
    if pack.get("unread_save"):
        blocks.append(about_unread_save(pack["unread_save"]))
    if picture:
        blocks.append(
            "The picture is the player's screen right now. Read where they are and what they face from it first: the notes above are older, and the player may have moved on since."
        )
    if web_search:
        blocks.append(
            "Answer at once from what is above and what you know of the game. Where the player is, what they have done and where to go next are never on the web: do not search for them."
            " Search only for a precise fact you do not know, or one that changes, such as an update: once, and from what the search gives, without opening its pages."
            " Link a page in the sentence that rests on it, never in a list of sources at the end: the player sees that list already."
        )
    blocks.append(f"The player asks: {pack['question']}")
    return "\n\n".join(blocks), [name for name, _ in held] + (["picture"] if picture else [])
