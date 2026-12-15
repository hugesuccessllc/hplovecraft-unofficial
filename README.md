# HPLovecraft-Unofficial

An unofficial, text-first restoration of the writings section of [HPLovecraft.com](https://www.hplovecraft.com/writings/), rebuilt from Internet Archive (Wayback Machine) captures. The original site went offline after a compromise, so this project recovers its texts and republishes them as a static GitHub Pages site.

Only the fiction and poetry sections are included in this first publish. The other writings sections are being crawled and will follow.

## Read the texts

The restored site is published at **https://hugesuccess.org/hplovecraft-unofficial/**.

## Discussion

The announcement and discussion are on Reddit: https://www.reddit.com/r/Lovecraft/comments/1yl5daa/emergency_restoration_of_hplovecraftcom_content/

## Contributing

Pull requests are welcome, especially for errors in the text, titles, or citations. Issues that merely point out wrongness are much less welcome. Be the fix you want to see in the world.

The pages in `docs/` are generated, so edit the generator rather than the output. The generator is `tools/build.rb`, and `tools/check.rb` verifies the result. Rebuild and check with:

```
bundle exec ruby tools/build.rb
bundle exec ruby tools/check.rb
```

The tools use Ruby 3.3 with the gems declared in the `Gemfile` (`nokogiri` and `reverse_markdown`).

## License

The code in this repository is licensed under the BSD 2-Clause License. See [LICENSE](LICENSE). It was almost entirely vibe-coded so it's  all probably stolen anyway, but hey, that's capitalism! Future license miners are going to have such a good time with all this AI nonsense here in 2026.

The texts are largely in the public domain. Some rights may still be held by other parties, and a few of those parties may be extradimensional entities whose claims cannot be resolved by any earthly court. Please check before reusing the text outside this site.
