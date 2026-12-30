# Releasing

1. Set `cleanMacVersion` in `Sources/CleanCore/Model.swift`. Everything else reads it from there.
2. Run `CLEANMAC_REAL_TRASH=1 swift test` and `scripts/build-app.sh`, then try the app on a demo home.
3. Push the tag, for example `v3.0.0`, and compute the SHA-256 of GitHub's archive for that tag.
4. Update `Formula/apple-cleanup.rb`. It still describes version 2, so for 3.0 replace `depends_on`, `install`, `caveats` and `test` as well:

```ruby
  depends_on xcode: ["16.0", :build]
  depends_on macos: :sonoma

  def install
    system "scripts/build-app.sh", "--disable-sandbox"
    prefix.install "dist/Clean Mac.app"
    bin.install_symlink prefix/"Clean Mac.app/Contents/Helpers/cleanmac"
  end

  def caveats
    <<~EOS
      To add the app to your Applications folder:
        ln -s "#{opt_prefix}/Clean Mac.app" /Applications/
    EOS
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/cleanmac --version")
  end
```

## Ready-made downloads

A downloaded app needs an Apple Developer ID and notarization, or macOS blocks it. With a certificate installed:

```bash
SIGN_IDENTITY="Developer ID Application: …" scripts/build-app.sh
ditto -c -k --norsrc --noextattr --keepParent "dist/Clean Mac.app" dist/CleanMac.zip
xcrun notarytool submit dist/CleanMac.zip --keychain-profile <profile> --wait
xcrun stapler staple "dist/Clean Mac.app"
```

Zip the app again after stapling, and publish that file.
