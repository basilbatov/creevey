# Phoenix Slides

Official web site: <https://blyt.net/phxslides/>

Phoenix Slides aims to be the fastest way to browse and view the image files
on your disk. Features include the following:

- Fast thumbnailing. Uses embedded EXIF (for jpeg and heic) or JPEG (for raw) previews when appropriate. Otherwise uses macOS's Image I/O framework to scale down images quickly.
- Slideshows (full screen or in a window) with random, loop, and/or auto-advance options
- Special support for sorting files by EXIF (creation) date
- Support for animated GIF and WebP files
- Support for viewing EXIF metadata

And of course, it is open source! After a major code overhaul the source should be
fairly readable now. It's not Swift (this app was started in 2005 when macOS was
called OS X 10.3 and the system frameworks still had very basic bugs in them),
but it's modern!

Enjoy!

## Slideshow controls

New installations start each slideshow at Zoom to Fit. In Slideshow
settings, uncheck **Reset Zoom to Fit on Open** to use the original sizing
preferences and remember per-photo zoom until you quit. Existing choices
to scale up small images or show large images at actual size stay active
on upgrade.

The top-left caption shows the filename and position in the slideshow.
Press `N` to hide or show it.

- Hold the left mouse button for 1:1 or Shift-click and hold for 2×.
  Drag to pan and use the arrow keys to compare the same spot across
  photos. Release to fit again.
- Press `I` to cycle through photo information, including RAW metadata
  available from macOS. Move to the right edge for a quick summary.
- Move to the top edge to browse thumbnails and click one to jump to that
  photo. Clicking keeps the strip in place. Arrow keys center the current
  photo when space allows. Scrolling stops at either end of the list.
  Full-screen mode reserves the top edge for the filmstrip. The
  menu bar returns when you leave full-screen viewing.

The filmstrip prepares nearby thumbnails in the background and uses camera
previews when available. It keeps small previews between launches with a
128 MiB disk budget. To clear them, quit Phoenix Slides and remove only
`~/Library/Caches/net.blyt.phoenixslides/Filmstrip`. Your photos stay in place.

See the [testing guide](Tests/README.md) for checks and pull request notes.

## Canon CHDK photos

Open a folder or use **Open With → Phoenix Slides** on a `.CRW` file.
The viewer supports the headerless 12-bit files from the DIGITAL IXUS 100 IS
(PowerShot SD780 IS). It recognizes the 18,653,760-byte sensor layout and
renders the 4000 × 3000 photo in memory. No conversion or companion file is
required. The viewer estimates white balance, so colors can differ from
the camera JPEG.

Keep `IMG_1234.JPG` beside `CRW_1234.CRW` for automatic rotation, shooting
details and quicker thumbnails. Phoenix Slides checks that the JPEG is a
4000 × 3000 Canon image saved within ten seconds of the RAW. Without a
match, it uses the RAW file's modification time for date sorting. The
slideshow and loupe always display the RAW image.

## Sigma X3F photos

Open an `.X3F` file in Phoenix Slides to view the largest JPEG stored by the
camera. On the DP2 Merrill and DP3 Merrill, this is a 4704 × 3136 image.
The browser, slideshow, filmstrip and loupe use that image. The viewer
reads rotation, camera settings and capture time from its EXIF data.

X3F files without a supported embedded JPEG cannot be displayed. Use
**Open With → SIGMA Photo Pro** to develop the original Foveon sensor data.

## Finder thumbnails

Install Phoenix Slides in Applications and open it once. Its Quick Look
extension reads the embedded JPEG for Sigma X3F files, renders supported CHDK
files directly from the RAW data and uses ImageIO for ordinary Canon CRW files.
The extension leaves
the photos unchanged and does not require Phoenix Slides to stay open.
CHDK portraits may appear sideways because the extension only reads the
requested file and the camera stores rotation in a separate JPEG.

If a folder still shows generic icons, choose **View → Show View Options**
in Finder and enable **Show icon preview**. Check that **Phoenix Slides CRW
and X3F Thumbnails** is enabled under Quick Look extensions in System Settings,
then reopen the folder.

## Localization

If anyone wants to help translate to any currently supported or new languages,
let me know. Lately I've been just plugging new strings into google translate
and massaging those results. (I don't actually speak Italian!)

## Compiling

The master branch will generally require the latest version of Xcode.

Run `Tests/run-viewer-tests.sh` in a macOS desktop session to build a
separate Release copy and exercise the viewer with generated TIFF, DNG, X3F and CHDK
files. This build uses a macOS 12 deployment target and a separate bundle
identifier for local testing. The app is in
`build/DerivedData/Build/Products/Release/Phoenix Slides.app`.

Commit 7d0cc7e should compile for 10.6+. https://github.com/gobbledegook/creevey/releases/tag/v1.3.1i

Branch xcode326 will compile a universal binary with PPC support but requires Xcode 3.2.6. https://github.com/gobbledegook/creevey/tree/xcode326

## Etymology

`creevey` was the code name for Phoenix Slides when I first started developing it
and code names were cool.
Colin Creevey is the kid in Harry Potter who keeps taking pictures.
