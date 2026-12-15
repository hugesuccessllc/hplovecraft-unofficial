# frozen_string_literal: true

# Crawl hplovecraft.com writings from one Wayback snapshot, one scope at a time.
#
# Scopes:
#   fiction   /writings/texts/fiction/                        (default)
#   poetry    /writings/texts/poetry/                         (default)
#   essays    /writings/texts/essays/                         (default)
#   letters   /writings/texts/letters/                        (default)
#   info      publication-details pages for the works above   (default)
#   sources   /writings/sources/, the book and edition catalogue
#   rest      everything else under /writings/                (deferred; not run yet)
#
# Run from the repo root:
#   bundle exec ruby tools/wayback_fetch.rb            # the default scopes
#   bundle exec ruby tools/wayback_fetch.rb essays     # one scope
#   bundle exec ruby tools/wayback_fetch.rb rest       # later
#
# Outputs per scope: archive/manifest-<scope>.txt, archive/manifest-notes-<scope>.txt,
# archive/fetch-log-<scope>.tsv. Shared across scopes: archive/raw/, archive/raw/img/,
# archive/captures.tsv.
#
# Uses the id_ (page) and im_ (image) Wayback URL forms, one request per second,
# and retries transient failures. Wayback serves the nearest capture when the
# snapshot has none for a page; the capture date is recorded for each file.
# Re-running reuses files already on disk.

require "net/http"
require "uri"
require "fileutils"
require "set"
require "nokogiri"

ROOT = File.expand_path("..", __dir__)
RAW_DIR = File.join(ROOT, "archive", "raw")
IMG_DIR = File.join(RAW_DIR, "img")
CAPTURES_PATH = File.join(ROOT, "archive", "captures.tsv")

SNAPSHOT = "20261206083101"
SITE_HOST = "www.hplovecraft.com"
IMAGE_EXTENSIONS = %w[.jpg .jpeg .png .gif].freeze
NON_TEXT_EXTENSIONS = %w[.pdf .mp3 .mp4 .wav .swf .zip .doc .docx .exe].freeze
REQUEST_DELAY = 1.0
RETRIES = 3

FICTION_PATH = "/writings/texts/fiction/"
POETRY_PATH = "/writings/texts/poetry/"
TEXTS_INDEX_PATH = "/writings/texts/"
# Information pages for fiction and poetry, fetched by the info scope.
INFO_FICTION_PATH = "/writings/fiction/"
INFO_POETRY_PATH = "/writings/poetry/"
SOURCES_PATH = "/writings/sources/"
# The single pages collected by the pages scope.
SINGLE_PAGES = %w[
  /writings/drawings.aspx /writings/derleth.aspx /writings/favorites.aspx
  /writings/manuscripts.aspx /writings/quotes.aspx /writings/readings.aspx
].freeze
ESSAYS_PATH = "/writings/texts/essays/"
LETTERS_PATH = "/writings/texts/letters/"
# Data pages that hold the publication history of each essay, and link to it. They sit in
# sections outside this run's scopes, so they are listed here. Keep in step with the links
# on those pages (see publication_links in tools/build.rb).
ESSAY_INFO_PAGES = %w[
  /writings/litcrit/ar.aspx /writings/litcrit/dp.aspx /writings/litcrit/lc.aspx
  /writings/litcrit/mr.aspx /writings/litcrit/nwwf.aspx /writings/litcrit/shil.aspx
  /writings/philo/atr.aspx /writings/autobiog/cd.aspx
].freeze

# Each scope: where to start, and which paths to crawl.
SCOPES = {
  "fiction" => {
    start: "https://#{SITE_HOST}/writings/texts/",
    include: ->(path) { path.start_with?(FICTION_PATH) }
  },
  "poetry" => {
    start: "https://#{SITE_HOST}/writings/texts/",
    include: ->(path) { path.start_with?(POETRY_PATH) }
  },
  "essays" => {
    start: "https://#{SITE_HOST}/writings/texts/",
    include: ->(path) { path.start_with?(ESSAYS_PATH) }
  },
  "letters" => {
    start: "https://#{SITE_HOST}/writings/texts/",
    include: ->(path) { path.start_with?(LETTERS_PATH) }
  },
  # Information pages, with no link-following. Seeded from the manifests of the works above:
  # fiction and poetry info pages sit beside their texts, letter info pages sit under
  # /writings/letters/. Essay publication details are on the data pages listed in ESSAY_INFO_PAGES.
  "info" => {
    seeds: lambda {
      info = %w[fiction poetry letters].flat_map do |scope|
        File.readlines(File.join(ROOT, "archive", "manifest-#{scope}.txt"), chomp: true)
          .select { |u| u.end_with?(".aspx") }
          .map { |u| u.sub("/writings/texts/", "/writings/") }
      end
      info + ESSAY_INFO_PAGES.map { |path| "https://#{SITE_HOST}#{path}" }
    },
    include: ->(_path) { false }
  },
  # Single pages, each a section of its own. No links are followed: their links go to outside
  # collections and to pages that already have their own scopes.
  "pages" => {
    seeds: -> { SINGLE_PAGES.map { |path| "https://#{SITE_HOST}#{path}" } },
    include: ->(_path) { false }
  },
  # Book and edition catalogue pages. Its own scope, deferred until the other sections are done.
  "sources" => {
    start: "https://#{SITE_HOST}/writings/sources/",
    include: ->(path) { path.start_with?(SOURCES_PATH) }
  },
  # Everything else under /writings/. Deferred: none of these sections are built yet.
  "rest" => {
    start: "https://#{SITE_HOST}/writings/",
    include: lambda { |path|
      path.start_with?("/writings/") &&
        !path.start_with?(FICTION_PATH, POETRY_PATH, ESSAYS_PATH, LETTERS_PATH,
                          INFO_FICTION_PATH, INFO_POETRY_PATH, SOURCES_PATH) &&
        path != TEXTS_INDEX_PATH
    }
  }
}.freeze

