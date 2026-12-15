# frozen_string_literal: true

# Build docs/, the GitHub Pages source, from the raw Wayback captures.
#
# Reads the manifests for each section, extracts each work's text from archive/raw/,
# converts it to Markdown with reverse_markdown, and writes:
#   docs/index.md             contents, with the scope and capture-date notes
#   docs/fiction/<slug>.md    one file per fiction work
#   docs/poetry/<slug>.md     one file per poetry page
#   docs/essays/<slug>.md     one file per essay (texts/essays)
#   docs/letters/<slug>.md    one file per letter (texts/letters)
#   docs/img/<name>           images the works reference
#
# Essays and letters are found in the rest manifest. An essay's publication details
# are on a separate data page in another section (for example litcrit/lc.aspx), which
# links to the essay. The build finds that page by its links, not by its section.
#
# Run from the repo root:
#   bundle exec ruby tools/build.rb

require "fileutils"
require "json"
require "nokogiri"
require "reverse_markdown"
require "uri"

ROOT = File.expand_path("..", __dir__)
ARCHIVE_DIR = File.join(ROOT, "archive")
RAW_DIR = File.join(ARCHIVE_DIR, "raw")
IMG_RAW_DIR = File.join(RAW_DIR, "img")
DOCS_DIR = File.join(ROOT, "docs")
DOCS_IMG_DIR = File.join(DOCS_DIR, "img")
CAPTURES_PATH = File.join(ARCHIVE_DIR, "captures.tsv")

SNAPSHOT = "20261206083101"

