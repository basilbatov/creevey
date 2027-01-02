# Slideshow verification

Run `Tests/run-viewer-tests.sh` from a macOS desktop session with Xcode installed.
The script makes a Release build under `build/`, then links the app's compiled
objects into one executable per test case. Each case uses an invisible AppKit
window and generated TIFF, Bayer DNG, CHDK, X3F and JPEG fixtures. No photo library is needed.

The script prints each passing suite and stops on failure. Include the relevant
suite names, macOS version, and Xcode version in the pull request. The tests send
events to the window and its views. A physical pointer crossing between displays
and the system menu bar still warrant manual checks.

## Finder integration

Run this check separately with the installed Phoenix Slides Quick Look extension
enabled. From the repository root, run

```sh
mkdir -p build
xcrun clang -fobjc-arc -fmodules -framework Cocoa -framework QuickLookThumbnailing \
    Tests/CheckFinderThumbnails.m -o build/CheckFinderThumbnails
build/CheckFinderThumbnails
```

The check requests thumbnails through the macOS service for fresh CHDK and X3F files
at 1× and 2×. It verifies the aspect ratio, pixel dimensions and colors on
both sides of each image. Pass a photo path to request a thumbnail for that
file and report its dimensions. In Finder, check that the thumbnail appears
with **Show icon preview** enabled and that double-click still opens the viewer.

## Viewer test coverage

| Suite | Automated checks | Useful manual evidence |
| --- | --- | --- |
| ViewerTests | Open a folder list and navigate forward and back | Open a folder from Finder |
| X3FTests | Select the largest JPEG, read EXIF and capture time, rotate the filmstrip and slideshow, zoom to full size, reject broken directories | Compare a portrait and a landscape photo in Finder and the viewer |
| CHDKTests | Headerless IXUS RAW with and without a companion JPEG, Bayer colors, rotation, EXIF, browser and filmstrip previews, full-size zoom, mismatched JPEG, renamed DNG, native header and invalid inputs | Open a portrait pair and a standalone CRW from the camera. Check the crop and zoom into fine detail |
| FitTests | Compiled Slideshow settings, reset on and off, Apply Settings, `*`, and upgrades with either original sizing option | Relaunch after zooming in and check the sizing controls |
| MetadataTests | TIFF and DNG camera, lens, focal lengths, exposure, ISO, metering, white balance, dimensions, missing file, and navigation with the built-in info panel visible | Press `I` to cycle to EXIF and compare a camera-original RAW file with the camera settings |
| CaptionTests | One-based position, filename changes, deletion, resizing, and `N` | Show a long filename and a selected subset |
| LoupeTests | Drag, navigate both ways across different sizes, rotate, flip, try 2× and release before or after a full-size decode | Record a burst comparison with an off-center subject |
| DrawerTests | Right-edge trigger, panel bounds, refresh during navigation, and dismissal | Navigate between files with different exposures |
| FilmstripTests | Exact-edge and simulated notch approaches, DNG thumbnail size, preloading, cache reuse and invalidation, rapid and bounded scrolling, short lists, clicks without recentering, arrow navigation, dismissal and presentation flags | Scroll to each end, click nearby images, then press an arrow key. Check the menu bar after leaving full screen |

## Review one feature at a time

Start a fresh branch from upstream `master` for each pull request. These
commands were checked against `gobbledegook/creevey` at `cdf45c1` with the
`feature/fullscreen-viewer` branch available locally. Run one row per branch,
then run `Tests/run-viewer-tests.sh`. Skip commits already merged upstream.

| Feature | Commits in order |
| --- | --- |
| Optional Zoom to Fit | `git cherry-pick 73bd767 8e7cbc2 447162b` |
| RAW metadata in the existing info panel | `git cherry-pick 73bd767 b5d6e58 f58c1e5` |
| Filename and position | `git cherry-pick 73bd767 9f52d89` |
| Press-and-hold loupe | `git cherry-pick 73bd767 8e7cbc2 447162b 3e927b8` |
| EXIF drawer | `git cherry-pick 73bd767 b5d6e58 f58c1e5 ad19dd9 02d9d46` |
| Filmstrip | `git cherry-pick 73bd767 ad19dd9 e817908 5a60ce9 b125adb` |

The first commit in every row provides the test harness. The loupe uses the
fit reset. Both panels use shared edge tracking (`ad19dd9`), and the drawer
also uses the metadata reader. To minimize overlap across pull requests,
land the shared commits and prerequisites first.

For a single feature commit on a review branch, pick the harness separately,
then use `git cherry-pick --no-commit` for the remaining commits in that row
and commit the combined change. This keeps the original sizing controls in
the zoom diff and includes the final filmstrip behavior in one review.

The RAW metadata change uses ImageIO in the existing information views.
The camera details can be checked in the slideshow using `I` without
installing the drawer. The existing JPEG and HEIF metadata readers remain
in place.

## Filmstrip performance

To compare builds, open the same RAW folder at the same image and window
width. Measure from the top-edge event until all fully visible thumbnails
have images. Test a fresh cache, reopening in the same slideshow, then
quitting and relaunching with the cache in place. These times measure
image availability separately from the 180 ms slide animation.

A local Release run with 13 fully visible thumbnails in a 1600-point
window and 56 Panasonic RW2 files took 12.26 s before the change and
0.65 s with an empty thumbnail cache. The same row took 7 ms on reopening
and 36 ms in a new process. Results vary with image format, embedded
previews, storage and the system file cache.

## Local checks

On macOS 27.2.1 (Apple silicon) with Xcode 27.2, all eight suites passed in
the combined Release build. Each of the six combinations above also built
and passed its corresponding suites. The fit suite ran in three configurations
covering clean settings and both upgrade paths. The isolated filmstrip test
passed five additional runs. Each filmstrip run includes ten simulated
approaches to the top edge. A recording on a physical display would help
confirm how the menu bar behaves with an actual pointer.

The initial build also passed manual checks of the zoom reset and EXIF
display with Panasonic RW2 photos. The CHDK suite also checks rendered
pixels in a desktop graphics session. Its red and blue sensor pattern must
be visible in the slideshow even when the companion JPEG is entirely black.
