# Preparing a Retail beta

The release helper uses Python 3.12 or newer and the standard library. It does not access the network or credentials.

From the repository root:

```sh
python -m unittest discover -s tests -p test_package_beta.py
python tools/package_beta.py --version 1.1.2-reforged-dev.6 --output build/retail
```

The output contains a Retail ZIP, both platforms' beta metadata and a file manifest. The ZIP keeps the installed folder named `Copybara`, includes the original notice and current release notes, and omits the Vanilla and Wrath entry TOCs. Embedded-library files and notices stay intact. An identical repeat build is allowed; a different existing output is rejected.

## GitHub Actions

Run **Prepare Retail beta** manually on `main`, entering the version from `Copybara.toc`. This workflow only prepares files. It checks the package helper and retains the ZIP and metadata for 30 days.

Commit the reviewed source before preparing the publisher handoff. Bind the ZIP, metadata and changelog to that immutable commit and its Git tree. Verify every packaged file against the committed bytes. Do not create or move a release tag during preparation.

The private `jacpub/addon-publisher` repository handles uploads to CurseForge project `1771190` and Wago project `j6jAv5NR`. Its reviewed registry fixes those destinations. Supply a prepared ZIP, player changelog, platform metadata and digest-bound manifest through its private inbox. Addon development and release preparation stay here.

Credential binding requires separate action-time approval or a secure handoff; never put tokens in chat or copy another repository's secrets. Live uploading remains blocked until authoritative provider history and release-status readback are established. A failed or interrupted upload can still have reached the platform: reconcile its stored intent, receipt and actual provider state before another attempt. Record accepted upload, verified beta status and public availability separately.

Jason has authorized one initial beta on both platforms after the applicable release checks. No later release is authorized. TustUI keeps its existing workflows and is outside this publishing path.

## Copy and compatibility

The listing draft is in `docs/platform-listing.md`, the short summary in `docs/platform-summary.txt`, and the current release notes in `docs/releases/`. Apply Humanizer to every new or revised CurseForge/Wago description and changelog. Keep instructions clear for players, retain original attribution and describe beta limits accurately.

The prepared package targets Retail 12.1.5. Forever remains a project target; its metadata, packaging and in-game validation will wait until client access is available. This does not hold up Retail preparation. Offline tests do not replace client testing.
