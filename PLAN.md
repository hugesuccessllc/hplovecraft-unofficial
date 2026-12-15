# Plan: Recover hplovecraft.com from the Wayback Machine as GitHub Pages

Goal: a static, text-first copy of the December archive snapshot of
https://www.hplovecraft.com/writings/ that can be published with GitHub Pages.
Styling is secondary; the text is the point.

## Ground rules (from the repo's CLAUDE.md)

- Git stays read-only for the agent. Commits, pushes and branch work are for the
  human operator. Phase 7 lists the commands to run.
- All reads and writes stay inside this repository. No `/tmp`, no home-directory files.
- Tooling is Ruby 3.3. Gems are allowed, but only those declared in the repo's `Gemfile`,
  managed with Bundler. The operator reviews and installs them; agents never run
  `bundle install` or `gem install`.
- Declared gems: `nokogiri` (HTML parsing) and `reverse_markdown` (HTML to Markdown).
- No `brew`, `npm`, `pip`, `gem install` or similar. If something is missing, stop and ask.

## Open questions for the operator

1. **Snapshot date.** Confirmed: the snapshot is `20261206083101`, December 6, 2026.
2. **Publishing folder.** Output goes to `docs/`, which GitHub Pages can serve from `main`
   with no extra configuration. Markdown files there are rendered by GitHub Pages' Jekyll
   step. Confirm whether you want the default look, or a plain layout with no Jekyll.
3. **Rights review.** Lovecraft died in 1937, and most of his fiction is public domain.
   Some material on the site may not be (later essays, other authors, commentary, photos).
   Phase 5 flags anything that is not clearly his before it ships.

## Excluded from publication

- **"On the Creation of N-word [1912]"**, listed on the poetry index, excluded at the
  operator's decision. The entry has no link, so the crawler never fetches it. The build
  step must leave it out of `docs/`, and the check step must confirm that no `docs/` file
  contains the poem's title. The raw index page holds the original title, and
  `archive/raw/` is gitignored, so it is never committed.

## Phases

### Phase 1: Discovery
- Fetch the writings index through Wayback with the `id_` flag. This returns the original
  HTML with no Wayback toolbar or rewritten links.
- Build a list of every in-site page under `/writings/` and any linked pages that hold
  text (letters, poems, essays). Save the list to `archive/manifest.txt`.

### Phase 2: Fetch
- Download each page to `archive/raw/` with `curl`, using the `id_` form of the Wayback URL.
- Be polite: about 1 request per second, with a retry limit. Record HTTP status per URL.
- Fetch images referenced by those pages into `archive/raw/img/`.
- Do not fetch the Google Fonts, Google Tag Manager or Ruffle assets. Those are not content.

### Phase 3: Extract (Ruby, Nokogiri)
- `tools/extract.rb` uses Nokogiri to pull the main content from each raw page: title, body,
  headings, paragraphs, and image references. Navigation, banners and ads are dropped.
- Output is one normalized record per page, saved as `archive/extracted/<slug>.html`
  (the cleaned body fragment) plus `archive/extracted/<slug>.json` (metadata).

### Phase 4: Render (Ruby, Nokogiri + reverse_markdown)
- `tools/build.rb` converts each cleaned fragment to Markdown with `reverse_markdown`
  and writes it into `docs/`:
  - one `.md` file per work, with a small YAML front matter block (title, source URL,
    snapshot date)
  - an index page (`docs/index.md`) listing everything by category
  - relative links only; every Wayback or hplovecraft.com URL is rewritten
  - images copied into `docs/img/`, referenced with relative paths
- Markdown is the source; GitHub Pages renders it. No hand-written HTML templates.
- Before writing, check the output with a Markdown review pass (headings, line breaks,
  and stray HTML that `reverse_markdown` could not convert).

### Phase 5: Verify and rights review
- `tools/check.rb` checks that every internal link resolves, no `web.archive.org` URL
  remains in the output, every image exists, and every page has a title and body.
- Spot-check word counts against the raw pages to catch dropped text.
- Produce `docs/RIGHTS-REVIEW.md` that lists each page with its author and publication
  status, and marks anything that needs a human decision.

### Phase 6: Subagent split
Each phase above is a good subagent task, because they are independent once their inputs exist:
- Agent A: Phases 1–2 (discovery and fetch). Needs only the network.
- Agent B: Phase 3 (extract). Needs the raw pages from Agent A.
- Agent C: Phase 4 (render). Needs the extracted records from Agent B.
- Agent D: Phase 5 (verify and rights review). Needs the output from Agent C.

Each subagent gets the ground rules above in its prompt. Each reports back with counts and
any anomalies, and nothing is committed by an agent.

### Phase 7: Publish (human operator)
The operator reviews `docs/`, then runs the git steps. Suggested sequence, to be confirmed:

```
git add docs tools archive PLAN.md
git commit -m "Restore hplovecraft.com writings from Wayback snapshot"
git remote add origin <github-url>
git push -u origin main
```

Then in GitHub: Settings → Pages → Source: "Deploy from a branch", branch `main`, folder `/docs`.

Consider whether `archive/` (raw HTML) should be committed. It is useful for provenance,
but it is large and not what the site serves. A `.gitignore` entry for it would be a
reasonable choice.
