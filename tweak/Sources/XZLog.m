#import "XZLog.h"
#import <UIKit/UIKit.h>
#import <os/log.h>

void XZLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    os_log(OS_LOG_DEFAULT, "[ximztok] %{public}s", text.UTF8String ?: "");
}

void XZRequireClasses(NSArray<NSString *> *names) {
    for (NSString *name in names) {
        if (!NSClassFromString(name)) XZLog(@"class %@ not found, its hooks are inactive", name);
    }
}
