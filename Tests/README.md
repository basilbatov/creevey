# Slideshow verification

Run `Tests/run-viewer-tests.sh` from a macOS desktop session with Xcode installed.
The script makes a Release build under `build/`, then links the app's compiled
objects into one executable per test case. Each case uses an invisible AppKit
window and generated TIFF and Bayer DNG fixtures. No photo library is needed.

The script prints each passing suite and stops on failure. Include the relevant
suite names, macOS version, and Xcode version in the pull request. The tests send
events to the window and its views. A physical pointer crossing between displays
and the system menu bar still warrant manual checks.

| Suite | Automated checks | Useful manual evidence |
| --- | --- | --- |
| ViewerTests | Open a folder list and navigate forward and back | Open a folder from Finder |
| FitTests | Zoom, reopen the same photo, and reset with `*` | Relaunch after zooming in |
| MetadataTests | TIFF and DNG camera, lens, focal lengths, exposure, ISO, metering, white balance, dimensions, and missing file | Compare camera-original metadata with the camera settings |
| CaptionTests | One-based position, filename changes, deletion, resizing, and `N` | Show a long filename and a selected subset |
| LoupeTests | Drag, navigate both ways across different sizes, rotate, flip, try 2× and release before or after a full-size decode | Record a burst comparison with an off-center subject |
| DrawerTests | Right-edge trigger, panel bounds, refresh during navigation, and dismissal | Navigate between files with different exposures |
| FilmstripTests | Repeated exact-edge and simulated notch approaches, DNG thumbnail size, centering, click navigation, dismissal and presentation flags | Sweep to the top edge on a real display, then return to windowed mode and check the menu bar |

## Review one feature at a time

Start a fresh branch from upstream `master` for each pull request. These
commands were checked against `gobbledegook/creevey` at `cdf45c1` with the
`feature/fullscreen-viewer` branch available locally. Run one row per branch,
then run `Tests/run-viewer-tests.sh`. Skip commits already merged upstream.

| Feature | Commits in order |
| --- | --- |
| Zoom to Fit | `git cherry-pick 73bd767 8e7cbc2` |
| RAW metadata | `git cherry-pick 73bd767 b5d6e58` |
| Filename and position | `git cherry-pick 73bd767 9f52d89` |
| Press-and-hold loupe | `git cherry-pick 73bd767 8e7cbc2 3e927b8` |
| EXIF drawer | `git cherry-pick 73bd767 b5d6e58 ad19dd9 02d9d46` |
| Filmstrip | `git cherry-pick 73bd767 ad19dd9 e817908` |

The first commit in every row provides the test harness. The loupe uses the
fit reset. Both panels use shared edge tracking (`ad19dd9`), and the drawer
also uses the metadata reader. To minimize overlap across pull requests,
land the shared commits and prerequisites first.

## Local checks

On macOS 27.2.1 (Apple silicon) with Xcode 27.2, all seven suites passed in
the combined Release build. Each of the six combinations above also built
and passed its corresponding suites. The isolated drawer and filmstrip tests
passed five additional runs each. Each filmstrip run includes ten simulated
approaches to the top edge. A recording on a physical display would help
confirm how the menu bar behaves with an actual pointer.

The initial build also passed manual checks of the zoom reset and EXIF
display with Panasonic RW2 photos. The automated RAW fixture is a synthetic
DNG. Camera support depends on the ImageIO version shipped with macOS.
