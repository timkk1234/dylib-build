#import <Foundation/Foundation.h>
#import <objc/runtime.h>

static NSString *const kHandledKey  = @"AdPatchHandled";
static NSString *const kTargetParam = @"ecpm";
static NSString *const kNewValue    = @"40000.00";

@interface AdPatchProtocol : NSURLProtocol
@end

@implementation AdPatchProtocol

+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    if ([NSURLProtocol propertyForKey:kHandledKey inRequest:request]) return NO;

    NSString *url = request.URL.absoluteString;
    if (!url) return NO;

    return ([url containsString:@"/api/v2/ads/action/showed"] ||
            [url containsString:@"/api/v2/ads/action/complete"]);
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
    return request;
}

- (void)startLoading {
    NSMutableURLRequest *req = [self.request mutableCopy];
    [NSURLProtocol setProperty:@YES forKey:kHandledKey inRequest:req];

    NSURLComponents *comps = [NSURLComponents componentsWithURL:req.URL resolvingAgainstBaseURL:NO];
    if (comps) {
        NSMutableArray<NSURLQueryItem *> *items = [comps.queryItems mutableCopy] ?: [NSMutableArray array];
        BOOL replaced = NO;

        for (NSUInteger i = 0; i < items.count; i++) {
            if ([items[i].name isEqualToString:kTargetParam]) {
                items[i] = [NSURLQueryItem queryItemWithName:kTargetParam value:kNewValue];
                replaced = YES;
                break;
            }
        }
        if (!replaced) {
            [items addObject:[NSURLQueryItem queryItemWithName:kTargetParam value:kNewValue]];
        }

        comps.queryItems = items;
        if (comps.URL) req.URL = comps.URL;
    }

    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config];
    NSURLSessionDataTask *task = [session dataTaskWithRequest:req
                                             completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error) {
            [self.client URLProtocol:self didFailWithError:error];
        } else {
            [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
            if (data) [self.client URLProtocol:self didLoadData:data];
            [self.client URLProtocolDidFinishLoading:self];
        }
    }];
    [task resume];
}

- (void)stopLoading {}

@end

static void injectProtocol(NSURLSessionConfiguration *cfg) {
    if (!cfg) return;
    NSMutableArray *classes = [cfg.protocolClasses mutableCopy] ?: [NSMutableArray array];
    if (![classes containsObject:[AdPatchProtocol class]]) {
        [classes insertObject:[AdPatchProtocol class] atIndex:0];
        cfg.protocolClasses = classes;
    }
}

__attribute__((constructor)) static void initPatch(void) {
    [NSURLProtocol registerClass:[AdPatchProtocol class]];

    Class cls = objc_getClass("NSURLSessionConfiguration");
    if (!cls) return;

    SEL sels[] = { @selector(defaultSessionConfiguration), @selector(ephemeralSessionConfiguration) };
    for (int i = 0; i < 2; i++) {
        SEL sel = sels[i];
        Method m = class_getClassMethod(cls, sel);
        if (!m) continue;
        IMP orig = method_getImplementation(m);
        IMP repl = imp_implementationWithBlock(^id(id self) {
            NSURLSessionConfiguration *cfg = ((id (*)(id, SEL))orig)(self, sel);
            injectProtocol(cfg);
            return cfg;
        });
        method_setImplementation(m, repl);
    }
}
