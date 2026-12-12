# CanvasFix

A small SwiftUI app that reads, edits and writes the display canvas values in

```
/private/var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist
```

The whole plist as one editable text field, a canvas preset menu that includes the iPhone 14 Pro values **1179 × 2556**, a backup before every write, and a log of what happened. Binary plists are shown as a converted XML copy, since that is what you can edit as text.

The app contains **no exploit code**. It builds and runs on its own; the read/write only starts working once the app can actually see that path (see *Getting access* below).

## What's in here

```
CanvasFix/
  CanvasFix.xcodeproj/
  CanvasFix/
    CanvasFixApp.swift      app entry point
    ContentView.swift       the UI
    GraphicsPlist.swift     read / parse / back up / write the plist
    EscapeBridge.swift      optional runtime hooks for the PoCs
  Extras/
    platform-application.entitlements   for the TrollStore / jailbreak route only
```

## Build with a free Apple ID

1. Open `CanvasFix.xcodeproj` in Xcode.
2. Select the **CanvasFix** target → *Signing & Capabilities* → tick *Automatically manage signing* → choose your personal team.
3. Change `PRODUCT_BUNDLE_IDENTIFIER` from `com.example.CanvasFix` to something unique (e.g. `com.yourname.canvasfix`), otherwise the install clashes with anyone else's copy.
4. Plug the phone in, enable Developer Mode on it, then Run.
5. First launch: approve the developer certificate under *Settings → General → VPN & Device Management*.

No entitlements are required for this build. Do not add `Extras/platform-application.entitlements` to a free-account target — a free provisioning profile cannot carry it and signing will fail. The app also expires after 7 days like any free-signed app.

## Getting access to the path

A free-signed app is sandboxed to its own container, so opening that plist returns `EPERM` (errno 1). The status section of the app shows exactly this: `Exists: no`, `Readable: no`, and the log prints the errno. Three ways forward:

### A. Link hotd0g's shim (the PoC from the links)

hotd0g's shim exposes plain C entry points that take a path, and its own README says it covers `/private/var/mobile/Library`, so this is the route the app is wired for.

1. Copy `poc/hotd0g/Hotd0gShim.h` and `poc/hotd0g/Hotd0gShim.m` from the hotd0g repo into the `CanvasFix` folder.
2. Drag both into the `CanvasFix` group in Xcode and tick the CanvasFix target so they compile into the app.
3. Build and run. The **PoC symbols** row should now list `hd_connect`, `hd_fid_grant`, … If it still says *none*, the symbols were stripped or not exported: keep `DEAD_CODE_STRIPPING = NO` and `-Wl,-export_dynamic` (already set in this project) or copy the linker settings from `poc/hotd0g.xcodeproj`.
4. Tap **Grant access via linked PoC**, then **Reload**.

The bridge calls the PoCs by symbol name at runtime (`dlsym`), so no bridging header or code change is needed, and the project still builds if you take the shim back out. It calls `hd_grant` first, because hotd0g needs that route to bootstrap the carrier bookmark that `hd_fid_grant` and `hd_photos_grant` depend on, and it logs each call's `ok` / `stage` / `error` fields. If the escape needs extra private frameworks to link, mirror the build settings from the PoC's own Xcode project.

One caveat I can't test from here: hotd0g's shim reads by path (`hd_read`, `hd_status`), which suggests the sandbox extension lands on the whole process and normal file APIs then work. If your build instead only hands back a URL wrapper, plain file IO will still be refused and the log will keep saying `readable: no`. The PoC's own app is the place to confirm which it does.

### Why the Library path is the awkward one

hotd0g has three routes and only some of them can reach `/private/var/mobile/Library`:

- `hd_grant` bookmarks the target path, so it needs `lstat` on it to succeed. A sandboxed app gets `EPERM` there, so it stops at `stage=lstat` and never builds the bookmark.
- `hd_photos_grant` goes through PhotosFileProvider's traversal, which is scoped to `/private/var/mobile/Media` and `/private/var/mobile/Containers`. That is where the "path must be under …" error comes from — it is a property of that one route, not of hotd0g as a whole.
- `hd_fid_grant` is the route that can reach Library, but it addresses a file by inode, and the shim only learns inodes from its inode sweep or from `lstat`. The sweep is bounded (1.2M inodes, ~10s) and in a sandboxed build it may simply never name your file, which is the `no-inode` line you saw.

So Library is not excluded by design; on a free-signed app the route that reaches it cannot be primed. The people who get to that path are usually unsandboxed (jailbreak, TrollStore) or have a sweep that happens to cover the file. Uninstalling the PoC path entirely is not required — an unsandboxed install of this same app just reads the plist directly with no bridge.

