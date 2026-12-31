#import "XZLog.h"
#import <os/log.h>

void XZLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    os_log(OS_LOG_DEFAULT, "[ximztok] %{public}s", text.UTF8String ?: "");
}
