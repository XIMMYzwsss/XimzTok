#import <UIKit/UIKit.h>
#import "XZLog.h"

%hook UIApplication
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    BOOL ok = %orig;
    XZLog(@"XimzTok %s loaded", XZ_VERSION);
    return ok;
}
%end

%ctor {
    %init;
}