# Light/dark toggle, placed at the top of every generated page. The script is
# docs/assets/js/theme.js and the styles are in docs/assets/css/archive.css.
# Both are loaded from the page, so the theme's own stylesheet is left alone.
# Favicon: an inline SVG holding the octopus emoji (U+1F419), so no image file is needed.
FAVICON_LINK = %q(<link rel="icon" href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 100 100'%3E%3Ctext y='.9em' font-size='90'%3E%F0%9F%90%99%3C/text%3E%3C/svg%3E">)

THEME_SNIPPET = [
  FAVICON_LINK,
  %q(<link rel="stylesheet" href="{{ '/assets/css/archive.css' | relative_url }}">),
  %q(<script src="{{ '/assets/js/theme.js' | relative_url }}"></script>),
  %q(<button type="button" class="theme-toggle" data-theme-toggle>Switch to dark mode</button>)
].join("\n")

# scope => section heading on the index page
SECTIONS = {
  "fiction" => "Fiction",
  "poetry" => "Poetry",
  "essays" => "Essays",
  "letters" => "Letters"
}.freeze

# scope => where its work URLs come from. Essays and letters are in the rest manifest,
# filtered by path. Letters have an upper-case duplicate of each URL, so those scopes
# keep one URL per path, preferring the one whose capture is on disk.
SCOPE_SOURCES = {
  "fiction" => { manifest: "fiction" },
  "poetry" => { manifest: "poetry" },
  "essays" => { manifest: "rest", prefix: "/writings/texts/essays/", dedupe: true },
  "letters" => { manifest: "rest", prefix: "/writings/texts/letters/", dedupe: true }
}.freeze

PARA = ""       # paragraph break marker, replaced after conversion
# Writings sections not yet built. Move each one into SECTIONS once its
# pages are crawled, converted, and checked. Keep the list in site order.
DEFERRED_SECTIONS = %w[
  amatjour derleth drawings favorites manuscripts
  quotes readings science sources travel
].freeze

SPACER = "PixelClear" # spacer GIF used for paragraph indents in prose pages
# Tags that survive into the Markdown. Anything else is unwrapped to its contents.
KEEP_TAGS = %w[b i em strong br img].freeze

def load_captures
  captures = {}
  return captures unless File.exist?(CAPTURES_PATH)

  File.readlines(CAPTURES_PATH, chomp: true).each do |line|
    url, stamp = line.split("\t", 2)
    captures[url] = stamp if url && stamp
  end
  captures
end

# https://www.hplovecraft.com/writings/texts/fiction/ds.aspx -> writings__texts__fiction__ds
def stem_for(url)
  URI(url).path.sub(%r{\A/}, "").sub(/\.(aspx|html?)\z/, "").gsub("/", "__")
end

# 20260731011737 -> 2026-07-31
def capture_date(stamp)
  "#{stamp[0, 4]}-#{stamp[4, 2]}-#{stamp[6, 2]}"
end

# '"The Doom That Came to Sarnath" by H. P. Lovecraft' -> [title, author]
def split_title(raw)
  text = raw.to_s.gsub(/\s+/, " ").strip
  title, author = if (m = text.match(/\A(.*?)\s+by\s+(.+)\z/))
                    [m[1], m[2]]
                  else
                    [text, nil]
                  end

  # Drop an attribution prefix such as H.P. Lovecraft's, so only the work's title remains.
  title = title.sub(/\AH\.\s?P\.\s+Lovecraft[’']s\s+/, "")
  # Strip quotation marks only when they wrap the whole title, so inner quotes survive.
  title = title.sub(/\A"(.*)"\z/, '\1')
  # Use curly apostrophes throughout titles, to match the rest of the site.
  title = title.tr("'", "’")
  [title, author]
end

# The main text sits in the largest table cell. Layout cells hold navigation.
def content_node(doc)
  cells = doc.css("td[valign]")
  cells = doc.css("td") if cells.empty?
  cells.max_by { |cell| cell.text.strip.length }
end

# Copy a referenced image into docs/img/ and return its new name, or nil.
def copy_image(src, page_url)
  path = URI.join(page_url, src).path
  stem = path.sub(%r{\A/}, "").gsub("/", "__")
  raw = File.join(IMG_RAW_DIR, stem)
  return nil unless File.exist?(raw)

  FileUtils.mkdir_p(DOCS_IMG_DIR)
  FileUtils.cp(raw, File.join(DOCS_IMG_DIR, stem))
  stem
rescue URI::Error
  nil
end

# Clean the content node in place so reverse_markdown sees only prose or
# verse markup. mode is :prose or :verse.
def prepare!(node, page_url, mode, warnings)
  node.css("script, style, noscript").each(&:remove)
  node.xpath(".//comment()").each(&:remove)

  # Collapse hand-wrapped source whitespace. Verse line breaks come from <br>,
  # so they survive the collapse.
  node.xpath(".//text()").each do |text|
    text.content = text.content.gsub(/\s+/, " ")
  end

  node.css("img").each do |img|
    src = img["src"].to_s
    if src.include?(SPACER)
      marker = mode == :prose ? PARA : ""
      img.replace(Nokogiri::XML::Text.new(marker, node.document))
    else
      name = copy_image(src, page_url)
      if name
        img["src"] = "../img/#{name}"
      else
        warnings << "image not saved, dropped: #{src}"
        img.remove
      end
    end
  end

  # Prose: <br> is just a soft line end in these pages; paragraphs come from spacers.
  node.css("br").each { |br| br.replace(Nokogiri::XML::Text.new(" ", node.document)) } if mode == :prose

  # Unwrap layout, font, link and table markup so only inline formatting remains.
  node.xpath(".//*").each do |el|
    next if KEEP_TAGS.include?(el.name)

    el.children.each { |child| el.add_previous_sibling(child) }
    el.remove
  end
end

def tidy(markdown, mode)
  text = markdown.gsub(PARA, "\n\n")
  text = text.gsub(/^[ \t]+$/, "")          # blank lines that held only spaces
  text = text.gsub(/(?<=\S) {2,}(?=\S)/, " ") # collapse runs of spaces inside lines
  text = text.gsub(/^[ \t]+/, "") # source indentation carries no meaning here
  text.gsub(/\n{3,}/, "\n\n").strip
end

MONTHS = %w[January February March April May June July August September October November December].freeze

# The first entry in a work's "Publication History" list, as "Venue, Month Year".
# The information page lists the first publication first. Returns nil if it can't be read.
def first_publication(info_html)
  doc = Nokogiri::HTML(info_html)
  heading = doc.xpath("//h3[contains(normalize-space(.), 'Publication History')]").first
  return nil unless heading

  item = heading.xpath("following::ul[1]/li[1]").first
  return nil unless item

  text = item.text.gsub(/\s+/, " ").strip
  venue = item.at_xpath("./i")&.text&.strip
  venue ||= text.split(/[.(]/, 2).first.to_s.split(/[,:]/).first.to_s.strip

  month_year = text.match(/(#{MONTHS.join("|")})\W{0,3}\s*(1[89]\d\d|20\d\d)/)
  date = if month_year
           "#{month_year[1]} #{month_year[2]}"
         else
           text[/\b(1[89]\d\d|20\d\d)\b/]
         end

  short = [venue, date].reject { |part| part.nil? || part.empty? }.join(", ")
  return nil if short.empty?

  # short: "Weird Tales, April 1929" for the work page. full: the citation as the original lists it.
  { short: short, full: text }
end

# The URLs listed for one scope, from its manifest, filtered by path prefix when the scope has one.
def work_urls(scope)
  spec = SCOPE_SOURCES.fetch(scope)
  urls = File.readlines(File.join(ARCHIVE_DIR, "manifest-#{spec[:manifest]}.txt"), chomp: true)
             .select { |u| u.end_with?(".aspx") }
  urls = urls.select { |u| URI(u).path.start_with?(spec[:prefix]) } if spec[:prefix]
  return urls unless spec[:dedupe]

  # One URL per path. Prefer the one whose capture is on disk, then the lower-case one.
  urls.group_by { |u| URI(u).path.downcase }.map do |_path, group|
    group.max_by do |u|
      on_disk = File.exist?(File.join(RAW_DIR, "#{stem_for(u)}.html")) ? 1 : 0
      [on_disk, URI(u).path == URI(u).path.downcase ? 1 : 0]
    end
  end.sort
end

# Lower-case stem => raw file, so a URL can be matched to its capture whatever its case.
def raw_stems
  Dir.glob(File.join(RAW_DIR, "*.html")).to_h { |file| [File.basename(file, ".html").downcase, file] }
end

# Essay and letter texts => the page that links to them and holds their Publication History.
# Returns { "/writings/texts/essays/lc.aspx" => { url:, file: } }, keyed by lower-case path.
def publication_links(page_urls)
  base_for = page_urls.to_h { |u| [stem_for(u).downcase, u] }
  links = {}
  Dir.glob(File.join(RAW_DIR, "writings__*.html")).each do |file|
    stem = File.basename(file, ".html")
    next if stem.start_with?("writings__texts__")

    base = base_for[stem.downcase]
    next unless base

    doc = Nokogiri::HTML(File.read(file, encoding: "UTF-8"))
    doc.css("a[href]").each do |a|
      target = URI.join(base, a["href"].to_s.strip) rescue nil
      next unless target

      key = target.path.to_s.downcase
      next unless key.start_with?("/writings/texts/essays/", "/writings/texts/letters/")

      links[key] ||= { url: base, file: file }
    end
  end
  links
end

# The page that holds a work's publication details: its url and raw file, or nil.
# Essays and letters use the page that links to them. Fiction and poetry sit beside the
# text: /writings/texts/fiction/x.aspx -> /writings/fiction/x.aspx.
def publication_source(scope, url)
  if %w[essays letters].include?(scope)
    link = PUBLICATION_LINKS[URI(url).path.downcase]
    return [link[:url], link[:file]] if link
  end

  info_url = url.sub("/writings/texts/", "/writings/")
  [info_url, RAW_STEMS[stem_for(info_url).downcase]]
end

def convert_work(scope, url, captures, warnings)
  stem = stem_for(url)
  raw_file = File.join(RAW_DIR, "#{stem}.html")
  unless File.exist?(raw_file)
    warnings << "raw file missing: #{stem}.html (#{url})"
    return nil
  end

  doc = Nokogiri::HTML(File.read(raw_file, encoding: "UTF-8"))
  title, author = split_title(doc.at("title")&.text)
  node = content_node(doc)
  if node.nil?
    warnings << "no content cell: #{url}"
    return nil
  end

  mode = scope == "poetry" ? :verse : :prose
  prepare!(node, url, mode, warnings)
  body = tidy(ReverseMarkdown.convert(node.inner_html, unknown_tags: :bypass, github_flavored: true), mode)
  warnings << "short body (#{body.length} chars): #{url}" if body.length < 200

  stamp = captures.fetch(url, SNAPSHOT)
  slug = stem.sub("writings__texts__#{scope}__", "")

  info_url, info_file = publication_source(scope, url)
  first_published = nil
  first_citation = nil
  if info_file && File.exist?(info_file)
    publication = first_publication(File.read(info_file, encoding: "UTF-8"))
    if publication
      first_published = publication[:short]
      first_citation = publication[:full]
    else
      warnings << "no first publication found: #{info_url}"
    end
  else
    warnings << "information page not captured: #{info_url}"
  end

  {
    scope: scope,
    slug: slug,
    title: title,
    author: author,
    url: url,
    info_url: info_url,
    stamp: stamp,
    first_published: first_published,
    first_citation: first_citation,
    body: body
  }
end

def write_work(work)
  dir = File.join(DOCS_DIR, work[:scope])
  FileUtils.mkdir_p(dir)

  front = {
    "title" => work[:title],
    "author" => work[:author],
    "section" => SECTIONS.fetch(work[:scope]),
    "source" => work[:url],
    "capture" => work[:stamp],
    "capture_date" => capture_date(work[:stamp])
  }.compact

  lines = ["---"]
  front.each { |key, value| lines << "#{key}: #{JSON.generate(value)}" }
  lines << "---"
  lines << ""
  lines << THEME_SNIPPET
  lines << ""
  lines << "# #{work[:title]}"
  lines << ""
  lines << "*by #{work[:author]}*" if work[:author]
  lines << "*First published: #{work[:first_citation]}*" if work[:first_citation]
  lines << ""
  lines << "> **Original source:** [hplovecraft.com](#{work[:url]}), the author's own site, now offline. " \
           "[Publication details](#{work[:info_url]}). This copy was captured from the Internet Archive."
  lines << ""
  lines << work[:body]
  lines << ""
  lines << "---"
  lines << ""
  lines << "This text was captured from the Wayback Machine (Internet Archive), capture dated " \
           "#{capture_date(work[:stamp])}. The original site, hplovecraft.com, was collected and published " \
           "by Donovan K. Loucks, whose decades of archival work made this copy possible. Many thanks to him."
  lines << ""

  File.write(File.join(dir, "#{work[:slug]}.md"), lines.join("\n"))
end

# The status sentence on the index: which sections are included, and which are deferred.
def status_line
  names = SECTIONS.values.map(&:downcase)
  included = names.size > 1 ? "#{names[0..-2].join(", ")} and #{names.last}" : names.first
  text = "Currently included: #{included}."
  return text if DEFERRED_SECTIONS.empty?

  "#{text} Not yet included: #{DEFERRED_SECTIONS.join(", ")}."
end

def write_index(works_by_scope)
  # Front matter makes GitHub Pages' Jekyll render this file to HTML.
  lines = ["---", 'title: "H. P. Lovecraft: Writings"', "---", ""]
  lines << THEME_SNIPPET
  lines << ""
  lines << "# H. P. Lovecraft: Writings"
  lines << ""
  lines << "An unofficial restoration of the writings section of hplovecraft.com, rebuilt from " \
           "Internet Archive (Wayback Machine) captures. The original site was compromised, almost " \
           "certainly using an exploit derived from [NemesIIS](https://nemesiis.org) by fuckheaded " \
           "cretins who hate beauty and art. This copy is text-first and styled minimally."
  lines << ""
  lines << "The snapshot requested was December 6, 2026. Where that capture has no copy of a page, " \
           "the nearest available capture is used. Each work shows the date of its capture."
  lines << ""
  lines << status_line
  lines << ""
  lines << "## About this restoration"
  lines << ""
  lines << "HPLovecraft-Unofficial is a temporary, emergency rescue operation begun on December 14, 2026, " \
           "performed by [Huge Success, LLC](https://hugesuccess.org), the makers of " \
           "[Podsothoth: A Lovecraft Book Club](https://podsothoth.club). We're all deeply indebted to " \
           "Donovan Loucks, the Shadow Over Usenet, and everyone else who maintained HPLovecraft.com for " \
           "many decades."
  lines << ""
  lines << "The source for this site is on GitHub: [hugesuccessllc/hplovecraft-unofficial]" \
           "(https://github.com/hugesuccessllc/hplovecraft-unofficial). Pull requests are welcome " \
           "if you notice errors in the text, titles, or citations."
  lines << ""

  SECTIONS.each do |scope, heading|
    works = works_by_scope.fetch(scope, []).sort_by { |w| w[:title].downcase }
    lines << "## #{heading}"
    lines << ""
    works.each do |w|
      # The citation sits in the title's tooltip, so the list stays short.
      link_title = w[:first_citation] ? " \"#{"First published: #{w[:first_citation]}".gsub('"', "&quot;")}\"" : ""
      line = "- [#{w[:title]}](#{scope}/#{w[:slug]}.html#{link_title}), captured #{capture_date(w[:stamp])}"
      line += " <sup>[original](#{w[:url]})</sup>"
      lines << line
    end
    lines << ""
  end

  File.write(File.join(DOCS_DIR, "index.md"), lines.join("\n"))
end

captures = load_captures
warnings = []

# Rebuild only what this script generates.
FileUtils.rm_rf(DOCS_IMG_DIR)
SECTIONS.each_key { |scope| FileUtils.rm_rf(File.join(DOCS_DIR, scope)) }
FileUtils.mkdir_p(DOCS_DIR)

RAW_STEMS = raw_stems
rest_urls = File.readlines(File.join(ARCHIVE_DIR, "manifest-rest.txt"), chomp: true).select { |u| u.end_with?(".aspx") }
PUBLICATION_LINKS = publication_links(rest_urls)

works_by_scope = {}
SECTIONS.each_key do |scope|
  urls = work_urls(scope)
  works_by_scope[scope] = []
  urls.each do |url|
    work = convert_work(scope, url, captures, warnings)
    next unless work

    write_work(work)
    works_by_scope[scope] << work
  end
  puts "[#{scope}] works written: #{works_by_scope[scope].size} of #{urls.size}"
end

write_index(works_by_scope)

puts "images copied: #{Dir.exist?(DOCS_IMG_DIR) ? Dir.children(DOCS_IMG_DIR).size : 0}"
puts "warnings: #{warnings.size}"
warnings.each { |w| puts "  - #{w}" }
