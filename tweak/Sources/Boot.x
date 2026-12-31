#import <UIKit/UIKit.h>
#import "XZLog.h"
#import "XZPrefs.h"

%hook UIApplication
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    BOOL ok = %orig;
    XZLog(@"XimzTok %s loaded (glass=%d ads=%d oled=%d UIGlassEffect=%@)",
          XZ_VERSION,
          XZPref(XZKeyGlass),
          XZPref(XZKeyHideAds),
          XZPref(XZKeyOLED),
          NSClassFromString(@"UIGlassEffect") ? @"YES" : @"NO");
    return ok;
}
%end

%ctor {
    %init;
}
