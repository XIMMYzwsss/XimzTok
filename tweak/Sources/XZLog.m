#import "XZLog.h"
#import <os/log.h>

static const NSUInteger kXZMaxLogLines = 250;
static NSMutableArray<NSString *> *gLogs;
static NSUInteger gErrorCount;
static NSDateFormatter *gFormatter;

static void xzRecord(NSString *level, NSString *text, BOOL isError) {
    os_log(OS_LOG_DEFAULT, "[ximztok][%{public}s] %{public}s", level.UTF8String ?: "INFO", text.UTF8String ?: "");
    @synchronized (NSProcessInfo.processInfo) {
        if (!gLogs) gLogs = [NSMutableArray array];
        if (!gFormatter) {
            gFormatter = [[NSDateFormatter alloc] init];
            gFormatter.dateFormat = @"HH:mm:ss";
        }
        NSString *line = [NSString stringWithFormat:@"[%@ %@] %@",
                          [gFormatter stringFromDate:NSDate.date], level, text ?: @""];
        [gLogs addObject:line];
        if (gLogs.count > kXZMaxLogLines) {
            [gLogs removeObjectAtIndex:0];
        }
        if (isError) gErrorCount++;
    }
}

void XZLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    xzRecord(@"INFO", text, NO);
}

void XZWarn(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    xzRecord(@"WARN", text, NO);
}

void XZError(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    xzRecord(@"ERR", text, YES);
}

NSArray<NSString *> *XZGetLogs(void) {
    @synchronized (NSProcessInfo.processInfo) {
        return gLogs ? [gLogs copy] : @[];
    }
}

void XZClearLogs(void) {
    @synchronized (NSProcessInfo.processInfo) {
        [gLogs removeAllObjects];
        gErrorCount = 0;
    }
}

NSUInteger XZErrorCount(void) {
    @synchronized (NSProcessInfo.processInfo) {
        return gErrorCount;
    }
}
