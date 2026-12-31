#import <UIKit/UIKit.h>
#import "XZLog.h"
#import "XZPrefs.h"

%hook UIApplication
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    BOOL ok = %orig;
    XZLog(@"loaded XimzTok %s on TikTok", XZ_VERSION);
    for (UIScene *scene in XZPref(XZKeyOLED) ? application.connectedScenes : [NSSet set]) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
            window.backgroundColor = UIColor.blackColor;
        }
    }
    return ok;
}
%end

%ctor {
    %init;
}
