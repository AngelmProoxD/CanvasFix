# CanvasFix
Using https://github.com/lostfnm/hotd0g to edit the iOS canvas size, to enable correct status bar geometry when using the Dynamic Island on a notched device

You need to import this to Xcode and sign it yourself, then sideload. For some reason, you have to attempt the exploit on /private/var/mobile/Library first, then to /private/var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist. This is a quirk with the exploit and the app does this automatically 

Make sure that Hotd0gShim.m and Hotd0gShim.h are in the Xcode project when you build it

You need to reboot after having changed the canvas size
Tested iPhone 17e 27.2.1. 

In theory iOS 17-27.4 beta 1 are supported.

You may wish to refer to [this](https://www.reddit.com/r/shortcuts/comments/yojpu3/here_are_all_iphone_screenshot_resolutions/) list of iOS resolutions

You can also change the plist file in the 'File box' since it simply acts as a plist editor, as long as the file is under a hotd0g supported path


https://github.com/user-attachments/assets/562ea25f-0650-4d11-b804-f39f691799c7

Thanks to [lostfnm](https://github.com/lostfnm/) for hotd0g, [rooootdev](https://github.com/rooootdev/) for blobswap (from which I borrowed some code), [Apple](https://github.com/apple) for iOS and com.apple.iokit.IOMobileGraphicsFamily.plist