FileUtils.mkdir_p(IMG_DIR)

# url => capture timestamp actually served. Saved so re-runs know which date each
# cached file came from. Anything not listed came from SNAPSHOT.
CAPTURES = {}
if File.exist?(CAPTURES_PATH)
  File.readlines(CAPTURES_PATH, chomp: true).each do |line|
    url, stamp = line.split("\t", 2)
    CAPTURES[url] = stamp if url && stamp
  end
end

def record_capture(url, stamp)
  File.open(CAPTURES_PATH, "a") { |f| f.puts "#{url}\t#{stamp}" }
end

# Build a Wayback URL. flag "id_" returns the original page HTML; "im_"
# returns an image's raw bytes.
def wayback_url(original, flag = "id_")
  "https://web.archive.org/web/#{SNAPSHOT}#{flag}/#{original}"
end

# Map an original URL to a filename stem, matching the names the earlier
# fetch used: /writings/fiction/ -> writings__fiction__index.
def slug_for(uri)
  path = uri.path.sub(%r{\A/}, "")
  path = "#{path}index" if path.empty? || path.end_with?("/")
  path = path.sub(/\.(aspx|html?)\z/, "")
  stem = path.gsub("/", "__")
  stem = "#{stem}__q_#{uri.query.gsub(/[^A-Za-z0-9]+/, "_")}" if uri.query
  stem
end

