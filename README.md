# Deadpan

Pull unblinking stills from any video.

A native macOS app for filmmakers: browse, nudge and pick frames from video, then export lossless 4K to 8K PNG or TIFF stills at the source resolution. Supports ProRes, MKV and MXF, with AVFoundation and bundled FFmpeg for broad format coverage.

Originally called Still Marker, in tribute to Chris Marker and *La Jetée*, his film told through still photographs. That inspiration remains.

## Use

Drop a video or click to browse. Choose extraction density, pick frames in the grid or theater, refine the exact frame, and export stills or a contact sheet. All processing stays on your Mac.

On first launch, Deadpan copies the old Still Marker session folder and imports unset preferences. The old container remains untouched. If the old video bookmark cannot be used, choose the same video again to restore saved picks.

## Development

Open `Still Marker.xcodeproj` and build the `Still Marker` scheme (macOS 13+). The product is `Deadpan.app`, bundle identifier `com.johnnyhockin.deadpan`. Internal project and package names remain unchanged.

[Feedback and issues](https://github.com/johockin/Still-Marker/issues) · [Project context](PROJECT_SPEC.md)
