// CFLAGS: -fobjc-arc -framework Foundation
// +[NSURLSessionConfiguration backgroundSessionConfigurationWithIdentifier:] and
// -[NSURLSession getAllTasksWithCompletionHandler:], used by Chromium's component updater
// (Edge WebView2). Values observed on macOS 27.2.1: the identifier, sessionSendsLaunchEvents
// YES, not discretionary, the shared cookie storage, no URL cache, the default timeouts; a nil
// identifier raises NSInvalidArgumentException.
// Expected output: PASS, exit 0 (also on macOS).
#import <Foundation/Foundation.h>
#include <stdio.h>

static int failures;
#define CHECK(c, ...) do { if (!(c)) { printf("FAIL: " __VA_ARGS__); printf("\n"); failures++; } } while (0)

int main(void) {
    @autoreleasepool {
        NSURLSessionConfiguration *c = [NSURLSessionConfiguration backgroundSessionConfigurationWithIdentifier:@"org.darlinghq.test"];
        CHECK([c.identifier isEqualToString:@"org.darlinghq.test"], "identifier %s", c.identifier.UTF8String);
        CHECK(c.sessionSendsLaunchEvents, "sessionSendsLaunchEvents");
        CHECK(!c.discretionary, "discretionary");
        CHECK(c.HTTPCookieStorage == [NSHTTPCookieStorage sharedHTTPCookieStorage], "cookie storage");
        CHECK(c.URLCache == nil, "URLCache");
        CHECK(c.timeoutIntervalForRequest == 60 && c.timeoutIntervalForResource == 604800, "timeouts");
        CHECK([[c copy] identifier] != nil, "copy keeps the identifier");

        BOOL raised = NO;
        @try { [NSURLSessionConfiguration backgroundSessionConfigurationWithIdentifier:(NSString *)nil]; }
        @catch (NSException *e) { raised = [e.name isEqualToString:NSInvalidArgumentException]; }
        CHECK(raised, "nil identifier raises NSInvalidArgumentException");

        NSURLSession *s = [NSURLSession sessionWithConfiguration:[NSURLSessionConfiguration defaultSessionConfiguration]];
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block NSUInteger count = 99;
        [s getAllTasksWithCompletionHandler:^(NSArray *tasks) { count = tasks.count; dispatch_semaphore_signal(done); }];
        CHECK(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) == 0, "getAllTasks completes");
        CHECK(count == 0, "no tasks (%lu)", (unsigned long)count);
        [s invalidateAndCancel];
    }
    if (failures == 0) printf("PASS\n");
    return failures != 0;
}
