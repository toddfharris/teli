# Teli

Beli, but for pop culture. Rank every TV show, movie, and album you've seen or
heard against each other by answering head-to-head comparisons, and get an
ordered list with derived 0–10 scores.

Native SwiftUI + SwiftData, iOS 18+, entirely local — no account, no backend.

## Running it

```bash
open Teli.xcodeproj
```

Then ⌘R. Or from the command line:

```bash
xcodebuild -project Teli.xcodeproj -scheme Teli -sdk iphonesimulator -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
```

### TMDB key

TV and movie search needs a free API key from
[themoviedb.org](https://www.themoviedb.org) → Settings → API. Paste it into
Teli's Settings tab; it's kept in the keychain. Album search uses MusicBrainz and
needs no key. Anything the catalogues don't have can be added by hand from the
Add tab's toolbar button.

## Bulk import

Add tab → ⋯ → **Import a list**. Paste titles (or pick a `.csv`/`.txt` file),
Teli matches them against the catalogue, you review the matches, then it walks you
through them.

The parser handles what people actually paste: one title per line, numbered lists,
bullets, `Title (2002)`, `Title [2002]`, `Title 2002`, and Letterboxd or IMDb CSV
exports with quoted fields. Duplicates collapse case-insensitively, keeping
whichever copy knows the year.

Matching is graded — exact, likely, check this, no match. Confident matches are
pre-selected; anything weaker is flagged, and tapping a row lets you pick a
different match or leave the title out. Titles already in your rankings are
detected and skipped rather than duplicated.

### Bucketing and placing are separate steps

This is the important bit for a large backlog. A total order genuinely costs
~n·log(n) comparisons — 200 shows is over a thousand questions, which nobody is
doing in one sitting. So the two halves are split:

- **Quick pass** — one tap per item: loved it, fine, didn't like it, or skip.
  200 items, 200 taps. Undo is available for mis-taps.
- **Placing** — comparisons that slot each entry into its bucket's order, reached
  from the banner on the Rankings tab. Each placement commits as it resolves, so
  you can stop any time and pick up later.

Unplaced entries appear in your list immediately with a mid-band score, which is
an honest summary of what's known: the bucket, but not the position yet.

## How ranking works

1. **Bucket it.** Loved it / It was fine / Didn't like it. This splits each list
   into three contiguous zones.
2. **Binary search inside that bucket.** "Which did you prefer?" Each answer
   halves the candidate window, so placing item #500 takes ~9 questions, not 500.
   There's a "too close to call" escape hatch and a cap on questions asked.
3. **Score is derived, never entered.** Rank position maps onto the bucket's
   band — loved 6.8–10.0, fine 3.4–6.7, disliked 0–3.3.

Two deliberate design choices worth knowing:

**Short lists don't get to use the full band.** With three ranked shows, claiming
a perfect 10.0 and a bare 6.8 isn't information you actually have. Scores start
clustered near the middle of the band and fan out toward the edges as the list
grows past ten entries. Your first loved show scores 8.4, not 10.0.

**Comparisons prefer the same genre.** Once a bucket holds eight or more entries
sharing a genre with what you're ranking, the comparison picker steers toward
them — comparing sitcoms to sitcoms rather than asking you to weigh *Chernobyl*
against *Nathan For You*. This is the gap in Beli's own system, which will still
ask you to compare a bakery to a steakhouse after you've rated fifteen bakeries.

The catch is that an off-centre pivot splits the search window unevenly and
therefore costs extra questions. Teli only snaps to a same-genre comparison when
the remaining question budget can still guarantee exact placement, and buys a
small allowance of extra questions to make that possible more often. Placement
accuracy is never traded for genre matching.

## Architecture

```
Teli/
  Models/       MediaItem, RankedEntry, ComparisonRecord, WatchlistItem, Taxonomy
  Ranking/      RankingSession (pure), ScoreCalculator (pure), RankingStore (SwiftData)
  Services/     TMDBClient, MusicBrainzClient, SearchCoordinator, SecretStore
  Views/        Rankings, Add/Search, RankFlow, EntryDetail, Watchlist, Settings
Tests/          Ranking-logic tests, runnable without Xcode
```

`RankingSession` and `ScoreCalculator` are deliberately pure Foundation — they
know about indices and counts, never about SwiftData or genres. That's what makes
the 33k-check test suite possible, and it's why `RankingStore` owns the invariants
instead:

1. Within a bucket, `rankInBucket` is exactly `0..<count`, no gaps.
2. Every score is whatever `ScoreCalculator` says for its rank.
3. Buckets stay contiguous in the global order.

### The comparison log

`ComparisonRecord` keeps every head-to-head answer forever, referenced by ID so it
survives deletions. The ranked list is only a *summary* of your opinions; the log
is the raw data. Keeping it means we can later recompute the whole ordering with a
pairwise model (Bradley–Terry or Elo) to smooth out inconsistent answers, detect
contradictions, run "refine my top 20" sessions, or rebuild a list from scratch —
all without re-asking you anything.

### Seasons

`MediaItem` already carries `parentItemID` and `seasonNumber`, and `MediaKind` has
a `tvSeason` case. Season-level ranking is therefore a UI and aggregation problem
rather than a migration — a season is just an item whose parent is its show.

## Tests

```bash
./Tests/run.sh
```

~33,700 checks covering exhaustive placement correctness (every bucket size up to
200 × every possible rank), comparison-count guarantees, tie handling, genre-pivot
convergence, score monotonicity, band containment, and cross-bucket ordering.

## Known issue: MusicBrainz can't rank canonical albums

MusicBrainz search returns a relevance score, not a popularity score, so every
exact title match comes back scored 100 and ordering among them is effectively
arbitrary. Searching "Sgt. Pepper's Lonely Hearts Club Band" returns 25 tribute
and covers albums; The Beatles' original is not among them.

`TitleMatcher` breaks such ties by earliest release date, which helps (a 1967
result beats a 2004 one) but can't conjure a record the API didn't return. TV and
movies are unaffected — TMDB's `popularity` is real signal and works well.

The fix is a music source that ranks by popularity. The iTunes Search API is
keyless, needs no OAuth, and returns the right album first for every case tested:

```bash
curl -s "https://itunes.apple.com/search?term=Sgt+Pepper&entity=album&limit=3"
```

That would be a drop-in replacement for `MusicBrainzClient` behind the existing
`SearchResult` abstraction.

## Roadmap

- **Next:** seasons, "refine my ranking" sessions, CSV import (Letterboxd/IMDb), export
- **Later:** recommendations (content-based from TMDB, then an LLM pass over your
  top and bottom entries), Spotify for richer music data and related-artist recs
- **Eventually:** sync, share cards, friends and taste-matching
