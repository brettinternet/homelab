# /// script
# dependencies = ["plexapi==4.18.0", "pyyaml==6.0.3"]
# ///
"""Apply a Plex change plan. Dry run unless --apply. Run via `task plex:plan` / `task plex:apply`.

Plan YAML (ids are ratingKeys from `task plex:inventory`); every section is optional and idempotent:

  rematch:            # re-match to the library's agent; uses the top candidate, or the pinned guid
    10165: {title: Ronaldo, year: 2015}
    56304: {title: Star Wars Episode VII, guid: "plex://movie/5d7769a9594b2b001e6a6b7e"}
  titles:             # sets and locks title, sort title drops a leading The/A/An
    9419: Brother Bear
  remove_genres:
    71536: [";"]
  content_ratings:
    10326: TV-G
  labels:             # add labels (existing labels are kept)
    christmas: [9549, 10090]
  delete_collections: [61017]   # media is untouched
  smart_collections:  # created, or filters updated if it exists
    - library: Movies
      title: Kids Christmas
      filters: {and: [{label: christmas}, {label: kids}]}
      sort: titleSort
      visible: [recommended, home, shared]  # optional, the full set of places the hub shows:
      # recommended = library Recommended tab, home = owner's Home, shared = every other user's Home
      content_rating: G   # optional; rating-restricted users can't see unrated collections at all
"""

import re
import sys
from collections import defaultdict

import yaml
from plexapi.exceptions import NotFound
from plexapi.server import PlexServer

VISIBILITY = {"recommended": "promotedToRecommended", "home": "promotedToOwnHome", "shared": "promotedToSharedHome"}

if len(sys.argv) not in (2, 3) or (len(sys.argv) == 3 and sys.argv[2] != "--apply"):
    sys.exit("Usage: apply.py <plan.yaml> [--apply]")

with open(sys.argv[1]) as plan_file:
    plan = yaml.safe_load(plan_file) or {}
apply = len(sys.argv) == 3
plex = PlexServer()


def int_keys(mapping):
    return {int(k): v for k, v in (mapping or {}).items()}


def rating_key(item):
    return int(item.ratingKey)


def name(item):
    return f"{item.title} ({item.year})" if getattr(item, "year", None) else item.title


def fetch(ids):
    # One request per item: a multi-id fetch mixing libraries reports the wrong librarySectionID.
    try:
        return [plex.fetchItem(int(i)) for i in ids]
    except NotFound as e:
        sys.exit(f"Not found: {e}")


rematch = int_keys(plan.get("rematch"))
for item in fetch(rematch):
    hint = rematch[rating_key(item)] or {}
    candidates = item.matches(title=hint.get("title"), year=hint.get("year"))
    if "guid" in hint:
        candidates = [c for c in candidates if c.guid == hint["guid"]]
    if not candidates:
        sys.exit(f"No match candidates for {name(item)} [{item.ratingKey}]")
    top = candidates[0]
    if item.guid == top.guid:
        continue
    print(f"rematch {name(item)} [{item.guid}] -> {top.name} ({top.year}) [{top.guid}]")
    if apply:
        item.fixMatch(top)

titles = int_keys(plan.get("titles"))
for item in fetch(titles):
    title = titles[rating_key(item)]
    if item.title != title:
        print(f"~ title {item.title!r} -> {title!r}")
        if apply:
            item.editTitle(title).editSortTitle(re.sub(r"^(The|A|An) ", "", title))

remove_genres = int_keys(plan.get("remove_genres"))
for item in fetch(remove_genres):
    genres = [g.tag for g in item.genres if g.tag in remove_genres[rating_key(item)]]
    if genres:
        print(f"- genre {genres}: {name(item)}")
        if apply:
            item.removeGenre(genres)

content_ratings = int_keys(plan.get("content_ratings"))
for item in fetch(content_ratings):
    rating = content_ratings[rating_key(item)]
    if item.contentRating != rating:
        print(f"~ rating {item.contentRating} -> {rating}: {name(item)}")
        if apply:
            item.editContentRating(rating)

for label, ids in plan.get("labels", {}).items():
    by_section = defaultdict(list)
    for item in fetch(ids):
        if label.casefold() not in [t.tag.casefold() for t in item.labels]:  # Plex capitalizes tags
            by_section[item.librarySectionID].append(item)
    for section_id, items in by_section.items():
        print(f"+ label {label} ({len(items)}): " + ", ".join(sorted(map(name, items))))
        if apply:
            plex.library.sectionByID(section_id).batchMultiEdits(items).addLabel(label).saveMultiEdits()

delete_collections = {int(key) for key in plan.get("delete_collections", [])}
for key in delete_collections:
    try:
        collection = plex.fetchItem(int(key))
    except NotFound:
        continue  # already deleted
    print(f"- collection {collection.title} ({collection.childCount} items)")
    if apply:
        collection.delete()

for spec in plan.get("smart_collections", []):
    section = plex.library.section(spec["library"])
    libtype = spec.get("libtype", section.TYPE)
    try:
        existing = section.collection(spec["title"])
    except NotFound:
        existing = None
    if existing and rating_key(existing) in delete_collections:
        existing = None
    if existing and not existing.smart:
        sys.exit(f"{spec['title']} is a manual collection; add it to delete_collections first")
    print(f"{'~' if existing else '+'} smart collection {spec['library']}/{spec['title']}: {spec['filters']}")
    if apply:
        if existing:
            existing.updateFilters(libtype=libtype, sort=spec.get("sort"), filters=spec["filters"])
        else:
            existing = section.createCollection(
                spec["title"], smart=True, libtype=libtype, sort=spec.get("sort"), filters=spec["filters"]
            )
    rating = spec.get("content_rating")
    if rating and (not existing or existing.contentRating != rating):
        print(f"~ rating {spec['library']}/{spec['title']}: {rating}")
        if apply:
            existing.editContentRating(rating)
    if "visible" in spec:
        unknown = set(spec["visible"]) - set(VISIBILITY)
        if unknown:
            sys.exit(f"Unknown visible keys for {spec['title']}: {sorted(unknown)}")
        want = {k: k in spec["visible"] for k in VISIBILITY}
        hub = existing.visibility() if existing else None
        if not hub or want != {k: getattr(hub, attr) for k, attr in VISIBILITY.items()}:
            print(f"~ visible {spec['library']}/{spec['title']}: {spec['visible']}")
            if apply:
                hub.updateVisibility(**want)

if apply:
    for spec in plan.get("smart_collections", []):
        count = len(plex.library.section(spec["library"]).collection(spec["title"]).items())
        print(f"= {spec['library']}/{spec['title']}: {count} items")
else:
    print("\nDry run. Re-run with --apply to make these changes.")
