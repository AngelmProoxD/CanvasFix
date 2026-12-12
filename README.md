# CanvasFix
Using https://github.com/lostfnm/hotd0g to edit the iOS canvas size, to enable correct status bar geometry when using the Dynamic Island on a notched device

You need to import this to Xcode and sign it yourself, then sideload. For some reason, you have to write to /private/var/mobile/Library first, then to /private/var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist
