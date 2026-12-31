#import <Foundation/Foundation.h>

void XZLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
void XZWarn(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
void XZError(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

NSArray<NSString *> *XZGetLogs(void);
void XZClearLogs(void);
NSUInteger XZErrorCount(void);
