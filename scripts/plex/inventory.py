# /// script
# dependencies = ["plexapi==4.18.0"]
# ///
"""Read-only snapshot of Plex movie/show libraries and collections. Run via `task plex:inventory`."""

import json
import sys
from collections import Counter

from plexapi.server import PlexServer


def tags(item, attr):
    return sorted(t.tag for t in getattr(item, attr, []) or [])


if len(sys.argv) != 2:
    sys.exit("Usage: inventory.py <output.json>")

plex = PlexServer()
snapshot = {"server": plex.friendlyName, "libraries": []}

for section in plex.library.sections():
    if section.type not in ("movie", "show"):
        continue
    items = [
        {
            "id": i.ratingKey,
            "title": i.title,
            "year": i.year,
            "guid": i.guid,
            "rating": i.contentRating,
            "genres": tags(i, "genres"),
            "labels": tags(i, "labels"),
            "collections": tags(i, "collections"),
        }
        for i in section.all()
    ]
    collections = [
        {
            "id": c.ratingKey,
            "title": c.title,
            "smart": c.smart,
            "count": c.childCount,
            "labels": tags(c, "labels"),
        }
        for c in section.collections()
    ]
    snapshot["libraries"].append(
        {"name": section.title, "type": section.type, "items": items, "collections": collections}
    )
    ratings = Counter(i["rating"] or "unrated" for i in items)
    print(f"{section.title} ({section.type}): {len(items)} items, {len(collections)} collections")
    print(f"  ratings: {dict(ratings.most_common())}")

with open(sys.argv[1], "w") as out:
    json.dump(snapshot, out, indent=1)
