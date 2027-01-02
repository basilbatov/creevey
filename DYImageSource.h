@import Foundation;
@import ImageIO;

// Open a Sigma X3F's embedded JPEG or pass other URLs directly to ImageIO.
CGImageSourceRef DYCreateImageSourceWithURL(NSURL *url, CFDictionaryRef options) CF_RETURNS_RETAINED;
