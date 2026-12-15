# frozen_string_literal: true

# Verify docs/, the GitHub Pages source, after tools/build.rb has run.
#
# Checks:
#   - every work has front matter with a title, and a non-empty body
#   - every internal link and image resolves to a file in docs/
#   - no links point back to web.archive.org or hplovecraft.com
#   - no leftover archive paths (archive/, raw) appear in the output
#   - the work counts match the manifests for each section (fiction, poetry, essays, letters)
#   - the excluded poem's title does not appear anywhere in docs/
#
# Exits 1 if any check fails.
#
# Run from the repo root:
#   bundle exec ruby tools/check.rb

require "uri"

ROOT = File.expand_path("..", __dir__)
DOCS_DIR = File.join(ROOT, "docs")
ARCHIVE_DIR = File.join(ROOT, "archive")
SECTIONS = %w[fiction poetry essays letters drawings derleth favorites manuscripts quotes readings].freeze
# Which crawl manifest lists each section's works, and the path of a single-page section.
# Matches SCOPE_SOURCES in tools/build.rb.
SECTION_SOURCES = {
  "fiction" => { manifest: "fiction" },
  "poetry" => { manifest: "poetry" },
  "essays" => { manifest: "essays" },
  "letters" => { manifest: "letters" },
  "drawings" => { manifest: "pages", path: "/writings/drawings.aspx" },
  "derleth" => { manifest: "pages", path: "/writings/derleth.aspx" },
  "favorites" => { manifest: "pages", path: "/writings/favorites.aspx" },
  "manuscripts" => { manifest: "pages", path: "/writings/manuscripts.aspx" },
  "quotes" => { manifest: "pages", path: "/writings/quotes.aspx" },
  "readings" => { manifest: "pages", path: "/writings/readings.aspx" }
}.freeze
LINK_PATTERN = /\[[^\]]*\]\(([^)\s]+)\)/

# Fragment of the excluded poem's title. The full title is kept out of the repo on purpose.
EXCLUDED_FRAGMENT = "Creation of"
# The redacted form the operator approved for the index. Only this exact phrase is allowed there.
APPROVED_REDACTED_TITLE = "On the Creation of N----"

failures = []
passes = 0

def fail_check(failures, message)
  failures << message
end

markdown_files = Dir.glob(File.join(DOCS_DIR, "**", "*.md")).sort

# ---- Front matter and body ----
markdown_files.each do |path|
  rel = path.delete_prefix("#{DOCS_DIR}/")
  next if rel == "index.md"

  text = File.read(path, encoding: "UTF-8")
  front = text[/\A---\n(.*?)\n---\n/m, 1]
  if front.nil? || front !~ /^title: "/
    fail_check(failures, "missing front matter title: #{rel}")
    next
  end

  body = text.sub(/\A---\n.*?\n---\n/m, "").strip
  if body.length < 100
    fail_check(failures, "body under 100 chars: #{rel} (#{body.length})")
  end
end

# ---- Links and images ----
all_md = Dir.glob(File.join(DOCS_DIR, "**", "*.md"))
all_md.each do |path|
  rel = path.delete_prefix("#{DOCS_DIR}/")
  File.read(path, encoding: "UTF-8").scan(LINK_PATTERN).each do |(target)|
    if target =~ %r{\Ahttps?://}i || target.start_with?("mailto:")
      # Source links to the original writings are intended. Wayback links, and
      # hplovecraft.com links outside /writings/, are not.
      original = target.start_with?("https://www.hplovecraft.com/writings/")
      if target.include?("web.archive.org") || (target.include?("hplovecraft.com") && !original)
        fail_check(failures, "unexpected external link: #{rel} -> #{target}")
      end
      next
    end

    next if target.start_with?("#")

    file_part = target.split("#", 2).first
    local = File.expand_path(file_part, File.dirname(path))

    # Links to .html resolve to the .md file they are built from.
    if file_part.end_with?(".html")
      local = local.sub(/\.html\z/, ".md")
    end

    if File.exist?(local)
      passes += 1
    else
      fail_check(failures, "broken link in #{rel}: #{target}")
    end
  end
end

# ---- Leftover archive paths ----
Dir.glob(File.join(DOCS_DIR, "**", "*")).select { |p| File.file?(p) }.each do |path|
  next unless path.end_with?(".md", ".html", ".txt")

  rel = path.delete_prefix("#{DOCS_DIR}/")
  content = File.read(path, encoding: "UTF-8")
  if content.include?("archive/raw") || content.include?("web.archive.org")
    fail_check(failures, "leftover archive reference in #{rel}")
  end
end

# ---- Counts against manifests ----
SECTIONS.each do |section|
  spec = SECTION_SOURCES.fetch(section)
  urls = File.readlines(File.join(ARCHIVE_DIR, "manifest-#{spec[:manifest]}.txt"), chomp: true)
             .select { |u| u.end_with?(".aspx") }
  urls = urls.select { |u| URI(u).path == spec[:path] } if spec[:path]
  expected = urls.size
  built = Dir.glob(File.join(DOCS_DIR, section, "*.md")).size
  if built == expected
    passes += 1
  else
    fail_check(failures, "#{section}: built #{built} works, manifest lists #{expected}")
  end
end

# ---- Excluded poem ----
Dir.glob(File.join(DOCS_DIR, "**", "*")).select { |p| File.file?(p) }.each do |path|
  next unless path.end_with?(".md")

  content = File.read(path, encoding: "UTF-8")
  # The index names the poem in its redacted form, as the operator chose. Remove that exact
  # phrase before checking, so any other trace of the title still fails.
  content = content.gsub(APPROVED_REDACTED_TITLE, "") if path == File.join(DOCS_DIR, "index.md")

  if content.include?(EXCLUDED_FRAGMENT)
    fail_check(failures, "excluded poem text found in #{path.delete_prefix("#{DOCS_DIR}/")}")
  end
end

puts "works: #{markdown_files.size} markdown files, #{passes} link/count checks passed"
if failures.empty?
  puts "all checks passed"
else
  puts "#{failures.size} failure(s):"
  failures.each { |f| puts "  - #{f}" }
  exit 1
end