# Normalize a URL to https://www.hplovecraft.com/... or return nil if it is
# not on the site. Unwraps Wayback URLs. Resolves relative URLs against base.
def canonical(raw, base = nil)
  text = raw.to_s.strip
  return nil if text.empty?

  text = URI.join(base, text).to_s if base
  if (m = %r{web\.archive\.org/web/\d+[a-z_]*/(https?://.+)\z}.match(text))
    text = m[1]
  end
  uri = URI.parse(text)
  return nil unless uri.host && uri.host.downcase.delete_prefix("www.") == "hplovecraft.com"

  path = uri.path.to_s
  path = "/" if path.empty?
  query = uri.query ? "?#{uri.query}" : ""
  URI("https://#{SITE_HOST}#{path}#{query}")
rescue URI::Error
  nil
end

# One HTTP GET. Follows redirects. Wayback redirects to the nearest capture
# when the requested timestamp has none, so the final URL can carry a
# different timestamp. Returns [status, body, final_url].
def http_get(url, depth = 0)
  res = Net::HTTP.get_response(URI(url))
  if res.is_a?(Net::HTTPRedirection)
    raise "too many redirects" if depth >= 5

    target = URI.join(url, res["location"]).to_s
    return http_get(target, depth + 1)
  end
  [res.code.to_i, res.body, url]
end

# The 14-digit Wayback timestamp in a URL, or nil.
def capture_stamp(url)
  m = %r{web\.archive\.org/web/(\d{14})}.match(url.to_s)
  m && m[1]
end

# GET with retries for network errors and 5xx responses.
# Returns [status, body, capture_stamp]. capture_stamp is the timestamp of
# the capture actually served, which may differ from SNAPSHOT.
def fetch(url)
  status = nil
  body = nil
  final = url
  RETRIES.times do |attempt|
    begin
      status, body, final = http_get(url)
      return [status, body, capture_stamp(final)] if status < 500
    rescue StandardError => e
      status = "error:#{e.class}"
      body = nil
    end
    sleep(2 * (attempt + 1))
  end
  [status, body, capture_stamp(final)]
end

def links_from(html, page_uri)
  doc = Nokogiri::HTML(html)
  doc.css("a[href], img[src]").each_with_object([]) do |node, out|
    attr = node.name == "img" ? "src" : "href"
    target = canonical(node[attr], page_uri.to_s)
    out << [target, node.name] if target
  end
end

def image_path?(uri)
  IMAGE_EXTENSIONS.include?(File.extname(uri.path).downcase)
end

def non_text_path?(uri)
  NON_TEXT_EXTENSIONS.include?(File.extname(uri.path).downcase)
end

# Crawl one scope: discover pages breadth-first, save them and their images,
# then write that scope's manifest, notes and fetch log.
def crawl(name, config)
  log_rows = []    # [url, file, status, bytes, capture]
  notes = []       # human-readable notes for the notes file
  pages_ok = []    # canonical URLs of pages saved
  images = Set.new # canonical URLs of images referenced by fetched pages
  include_path = config[:include]

  # A scope starts either from one index page, or from a fixed list of seed URLs.
  seeds = config[:seeds] ? config[:seeds].call.map { |u| canonical(u) }.compact : [canonical(config[:start])]
  queue = seeds.dup
  seen = Set.new(seeds.map(&:to_s))
  puts "== scope #{name}: #{seeds.size} starting point(s), first #{seeds.first}"

  # ---- Discovery and page fetch ----
  until queue.empty?
    uri = queue.shift
    stem = slug_for(uri)
    file = File.join(RAW_DIR, "#{stem}.html")
    rel = File.join("archive", "raw", "#{stem}.html")

    if File.exist?(file) && File.size(file).positive?
      html = File.binread(file)
      status = "cached"
      captured = CAPTURES.fetch(uri.to_s, SNAPSHOT)
      log_rows << [uri.to_s, rel, status, html.bytesize, captured]
    else
      status, html, captured = fetch(wayback_url(uri.to_s))
      sleep REQUEST_DELAY
      if status == 200 && html
        File.binwrite(file, html)
        CAPTURES[uri.to_s] = captured
        record_capture(uri.to_s, captured)
        log_rows << [uri.to_s, rel, status, html.bytesize, captured]
        notes << "FALLBACK CAPTURE #{captured}: #{uri}" if captured != SNAPSHOT
      else
        log_rows << [uri.to_s, rel, status, 0, captured]
        notes << "NOT SAVED (#{status}): #{uri}"
        puts "  miss #{status}: #{uri}"
        next
      end
    end

    pages_ok << uri.to_s
    puts "  #{pages_ok.size} #{uri} [#{captured}]"

    links_from(html, uri).each do |target, kind|
      if kind == "img"
        images << target.to_s if image_path?(target)
        next
      end
      next if seen.include?(target.to_s)

      seen << target.to_s
      if image_path?(target)
        images << target.to_s
      elsif non_text_path?(target)
        notes << "SKIPPED non-text file: #{target}"
      elsif include_path.call(target.path)
        queue << target
      else
        notes << "DEFERRED (other scope): #{target}"
      end
    end
  end

  # ---- Images referenced by the pages in this scope ----
  puts "Fetching #{images.size} images for #{name}"
  image_ok = 0
  images.sort.each do |img|
    img_uri = URI(img)
    stem = img_uri.path.sub(%r{\A/}, "").gsub("/", "__")
    file = File.join(IMG_DIR, stem)
    rel = File.join("archive", "raw", "img", stem)
    if File.exist?(file) && File.size(file).positive?
      log_rows << [img, rel, "cached", File.size(file), CAPTURES.fetch(img, SNAPSHOT)]
      image_ok += 1
      next
    end
    status, body, captured = fetch(wayback_url(img, "im_"))
    sleep REQUEST_DELAY
    if status == 200 && body
      File.binwrite(file, body)
      CAPTURES[img] = captured
      record_capture(img, captured)
      image_ok += 1
      log_rows << [img, rel, status, body.bytesize, captured]
    else
      log_rows << [img, rel, status, 0, captured]
      notes << "IMAGE NOT SAVED (#{status}): #{img}"
    end
  end

  # ---- Outputs for this scope ----
  archive = File.join(ROOT, "archive")
  File.write(File.join(archive, "manifest-#{name}.txt"), pages_ok.sort.join("\n") + "\n")
  File.write(File.join(archive, "manifest-notes-#{name}.txt"), notes.sort.join("\n") + "\n")
  File.open(File.join(archive, "fetch-log-#{name}.tsv"), "w") do |f|
    f.puts %w[url file http_status bytes capture].join("\t")
    log_rows.each { |row| f.puts row.join("\t") }
  end

  puts
  puts "[#{name}] pages saved: #{pages_ok.size}"
  puts "[#{name}] images saved: #{image_ok} of #{images.size}"
  puts "[#{name}] notes: #{notes.size} (archive/manifest-notes-#{name}.txt)"
  puts
end

requested = ARGV.empty? ? %w[fiction poetry] : ARGV
unknown = requested - SCOPES.keys
abort "Unknown scope(s): #{unknown.join(", ")}. Choose from: #{SCOPES.keys.join(", ")}" unless unknown.empty?

requested.each { |name| crawl(name, SCOPES.fetch(name)) }