### The directory that comes first

On device the file only becomes reachable after the sandbox escape is run on the containing directory written without a trailing slash, `/private/var/mobile/Library`, and only then on the file inside it. The app now does both by itself:

- **at launch** it runs the PoC bridge on that directory — logged as `launch: escape on /private/var/mobile/Library` followed by the `hd_*` results — and then loads the plist;
- **Reload** and **Save text** repeat only the cheaper directory read attempt (`access(F_OK/R_OK/W_OK)` and `Data(contentsOf:)`, logged as `warm-up: read …`), not the full escape.

The escape uses whatever the bridge finds: `hd_connect`, then `hd_grant`, `hd_fid_grant`, `hd_photos_grant` — at launch every route is called in turn, rather than stopping once access looks present — then `bs_grant`. It runs off the main thread because the fid route's inode sweep can take seconds. With no PoC linked it logs that and carries on, so the app still opens. Paths under `/var/Managed Preferences/mobile` prime that directory instead; any other path primes its parent.


### B. blobswap

blobswap needs a carrier bookmark (`bs_set_carrier`) picked inside its own app plus the Siri entitlement, and this app does not set up a carrier. `bs_grant` alone will usually fail, and a free profile can't carry `com.apple.developer.siri`. Treat this route as unsupported here; the bridge calls `bs_grant` only if it happens to be linked.

### C. Jailbreak or TrollStore

On a jailbroken device, or installed via TrollStore with `Extras/platform-application.entitlements` applied at signing time, the app is not sandboxed and the read/write works with no bridge at all.

## Using it

- **Path** defaults to the Preferences file; the menu also offers `/var/Managed Preferences/mobile/com.apple.iokit.IOMobileGraphicsFamily.plist`, which some tools write instead. `/var` and `/private/var` are the same place.
- **Grant access** runs the bridge and rechecks POSIX access.
- The **Plist** text field holds the whole file. Saving writes that text back verbatim, after checking it still parses as a plist, so you can change any key and not just the canvas ones.
- **Canvas preset** rewrites the text so the canvas keys carry those values; it never touches the file, so press Save text afterwards. On a plist with comments or unusual formatting this normalises the text, because the preset route re-serialises it.
- If the file does not exist yet, saving creates it from whatever text is in the field (when the folder is writable).
- Saving a binary plist writes XML instead. Plist readers do not care; the app just no longer preserves the binary encoding.
- Every write first copies the original to `<file>.bak-<timestamp>` next to it and to the app's Documents folder, and the paths are printed in the log.

## Did the change apply?

Three separate things have to be true, and the app can only show you the first two.

1. **The write reached the file.** After **Save text** the app re-reads the file and logs `read back: canvas_width=… canvas_height=…`. If those are not your values, nothing was written.
2. **It survived the reboot.** Reboot, reopen the app and read the log line for `canvas …`. Values back at the device default mean cfprefsd rewrote the preference file from its cache during shutdown, which it can do because a sandboxed app cannot signal it.
3. **The OS used it.** This is where "it looks the same" usually comes from. The indicator people use is the pixel size of a screenshot: on an iPhone 16e on iOS 26.0.1, the canvas fix moved screenshots from 1170 × 2532 to 1179 × 2556 ([mond issue #31](https://github.com/rooootdev/mond/issues/31)). If your screenshots still come out at the device's native size, the canvas was not applied, no matter what the plist says.

On iOS 27 the same issue thread reports that the resolution fix no longer takes effect — one comment sums it up as only working with display zoom set to Larger Text, or on 26.1 / 18.7.3 and lower — while the plist file itself was still reported unreachable from a sandboxed app. So on a current 17e a correct write can land and still change nothing on screen, and status bar geometry in particular follows the canvas and the MobileGestalt artwork, so changing canvas alone does not always move it.


## Risks worth knowing

- Values are read by the display stack early in boot. A respring is often not enough; a reboot is what applies a change, and cfprefsd may rewrite the file from its cache since the app cannot kill it without root. If the value doesn't stick, that's the reason.
- 1179 × 2556 is the *native* canvas of an iPhone 14 Pro, so on that phone it is a reset to default rather than an upscale. On a device with a different native canvas or aspect ratio, a mismatched pair can leave you with a black screen, a respring loop or a boot loop.
- Keep the backup and know how to restore the phone before you experiment; a black screen means the app is not reachable to undo it.
- The PoCs are unfixed sandbox escapes. iOS updates can close them, and they are only appropriate on a device you own and can restore.

## Licensing

hotd0g and blobswap are GPL-3.0. This app is not a copy of them and ships none of their code, but if you link their sources into it and distribute the result, the combined work falls under GPL-3.0.
