# Plan: Recover hplovecraft.com from the Wayback Machine as GitHub Pages

Goal: a static, text-first copy of the December archive snapshot of
https://www.hplovecraft.com/writings/ that can be published with GitHub Pages.
Styling is secondary; the text is the point.

## Ground rules (from the repo's CLAUDE.md)

- Git stays read-only for the agent. Commits, pushes and branch work are for the
  human operator. Phase 4 lists the commands to run.
- All reads and writes stay inside this repository, apart from the harness's own
  `/private/tmp/claude*` task output, which the operator has authorized.
- Tooling is Ruby 3.3. Gems are allowed, but only those declared in the repo's `Gemfile`,
  managed with Bundler. The operator reviews and installs them; agents never run
  `bundle install` or `gem install`.
- Declared gems: `nokogiri` (HTML parsing) and `reverse_markdown` (HTML to Markdown).
- No `brew`, `npm`, `pip`, `gem install` or similar. If something is missing, stop and ask.

## Open questions for the operator

1. **Publishing look.** Output is Markdown in `docs/`, which GitHub Pages renders through
   its Jekyll step. Confirm whether you want the default look, or a plain layout with
   Jekyll turned off.

## Scope and sequencing

- **First end-to-end pass and first publish: fiction and poetry only.** The goal is to prove
  the whole pipeline, from Wayback fetch through to a live GitHub Pages site.
- **Rest of the writings** (letters, essays, science, travel, and the other sections) come
  after that first publish works. The "rest" scope already exists in the crawler, so it is
  a separate, later run.

## Excluded from publication

- **"On the Creation of N-word [1912]"**, listed on the poetry index, excluded at the
  operator's decision. The entry has no link, so the crawler never fetches it. The build
  leaves it out of `docs/`, and the check confirms that no `docs/` file contains the
  poem's title. The raw index page holds the original title, and `archive/raw/` is
  gitignored, so it is never committed.

## Phases

Status: phases 1–3 are built and have run for fiction and poetry. Phase 4 passes on the
current output. Phase 5 is next.

### Phase 1: Discovery and fetch (`tools/wayback_fetch.rb`)
- Start from the texts index through Wayback's `id_` form, which returns the original
  HTML with no Wayback toolbar or rewritten links.
- Breadth-first crawl, limited to one scope per run: `fiction`, `poetry` (both run by
  default), or `rest` (later).
- `info` scope: one information page per fiction or poetry text (`/writings/fiction/x.aspx`,
  `/writings/poetry/pNNN.aspx`). These hold each work's Publication History, and are seeded
  from the manifests with no link-following.
- Where the December 6 snapshot has no copy of a page, Wayback serves the nearest capture.
  Each file's capture date is recorded in `archive/captures.tsv`.
- Politeness: one request per second, with retries for transient failures.
- Outputs per scope: `archive/manifest-<scope>.txt`, `archive/manifest-notes-<scope>.txt`,
  and `archive/fetch-log-<scope>.tsv`. Raw pages and images go to `archive/raw/` and
  `archive/raw/img/`, which are gitignored.

### Phase 2: Extract and render (`tools/build.rb`)
- Reads the manifests and each raw page. Takes the text from the largest content cell,
  drops navigation and layout markup, and uses Nokogiri to clean the markup.
- Prose pages use spacer images as paragraph breaks. Poetry pages keep their line breaks.
- `reverse_markdown` converts each work to Markdown. Each `.md` file gets front matter with
  the title, author, source URL, capture timestamp, and capture date.
- Writes `docs/fiction/<slug>.md`, `docs/poetry/<slug>.md`, `docs/index.md`, and
  `docs/img/` for the images the works reference.
- First publication: the first entry in each work's Publication History list, read from its
  `info` page and shown as "Venue, Month Year" under the byline. Anything the parser cannot
  read is reported as a warning.
- Each work's top has a source block linking to the original hplovecraft.com text and its
  publication-details page.

## Attribution

Every work credits its source at the top and bottom:
- **Top:** links to the original on hplovecraft.com, which is offline, and to its
  publication details. The link is there in case the site returns.
- **Bottom:** the text was captured from the Wayback Machine (Internet Archive), with the
  capture date. The original site was collected and published by Donovan K. Loucks, whose
  decades of archival work made the copy possible. The credit thanks him.

### Phase 3: Verify (`tools/check.rb`)
- Every work has a title and a non-empty body.
- Every internal link and image resolves to a file in `docs/`.
- No links point back to Wayback or hplovecraft.com, and no archive paths appear in the output.
- Work counts match the manifests.
- The excluded poem's title does not appear in `docs/`.

### Phase 4: Publish fiction and poetry (human operator)
The operator reviews `docs/`, then runs the git steps. Suggested sequence, to be confirmed:

```
git add .gitignore docs tools archive/manifest-*.txt archive/manifest-notes-*.txt archive/fetch-log-*.tsv archive/captures.tsv PLAN.md Gemfile Gemfile.lock
git commit -m "Restore fiction and poetry from Wayback snapshot"
gh repo create hugesuccessllc/hplovecraft-unofficial --public --source=. --remote=origin --push
```

Then in GitHub: Settings → Pages → Source: "Deploy from a branch", branch `main`, folder `/docs`.

### Phase 5: Rest of the writings (after Phase 4 is live)
- Run `tools/wayback_fetch.rb rest`, then extend `tools/build.rb` and `tools/check.rb` to
  cover the rest sections.
- Sample the rest pages first, since their layouts may not match fiction and poetry.
- Publish again once the rest is checked.

## Work split

Each phase is a good subagent task once its inputs exist. Each agent gets the ground rules
above in its prompt, reports counts and anomalies, and commits nothing.
